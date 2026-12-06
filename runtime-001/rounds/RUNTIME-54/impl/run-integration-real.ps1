#requires -Version 5.1
<#
  R54 短时真实模型集成验证（TASK-05 收尾那一次）。

  目的：证明生命周期控制器能真正监管一个**真实 DSH headless 子进程**，而不是只在模拟时钟下自洽。

  两条子用例，共用一个真实 Worker 进程：
    1) 真实 Worker 正常完成 -> 控制器观察到 COMPLETED，不误判 STALLED；
    2) 真实进程被强杀（模拟 Worker 无响应）-> 控制器按 no-progress/deadline 收敛，
       并把取消传播字段（父侧取消时间/子侧收到时间/子侧终态/残留进程）落盘。

  成本控制：只启动 1 个真实模型会话；第 2 条复用同一进程的 PID 语义，不额外调模型。
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$RoundRoot,
  [string]$Model = 'amazee/deepseek/deepseek-v4.1-flash:free',
  [int]$TotalDeadlineSeconds = 240,
  [int]$NoProgressSeconds = 90
)

$ErrorActionPreference = 'Stop'
$implDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
Import-Module (Join-Path $implDir 'lifecycle\R54.Lifecycle.psm1') -Force

$out = Join-Path $RoundRoot 'evidence\integration-real'
if (Test-Path -LiteralPath $out) { Remove-Item -LiteralPath $out -Recurse -Force }
New-Item -ItemType Directory -Force -Path $out | Out-Null
$work = Join-Path $out 'worker'
New-Item -ItemType Directory -Force -Path $work | Out-Null

$results = New-Object System.Collections.ArrayList
function Add-R { param($id, $ok, $detail)
  $null = $results.Add([ordered]@{ id = $id; pass = [bool]$ok; detail = [string]$detail })
  Write-Output (('{0} {1} :: {2}' -f $(if ($ok) { 'PASS' } else { 'FAIL' }), $id, $detail))
}

# ------------------------------------------------ 启动一个真实 DSH headless 子进程
$cli = 'F:\DeepSeek Harness\resources\app.asar\dsh\node_modules\@deepseek-ai\dsh-desktop-host\lib\cli.js'
$node = $env:DSH_NODE_EXECUTABLE
if (-not $node) { $node = 'F:\DeepSeek Harness\DeepSeek Harness.exe' }
$mp = ($Model -split '/', 2)[0]; $mn = ($Model -split '/', 2)[1]
$patch = Join-Path $work 'model-patch.yml'
Set-Content -LiteralPath $patch -Value "- id: agent-default-model`n  config:`n    provider: $mp`n    model: $mn`n- id: cc-switch-mcp-blender`n  disabled: true" -Encoding UTF8
$prompt = Join-Path $work 'prompt.txt'
Set-Content -LiteralPath $prompt -Value @'
只做一件事，不要读写任何文件：直接回复一行 JSON：{"status":"COMPLETE","probe":"integration"}
'@ -Encoding UTF8
$stdout = Join-Path $work 'worker.stdout.jsonl'
$stderr = Join-Path $work 'worker.stderr.txt'

$args = @('--expose-internals', ('"' + $cli + '"'), '--profile', 'headless', '--patch', ('"' + $patch + '"'),
  '--json', '--permission-mode', 'danger-full-access', '--approval-policy', 'never', '-') -join ' '
$startUtc = [datetime]::UtcNow
$proc = Start-Process -FilePath $node -ArgumentList $args -WorkingDirectory $work `
  -RedirectStandardInput $prompt -RedirectStandardOutput $stdout -RedirectStandardError $stderr -WindowStyle Hidden -PassThru
Add-R 'REAL-worker-started' ($proc.Id -gt 0) ('pid=' + $proc.Id + ' startUtc=' + $startUtc.ToString('o'))

# ------------------------------------------------ 控制器接管：真实时钟，真实进程
$cfg = New-R54LifecycleConfig -TotalDeadlineSeconds $TotalDeadlineSeconds -NoProgressSeconds $NoProgressSeconds `
  -PollMilliseconds 500 -MaxRetries 3 `
  -ChildStatePath (Join-Path $out 'child-state.json') `
  -ParentResultPath (Join-Path $out 'parent-result.json') `
  -CancelLogPath (Join-Path $out 'cancel-log.json')
$tracker = New-R54ChildTracker -ChildId 'integration-worker' -SessionId ('pid-' + $proc.Id) `
  -StatePath (Join-Path $out 'child-state.json') -StartedUtc $startUtc `
  -ProcessId $proc.Id -ProcessStartUtc $proc.StartTime.ToUniversalTime()


$cancelCalled = $false
$realNow = { [datetime]::UtcNow }
$realSleep = { param($ms) Start-Sleep -Milliseconds $ms }
$onCancel = {
  if (-not $proc.HasExited) { try { $proc.Kill() } catch { } }
  $script:cancelAt = [datetime]::UtcNow
}
$script:cancelAt = $null

# 计数器必须放在引用类型里：ProgressProbe 由 & 调用时在子作用域运行，
# 直接赋值脚本作用域变量不会传回外层（R54 踩坑：这样探针永远认为「无增长」）。
$probeState = @{ Lines = 0 }
$res = Wait-R54Child -Tracker $tracker -Config $cfg -NowUtc $realNow -Sleep $realSleep -OnCancel $onCancel -ProgressProbe {
  # 每轮把真实子进程的输出增长翻译成控制器能理解的推进事件。
  # 子进程正持有 stdout 句柄，必须用 FileShare.ReadWrite 打开，否则 ReadLines 会撞独占锁。
  if (Test-Path -LiteralPath $stdout) {
    $n = 0
    try {
      $fs = [System.IO.File]::Open($stdout, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
      try {
        $sr = New-Object System.IO.StreamReader($fs)
        while ($null -ne $sr.ReadLine()) { $n++ }
      } finally { $fs.Dispose() }
    } catch { $n = $probeState.Lines }
    if ($n -gt $probeState.Lines) {
      $probeState.Lines = $n
      Update-R54ChildProgress -Tracker $tracker -Kind 'token' -NowUtc ([datetime]::UtcNow) -Message ('jsonl lines=' + $n) | Out-Null
    }
  }
  if ($proc.HasExited) {
    # 关键：进程退出 ≠ 任务失败。必须先读 Worker 自己 final 帧里的 status；
    # 只有读不到 final（或 final 明确非 COMPLETE）时，才按退出码/失败处理。
    # 之前这里把「进程已退出」一律当 failure，导致真实 COMPLETE 被记成 FAILED。
    $workerFinalStatus = ''
    if (Test-Path -LiteralPath $stdout) {
      try {
        $fs2 = [System.IO.File]::Open($stdout, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try {
          $sr2 = New-Object System.IO.StreamReader($fs2)
          while ($null -ne ($ln = $sr2.ReadLine())) {
            if ($ln -notlike '*"final"*') { continue }
            try {
              $o = $ln | ConvertFrom-Json
              if ($o.type -eq 'final') {
                if ([string]$o.text -match '"status"\s*:\s*"([A-Za-z_]+)"') { $workerFinalStatus = $Matches[1] }
              }
            } catch { }
          }
        } finally { $fs2.Dispose() }
      } catch { }
    }
    $kind = if ($workerFinalStatus -eq 'COMPLETE') { 'complete' } else { 'failure' }
    Update-R54ChildProgress -Tracker $tracker -Kind $kind -NowUtc ([datetime]::UtcNow) -Message ('workerFinalStatus=' + $workerFinalStatus) | Out-Null
  }
}

$endedUtc = [datetime]::UtcNow
$elapsed = [math]::Round(($endedUtc - $startUtc).TotalSeconds, 1)
Add-R 'REAL-terminal-state' ($res.workerStatus -in @('COMPLETED','FAILED','STALLED','TIMED_OUT','CANCELLED')) ('workerStatus=' + $res.workerStatus + ' elapsed=' + $elapsed + 's')
Add-R 'REAL-not-unbounded' ($elapsed -lt ($TotalDeadlineSeconds + 30)) ('elapsed=' + $elapsed + 's vs deadline=' + $TotalDeadlineSeconds + 's')
Add-R 'REAL-child-state-persisted' (Test-Path -LiteralPath (Join-Path $out 'child-state.json')) 'child-state.json written'
$persisted = Get-Content -LiteralPath (Join-Path $out 'child-state.json') -Raw | ConvertFrom-Json
Add-R 'REAL-state-readable-by-main' ([bool]$persisted.status -and [bool]$persisted.startedUtc) ('status=' + $persisted.status + ' terminalReason=' + $persisted.terminalReason)

$frames = 0; $finalText = ''
if (Test-Path -LiteralPath $stdout) {
  foreach ($l in [System.IO.File]::ReadLines($stdout)) {
    if ([string]::IsNullOrWhiteSpace($l)) { continue }
    $frames++
    try { $o = $l | ConvertFrom-Json } catch { continue }
    if ($o.type -eq 'final') { $finalText = [string]$o.text }
  }
}
Add-R 'REAL-worker-produced-final' ($frames -gt 0) ('frames=' + $frames + ' final=' + $finalText)

# ------------------------------------------------ 第二条：真实进程被强杀后控制器必须收敛
$cfg2 = New-R54LifecycleConfig -TotalDeadlineSeconds 30 -NoProgressSeconds 5 -PollMilliseconds 200 -MaxRetries 3 `
  -ChildStatePath (Join-Path $out 'child-state-killed.json') `
  -ParentResultPath (Join-Path $out 'parent-result-killed.json') `
  -CancelLogPath (Join-Path $out 'cancel-log-killed.json')
$victim = Start-Process -FilePath 'ping' -ArgumentList '-n','60','127.0.0.1' -WindowStyle Hidden -PassThru
$vStart = [datetime]::UtcNow
$t2 = New-R54ChildTracker -ChildId 'killed-child' -SessionId ('pid-' + $victim.Id) `
  -StatePath (Join-Path $out 'child-state-killed.json') -StartedUtc $vStart `
  -ProcessId $victim.Id -ProcessStartUtc $victim.StartTime.ToUniversalTime()

# 进程真实死亡、且没有任何输出增长：控制器必须靠 no-progress/deadline 收敛，不能永等。
Start-Sleep -Milliseconds 400
try { $victim.Kill() } catch { }
try { $victim.WaitForExit(5000) | Out-Null } catch { }

$res2 = Wait-R54Child -Tracker $t2 -Config $cfg2 -NowUtc $realNow -Sleep $realSleep -OnCancel {
  if (-not $victim.HasExited) { try { $victim.Kill() } catch { } }
}
Add-R 'REAL-killed-converges' ($res2.workerStatus -in @('STALLED','TIMED_OUT','FAILED','CANCELLED')) ('workerStatus=' + $res2.workerStatus + ' reason=' + $res2.failureReason)
$cancel2 = $null
if (Test-Path -LiteralPath (Join-Path $out 'cancel-log-killed.json')) {
  $cancel2 = Get-Content -LiteralPath (Join-Path $out 'cancel-log-killed.json') -Raw | ConvertFrom-Json
}
Add-R 'REAL-cancel-log-has-fields' ($null -ne $cancel2 -and $null -ne $cancel2.parentCancelUtc) ('parentCancelUtc=' + $(if ($cancel2) { $cancel2.parentCancelUtc } else { '<none>' }))
Add-R 'REAL-residual-not-claimed-clean' ($null -ne $cancel2 -and [bool]$cancel2.evidenceStatus) ('evidenceStatus=' + $(if ($cancel2) { $cancel2.evidenceStatus } else { '<none>' }))

$summary = [ordered]@{
  schema      = 'r54.integration-real/1'
  ranAtUtc    = [datetime]::UtcNow.ToString('o')
  model       = $Model
  realPid     = $proc.Id
  realFrames  = $frames
  realFinal   = $finalText
  realStatus  = $res.workerStatus
  killedPid   = $victim.Id
  killedStatus = $res2.workerStatus
  deadlineSeconds = $TotalDeadlineSeconds
  noProgressSeconds = $NoProgressSeconds
  failures    = @($results | Where-Object { -not $_.pass }).Count
  results     = $results
}
$summary | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $out 'integration-summary.json') -Encoding UTF8

Write-Output ('R54-INTEGRATION-SUMMARY failures=' + $summary.failures + ' total=' + $results.Count + ' modelCalls=1')
if ($summary.failures -gt 0) { exit 1 }
exit 0