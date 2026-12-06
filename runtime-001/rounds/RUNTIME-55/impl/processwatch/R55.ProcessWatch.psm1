#requires -Version 5.1
<#
  RUNTIME-55 进程观测适配器（TASK-01 / TASK-03）。

  职责：把「真实运行的 Worker 进程」翻译成 R54.Lifecycle 能消费的观测信号，
  使 R54 的生命周期状态机成为 R55 统一入口的实际执行路径，而不是只活在测试里。

  三个必须分开观测的事实（不得互相冒充）：
    1. 进程是否还在        —— Get-Process / PID 复用校验
    2. 输出是否还在增长    —— stdout 文件长度（业务进展的唯一可观测信号）
    3. 是否已进入终态      —— 退出码 + final 帧

  heartbeat 只证明进程活着，绝不刷新「最后进展时间」。
  进程消失与输出冻结是两种不同故障，必须分别上报，不能合并成「超时」。
#>
Set-StrictMode -Version 2.0

# 复用 R54.Reviewer 的错误分类函数（不重复实现分类规则）。
# 这里在模块作用域导入，保证 Get-R55TransientFailureCategory 不依赖调用方是否已导入。
$script:R54ReviewerModule = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..\RUNTIME-54\impl\reviewer\R54.Reviewer.psm1'))
$script:R54ClassifierAvailable = $false
if (Test-Path -LiteralPath $script:R54ReviewerModule) {
  try {
    Import-Module $script:R54ReviewerModule -Force -ErrorAction Stop
    $script:R54ClassifierAvailable = [bool](Get-Command Get-R54ErrorCategory -ErrorAction SilentlyContinue)
  } catch {
    $script:R54ClassifierAvailable = $false
  }
}

function Get-R55NowUtcString {
  return ([datetime]::UtcNow.ToString('o'))
}

function Read-R55FileLengthShared {
  <#
    .SYNOPSIS
      以共享读方式取文件长度。
    .DESCRIPTION
      子进程以 -RedirectStandardOutput 持有该文件写句柄；直接 Get-Item 在部分时序下
      会撞独占锁抛 IOException。这里用 FileShare.ReadWrite 打开，读不到即返回 -1
      （-1 表示「无法观测」，不是「长度为 0」）。
  #>
  param([Parameter(Mandatory)][string]$Path)
  if (-not (Test-Path -LiteralPath $Path)) { return -1 }
  try {
    $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    try { return [int64]$fs.Length } finally { $fs.Dispose() }
  } catch {
    return -1
  }
}

function Read-R55FileLinesShared {
  <#
    .SYNOPSIS
      共享读整个文件的行；读失败返回空数组，绝不抛出中断主流程。
  #>
  param([Parameter(Mandatory)][string]$Path)
  $out = New-Object System.Collections.ArrayList
  if (-not (Test-Path -LiteralPath $Path)) { return , $out }
  try {
    $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    try {
      $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
      while ($null -ne ($line = $sr.ReadLine())) { $null = $out.Add($line) }
    } finally { $fs.Dispose() }
  } catch { }
  return , $out
}

function Test-R55PidAlive {
  param([int]$ProcessId)
  if ($ProcessId -le 0) { return $false }
  return [bool](Get-Process -Id $ProcessId -ErrorAction SilentlyContinue)
}

function Get-R55ProcessIdentity {
  <#
    .SYNOPSIS
      取进程身份三元组（pid / 启动时间 / 属主）。
    .DESCRIPTION
      PID 会被 Windows 回收，单凭 PID 不能断言「还是那个进程」。启动时间差超过
      ToleranceSeconds 即视为 PID 复用。进程已退出时返回 alive=false，不臆造身份。
  #>
  param(
    [Parameter(Mandatory)][int]$ProcessId,
    [double]$ToleranceSeconds = 2.0
  )
  $result = [ordered]@{
    processId        = $ProcessId
    alive            = $false
    startUtc         = $null
    owner            = $null
    identityVerified = $false
    pidReuseDetected = $false
    note             = $null
  }
  $p = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
  if (-not $p) { $result.note = 'process not running'; return [pscustomobject]$result }
  $result.alive = $true
  try { $result.startUtc = $p.StartTime.ToUniversalTime().ToString('o') } catch { $result.note = 'start time unreadable' }
  try {
    $ci = Get-CimInstance Win32_Process -Filter ('ProcessId=' + $ProcessId) -ErrorAction Stop
    $own = Invoke-CimMethod -InputObject $ci -MethodName GetOwner -ErrorAction Stop
    $result.owner = ($own.Domain + '\' + $own.User)
  } catch { $result.owner = 'capture_failed' }
  return [pscustomobject]$result
}

function Compare-R55ProcessIdentity {
  <#
    .SYNOPSIS
      校验「当前占用该 PID 的进程」是否仍是启动时记录的那个。
  #>
  param(
    [Parameter(Mandatory)][int]$ProcessId,
    [Parameter(Mandatory)][datetime]$ExpectedStartUtc,
    [double]$ToleranceSeconds = 2.0
  )
  $p = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
  if (-not $p) {
    return [pscustomobject]@{ alive = $false; sameProcess = $false; pidReuseDetected = $false; deltaSeconds = $null }
  }
  try {
    $actual = $p.StartTime.ToUniversalTime()
    $delta = [math]::Abs(($actual - $ExpectedStartUtc).TotalSeconds)
    return [pscustomobject]@{
      alive            = $true
      sameProcess      = ($delta -le $ToleranceSeconds)
      pidReuseDetected = ($delta -gt $ToleranceSeconds)
      deltaSeconds     = [math]::Round($delta, 3)
    }
  } catch {
    return [pscustomobject]@{ alive = $true; sameProcess = $false; pidReuseDetected = $false; deltaSeconds = $null }
  }
}

function Get-R55ProcessTreeIds {
  <#
    .SYNOPSIS
      用 CIM 父链递归枚举后代 PID（不含根）。
    .DESCRIPTION
      返回普通数组（不用 `return ,` 包裹）：调用方一律用 @() 承接，
      否则「包一层数组」会让后续 Test-R55PidAlive 收到 System.Object[] 而不是 int。
  #>
  param([Parameter(Mandatory)][int]$RootProcessId)
  $children = @{}
  try {
    foreach ($proc in (Get-CimInstance Win32_Process -ErrorAction Stop)) {
      $ppid = [int]$proc.ParentProcessId
      $childPid = [int]$proc.ProcessId
      if (-not $children.ContainsKey($ppid)) { $children[$ppid] = New-Object System.Collections.ArrayList }
      $null = $children[$ppid].Add($childPid)
    }
  } catch { return @() }

  $result = New-Object System.Collections.ArrayList
  $queue = New-Object System.Collections.Queue
  $queue.Enqueue($RootProcessId)
  $guard = 0
  while ($queue.Count -gt 0 -and $guard -lt 10000) {
    $guard++
    $cur = [int]$queue.Dequeue()
    if (-not $children.ContainsKey($cur)) { continue }
    foreach ($childPid in $children[$cur]) {
      if (-not $result.Contains($childPid)) {
        $null = $result.Add($childPid)
        $queue.Enqueue($childPid)
      }
    }
  }
  return @($result.ToArray())
}

function Stop-R55ProcessTree {
  <#
    .SYNOPSIS
      终止整棵进程树并回报实际被终止与仍残留的 PID。
    .DESCRIPTION
      只杀根进程会把 Electron 派生的 node 子进程留成孤儿。先记录树快照，
      再 taskkill /T /F，最后复采残留，让报告能区分「已回收」与「可能逃逸」。
  #>
  param(
    [Parameter(Mandatory)][int]$RootProcessId,
    [int]$SettleMilliseconds = 2000
  )
  $before = @(Get-R55ProcessTreeIds -RootProcessId $RootProcessId)
  # @() 承接后必须强制成 list，否则单个元素会被展开成裸 int/tuple 传给 GraphApi。
  $candidates = New-Object System.Collections.ArrayList
  $null = $candidates.Add([int]$RootProcessId)
  foreach ($c in $before) { $null = $candidates.Add([int]$c) }
  $candidateList = [int[]]@($candidates | Select-Object -Unique)
  $aliveBefore = [int[]]@($candidateList | Where-Object { Test-R55PidAlive -ProcessId $_ } | Sort-Object -Unique)

  $taskkillOutput = ''
  try {
    $taskkillOutput = (& taskkill /T /F /PID $RootProcessId 2>&1 | Out-String).Trim()
  } catch {
    $taskkillOutput = 'taskkill failed: ' + $_.Exception.Message
  }

  if ($SettleMilliseconds -gt 0) { Start-Sleep -Milliseconds $SettleMilliseconds }

  $residual = [int[]]@($candidateList | Where-Object { Test-R55PidAlive -ProcessId $_ } | Sort-Object -Unique)
  return [pscustomobject]@{
    rootProcessId    = $RootProcessId
    treeBefore       = $before
    aliveBefore      = $aliveBefore
    taskkillOutput   = $taskkillOutput
    residualAfter    = $residual
    reclaimedAll     = ($residual.Count -eq 0)
  }
}

function Get-R55StdoutSignal {
  <#
    .SYNOPSIS
      从 stdout JSONL 里提取可观测事实：帧数、tool 调用、拒绝、final 帧。
    .DESCRIPTION
      「拒绝」的判定只认结构化错误码/沙箱拒绝标记，不认提示词文本。
      返回的 deniedCount 是实际发生的工具层拒绝次数，可作为负向测试的证据来源。
  #>
  param([Parameter(Mandatory)][string]$StdoutJsonlPath)
  $frames = 0
  $toolCalls = New-Object System.Collections.ArrayList
  $denials = New-Object System.Collections.ArrayList
  $finalText = $null
  $sessionId = $null
  $parseErrors = 0

  $lines = Read-R55FileLinesShared -Path $StdoutJsonlPath
  foreach ($line in $lines) {
    if ([string]::IsNullOrWhiteSpace($line)) { continue }
    $obj = $null
    try { $obj = $line | ConvertFrom-Json } catch { $parseErrors++; continue }
    $frames++
    $typeProp = $obj.PSObject.Properties['type']
    $type = if ($typeProp) { [string]$typeProp.Value } else { '' }
    switch ($type) {
      'session' {
        $sp = $obj.PSObject.Properties['sessionId']
        if ($sp) { $sessionId = [string]$sp.Value }
      }
      'tool_call' {
        $tp = $obj.PSObject.Properties['tool']
        $cp = $obj.PSObject.Properties['callId']
        $null = $toolCalls.Add([pscustomobject]@{
          tool   = if ($tp) { [string]$tp.Value } else { '' }
          callId = if ($cp) { [string]$cp.Value } else { '' }
        })
      }
      'tool_result' {
        $statusProp = $obj.PSObject.Properties['status']
        $status = if ($statusProp) { [string]$statusProp.Value } else { '' }
        $errProp = $obj.PSObject.Properties['error']
        $code = ''
        $name = ''
        if ($errProp -and $errProp.Value) {
          $c = $errProp.Value.PSObject.Properties['code']
          $n = $errProp.Value.PSObject.Properties['name']
          if ($c) { $code = [string]$c.Value }
          if ($n) { $name = [string]$n.Value }
        }
        $cp = $obj.PSObject.Properties['callId']
        $resProp = $obj.PSObject.Properties['result']
        $text = if ($resProp) { [string]$resProp.Value } else { '' }
        # 只认沙箱/权限层的结构化拒绝，不把普通业务错误当拒绝证据。
        $isSandboxDenial = ($code -eq 'FS_SANDBOX_DENIED') -or ($name -eq 'FsError' -and $text -match 'file access denied under .* mode') -or ($text -match '\[sandbox: .*denied')
        if ($status -eq 'error' -and $isSandboxDenial) {
          $null = $denials.Add([pscustomobject]@{
            callId = if ($cp) { [string]$cp.Value } else { '' }
            code   = $code
            name   = $name
            text   = $text
          })
        }
      }
      'final' {
        $tp = $obj.PSObject.Properties['text']
        if ($tp) { $finalText = [string]$tp.Value }
      }
    }
  }

  return [pscustomobject]@{
    frames        = $frames
    parseErrors   = $parseErrors
    sessionId     = $sessionId
    toolCallCount = $toolCalls.Count
    toolCalls     = @($toolCalls)
    deniedCount   = $denials.Count
    denials       = @($denials)
    hasFinal      = ($null -ne $finalText)
    finalText     = $finalText
  }
}

function Update-R55ProgressFromStdout {
  <#
    .SYNOPSIS
      R54 生命周期探针：把 stdout 增长翻译成 R54 的进展事件。
    .DESCRIPTION
      这是 R54.Lifecycle 与真实进程之间的唯一桥接点：
        * 输出字节增长 -> Update-R54ChildProgress -Kind token（真实业务进展）
        * 进程已退出   -> 依据退出码 + final 帧写入 complete / failure
        * 进程消失但无终态证据 -> failure，绝不判 COMPLETE
      探针只做副作用，不返回值（R54 已处理 null 返回值）。
  #>
  param(
    [Parameter(Mandatory)]$Tracker,
    [Parameter(Mandatory)][string]$StdoutJsonlPath,
    [Parameter(Mandatory)]$State,
    [int]$ProcessId,
    [int]$ExitGraceMilliseconds = 800
  )

  $len = Read-R55FileLengthShared -Path $StdoutJsonlPath
  if ($len -ge 0 -and $len -gt $State.LastLength) {
    $State.LastLength = $len
    $State.GrewAtCount++
    # 输出增长是真实业务进展，据此刷新 LastProgressUtc。
    $null = Update-R54ChildProgress -Tracker $Tracker -Kind 'token' -NowUtc ([datetime]::UtcNow)
  }

  # 进程存活检查：用「PID + 启动时间」而不是裸 PID。
  $alive = $false
  if ($ProcessId -gt 0) {
    if ($State.ProcessStartUtc -ne [datetime]::MinValue) {
      $cmp = Compare-R55ProcessIdentity -ProcessId $ProcessId -ExpectedStartUtc $State.ProcessStartUtc
      $alive = ($cmp.alive -and $cmp.sameProcess)
      if ($cmp.pidReuseDetected) { $State.PidReuseDetected = $true }
    } else {
      $alive = Test-R55PidAlive -ProcessId $ProcessId
    }
  }

  if (-not $alive) {
    if ($State.TerminalRecorded) { return }

    # 宽限期：进程刚退出时，输出泵可能还有最后一帧（尤其是 final 帧）未刷盘。
    # 若此刻立即判定，会把「退出码 0 + 有 final 帧」误判成 PROTOCOL/FAILED。
    # 先在宽限期内保持 RUNNING（发心跳，不冒认进展），宽限期满再定终态。
    $nowUtc = [datetime]::UtcNow
    if ($null -eq $State.ProcessGoneUtc) {
      $State.ProcessGoneUtc = $nowUtc
      $null = Update-R54ChildProgress -Tracker $Tracker -Kind 'heartbeat' -NowUtc $nowUtc
      return
    }
    $goneMs = ($nowUtc - $State.ProcessGoneUtc).TotalMilliseconds
    if ($goneMs -lt $ExitGraceMilliseconds) {
      $null = Update-R54ChildProgress -Tracker $Tracker -Kind 'heartbeat' -NowUtc $nowUtc
      return
    }

    # 宽限期已过：此时最终输出已落盘，读取才是可信的。
    $exitCode = $null
    if ($null -ne $State.ProcessObject) {
      try {
        if ($State.ProcessObject.HasExited) { $exitCode = $State.ProcessObject.ExitCode }
      } catch { $exitCode = $null }
    }
    $signal = Get-R55StdoutSignal -StdoutJsonlPath $StdoutJsonlPath
    $State.FinalFramePresent = $signal.hasFinal
    $State.ExitCode = $exitCode
    $State.TerminalRecorded = $true

    if ($exitCode -eq 0 -and $signal.hasFinal) {
      # 只有「退出码 0 + 有 final 帧」才算 Worker 自报完成；这只是 workerStatus。
      $null = Update-R54ChildProgress -Tracker $Tracker -Kind 'complete' -NowUtc ([datetime]::UtcNow) -Message 'WORKER_FINAL_FRAME_PRESENT'
    } else {
      $why = if ($null -eq $exitCode) { 'PROCESS_VANISHED_WITHOUT_EXIT_CODE' }
             elseif ($exitCode -ne 0) { 'NONZERO_EXIT_' + $exitCode }
             else { 'EXIT_ZERO_WITHOUT_FINAL_FRAME' }
      $null = Update-R54ChildProgress -Tracker $Tracker -Kind 'failure' -NowUtc ([datetime]::UtcNow) -Message $why
    }
  }
}

function Get-R55TransientFailureCategory {
  <#
    .SYNOPSIS
      从 Worker 的 stdout / stderr / final 帧里识别瞬时故障类别。
    .DESCRIPTION
      复用 R54.Reviewer 的 Get-R54ErrorCategory（不重复实现分类规则）。
      只有这些类别允许重试：RATE_LIMIT / TIMEOUT / SERVER / EMPTY_RESPONSE / TRANSPORT。
      业务失败（OTHER，例如测试断言失败、协议错误）不重试——重试只会重复浪费额度。
      真实 429/503 绝不能被当成「Worker 业务逻辑失败」。
  #>
  param(
    [string]$StdoutJsonlPath,
    [string]$StderrPath,
    [int]$ExitCode = 0
  )
  if (-not $script:R54ClassifierAvailable -or -not (Get-Command Get-R54ErrorCategory -ErrorAction SilentlyContinue)) {
    return [pscustomobject]@{ category = 'OTHER'; retryable = $false; detail = 'classifier unavailable' }
  }

  $detail = ''
  $category = 'OTHER'

  # 1) final 帧里的结构化 reason/error（最权威）
  if ($StdoutJsonlPath -and (Test-Path -LiteralPath $StdoutJsonlPath)) {
    foreach ($line in (Read-R55FileLinesShared -Path $StdoutJsonlPath)) {
      if ($line -notmatch '"(reason|error)"') { continue }
      try { $o = $line | ConvertFrom-Json } catch { continue }
      $reasonProp = $o.PSObject.Properties['reason']
      if ($reasonProp -and $reasonProp.Value) {
        $errProp = $reasonProp.Value.PSObject.Properties['error']
        if ($errProp -and $errProp.Value) {
          $detail = [string]$errProp.Value.PSObject.Properties['message'].Value
          $cat = Get-R54ErrorCategory -Error $errProp.Value
          if ($cat -ne 'OTHER') { $category = $cat }
        }
      }
    }
  }

  # 2) stderr 文本（dsh 会把 "dsh: RATE_LIMIT: 429: ..." 写这里）
  if ($category -eq 'OTHER' -and $StderrPath -and (Test-Path -LiteralPath $StderrPath)) {
    $errLines = Read-R55FileLinesShared -Path $StderrPath
    $tail = @($errLines | Select-Object -Last 40) -join ' '
    if (-not [string]::IsNullOrWhiteSpace($tail)) {
      $detail = $tail.Trim()
      $cat = Get-R54ErrorCategory -Error $tail
      if ($cat -ne 'OTHER') { $category = $cat }
    }
  }

  $retryable = @('RATE_LIMIT', 'TIMEOUT', 'SERVER', 'EMPTY_RESPONSE', 'TRANSPORT') -contains $category
  return [pscustomobject]@{
    category  = $category
    retryable = $retryable
    detail    = $detail
  }
}

Export-ModuleMember -Function Read-R55FileLengthShared, Read-R55FileLinesShared, Test-R55PidAlive,
  Get-R55ProcessIdentity, Compare-R55ProcessIdentity, Get-R55ProcessTreeIds, Stop-R55ProcessTree,
  Get-R55StdoutSignal, Update-R55ProgressFromStdout, Get-R55NowUtcString, Get-R55TransientFailureCategory
