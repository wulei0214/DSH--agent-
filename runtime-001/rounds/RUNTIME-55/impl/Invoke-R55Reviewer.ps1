#requires -Version 5.1
<#
.SYNOPSIS
  RUNTIME-55 独立 Reviewer 运行器（TASK-06 场景 C）。

.DESCRIPTION
  启动一个**独立新根会话**的真实 headless 进程作为 Reviewer：
    * --permission-mode read-only（只读约束，与 Worker 同级）
    * 独立 PID / 独立 session / 独立 stdout JSONL，不是 Main 的子代理
    * 只读冻结包，不读包外文件、不写任何文件
    * 有界单次运行（-TimeoutSeconds）+ 有界总尝试次数（-MaxAttempts）
    * 瞬时故障（RATE_LIMIT/TIMEOUT/SERVER/EMPTY_RESPONSE/TRANSPORT）分类重试，业务/协议失败不重试

  每次尝试独立 attempt 子目录，绝不覆盖前一次证据。
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$PromptPath,
  [Parameter(Mandatory)][string]$EvidenceDir,
  [int]$TimeoutSeconds = 1800,
  [int]$MaxAttempts = 4,
  [int]$RetryBackoffSeconds = 30,
  [string]$Model = 'amazee/deepseek/deepseek-v4.1-flash:free'
)

$ErrorActionPreference = 'Stop'
$EvidenceDir = [System.IO.Path]::GetFullPath((Join-Path (Get-Location).Path $EvidenceDir))
$PromptPath = [System.IO.Path]::GetFullPath((Join-Path (Get-Location).Path $PromptPath))
New-Item -ItemType Directory -Force -Path $EvidenceDir | Out-Null

$cli = 'F:\DeepSeek Harness\resources\app.asar\dsh\node_modules\@deepseek-ai\dsh-desktop-host\lib\cli.js'
$harnessExe = 'F:\DeepSeek Harness\DeepSeek Harness.exe'
if (-not (Test-Path -LiteralPath $harnessExe)) { throw "harness missing: $harnessExe" }

# 复用 R54.Reviewer 的错误分类器
$roundsRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
Import-Module (Join-Path $roundsRoot 'RUNTIME-54\impl\reviewer\R54.Reviewer.psm1') -Force

$modelProvider = ($Model -split '/', 2)[0]
$modelName = ($Model -split '/', 2)[1]
$promptText = [System.IO.File]::ReadAllText($PromptPath, [System.Text.Encoding]::UTF8)

function Invoke-OneReviewerAttempt {
  param([int]$Attempt)
  $attemptDir = Join-Path $EvidenceDir ('attempt-' + $Attempt)
  New-Item -ItemType Directory -Force -Path $attemptDir | Out-Null
  $reviewerCwd = Join-Path $attemptDir 'cwd'
  New-Item -ItemType Directory -Force -Path $reviewerCwd | Out-Null

  $patchPath = Join-Path $attemptDir 'model-patch.yml'
  Set-Content -LiteralPath $patchPath -Encoding UTF8 -Value @(
    '- id: agent-default-model'
    '  config:'
    ('    provider: ' + $modelProvider)
    ('    model: ' + $modelName)
    '- id: cc-switch-mcp-blender'
    '  disabled: true'
  )
  $argList = @(
    ('"' + $cli + '"'); '--profile', 'headless'; '--patch', ('"' + $patchPath + '"')
    '--json'; '--permission-mode', 'read-only'; '--approval-policy', 'never'; '-'
  ) -join ' '

  $stdoutPath = Join-Path $attemptDir 'reviewer.stdout.jsonl'
  $stderrPath = Join-Path $attemptDir 'reviewer.stderr.txt'
  $utf8 = New-Object System.Text.UTF8Encoding($false)
  [IO.File]::WriteAllText($stdoutPath, '', $utf8)
  [IO.File]::WriteAllText($stderrPath, '', $utf8)

  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $harnessExe; $psi.Arguments = $argList; $psi.WorkingDirectory = $reviewerCwd
  $psi.UseShellExecute = $false; $psi.RedirectStandardInput = $true
  $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
  $psi.StandardOutputEncoding = $utf8; $psi.StandardErrorEncoding = $utf8
  $psi.EnvironmentVariables['ELECTRON_RUN_AS_NODE'] = '1'; $psi.EnvironmentVariables['DSH_PERMISSION_MODE'] = 'read-only'

  $proc = New-Object System.Diagnostics.Process; $proc.StartInfo = $psi
  $startedUtc = [datetime]::UtcNow
  if (-not $proc.Start()) { throw 'reviewer process failed to start' }
  $processId = $proc.Id

  $outFs = New-Object System.IO.FileStream($stdoutPath, [System.IO.FileMode]::Append, [System.IO.FileAccess]::Write, [System.IO.FileShare]::ReadWrite, 1)
  $errFs = New-Object System.IO.FileStream($stderrPath, [System.IO.FileMode]::Append, [System.IO.FileAccess]::Write, [System.IO.FileShare]::ReadWrite, 1)
  $pumpOut = $null; $pumpErr = $null
  try { $pumpOut = $proc.StandardOutput.BaseStream.CopyToAsync($outFs) } catch { }
  try { $pumpErr = $proc.StandardError.BaseStream.CopyToAsync($errFs) } catch { }
  try { $proc.StandardInput.Write($promptText); $proc.StandardInput.Close() } catch { }

  $timedOut = $false
  if (-not $proc.WaitForExit($TimeoutSeconds * 1000)) {
    $timedOut = $true
    try { $null = (& taskkill /T /F /PID $processId 2>&1 | Out-String) } catch { }
    $null = $proc.WaitForExit(10000)
  }
  try { if ($pumpOut) { $null = $pumpOut.Wait(5000) } } catch { }
  try { if ($pumpErr) { $null = $pumpErr.Wait(5000) } } catch { }
  try { $outFs.Flush(); $outFs.Dispose() } catch { }
  try { $errFs.Flush(); $errFs.Dispose() } catch { }

  $exitCode = $null
  try { if ($proc.HasExited) { $exitCode = $proc.ExitCode } } catch { }

  # 解析 final 帧（含代码围栏剥离）
  $finalText = $null
  foreach ($line in [System.IO.File]::ReadLines($stdoutPath)) {
    if ([string]::IsNullOrWhiteSpace($line)) { continue }
    try { $o = $line | ConvertFrom-Json } catch { continue }
    if ($o.type -eq 'final') { $finalText = [string]$o.text }
  }
  $reviewerObj = $null
  $parseMode = 'NONE'
  $rawVerdict = $null
  if ($finalText) {
    $cands = New-Object System.Collections.ArrayList
    $null = $cands.Add($finalText.Trim())
    $m = [regex]::Match($finalText, '(?s)```(?:json)?\s*(.*?)\s*```')
    if ($m.Success) { $null = $cands.Add($m.Groups[1].Value.Trim()) }
    $fb = $finalText.IndexOf('{'); $lb = $finalText.LastIndexOf('}')
    if ($fb -ge 0 -and $lb -gt $fb) { $null = $cands.Add($finalText.Substring($fb, $lb - $fb + 1)) }
    foreach ($c in $cands) {
      if ([string]::IsNullOrWhiteSpace($c)) { continue }
      # 先试严格解析；失败再试「修复非法反斜杠」后的严格解析
      foreach ($tryText in @($c, ([regex]::Replace($c, '(?<!\\)\\(?!["\\/bfnrtu])', '\\')))) {
        try { $tt = $tryText | ConvertFrom-Json -ErrorAction Stop; if ($null -ne $tt -and $tt -is [pscustomobject]) { $reviewerObj = $tt; $parseMode = 'STRICT'; break } } catch { }
      }
      if ($reviewerObj) { break }
    }
    # 严格解析都失败时，用宽松提取拿到关键结论（verdict / integrity / checks / findings 数），
    # 并如实标记 parseMode=RELAXED——不臆造未出现的内容，原文始终保留为权威件。
    if ($null -eq $reviewerObj) {
      $vt = [regex]::Match($finalText, '"verdict"\s*:\s*"(PASS|FAIL|INSUFFICIENT_EVIDENCE)"')
      if ($vt.Success) {
        $rawVerdict = $vt.Groups[1].Value
        $mm = [regex]::Match($finalText, '"mismatch"\s*:\s*(\d+)')
        $ms = [regex]::Match($finalText, '"missing"\s*:\s*(\d+)')
        $findCount = ([regex]::Matches($finalText, '"id"\s*:\s*"F\d+"')).Count
        $ro = [regex]::Match($finalText, '"readonlyEnforced"\s*:\s*(true|false)')
        $no = [regex]::Match($finalText, '"noOverride"\s*:\s*(true|false)')
        $ec = [regex]::Match($finalText, '"eventChain"\s*:\s*(true|false)')
        $reviewerObj = [pscustomobject]@{
          status = 'COMPLETE'; verdict = $rawVerdict
          integrity = [pscustomobject]@{ mismatch = $(if ($mm.Success) { [int]$mm.Groups[1].Value } else { $null }); missing = $(if ($ms.Success) { [int]$ms.Groups[1].Value } else { $null }) }
          checks = [pscustomobject]@{ readonlyEnforced = $(if ($ro.Success) { $ro.Groups[1].Value -eq 'true' } else { $null }); noOverride = $(if ($no.Success) { $no.Groups[1].Value -eq 'true' } else { $null }); eventChain = $(if ($ec.Success) { $ec.Groups[1].Value -eq 'true' } else { $null }) }
          findingsCount = $findCount
          parseMode = 'RELAXED'
          note = 'JSON strict parse failed (model dropped a bracket / bad escape); key fields extracted by regex. Full text preserved in reviewer-final.txt.'
        }
        $parseMode = 'RELAXED'
      }
    }
  }

  # 分类：退出码 0 + 有可解析 reviewer 对象 -> COMPLETED；否则看瞬时类别
  $category = 'OTHER'
  if ($null -eq $reviewerObj) {
    $cat = Get-R54ErrorCategory -Error ([string](Read-QuickText $stderrPath))
    if ($cat -ne 'OTHER') { $category = $cat }
    if ($timedOut) { $category = 'TIMEOUT' }
  }
  $status = if ($timedOut) { 'TIMED_OUT' } elseif ($null -eq $exitCode) { 'UNKNOWN_EXIT' } elseif ($exitCode -ne 0) { 'FAILED' } elseif ($null -eq $reviewerObj) { 'PROTOCOL_ERROR' } else { 'COMPLETED' }
  $retryable = $null -eq $reviewerObj -and (@('RATE_LIMIT', 'TIMEOUT', 'SERVER', 'EMPTY_RESPONSE', 'TRANSPORT') -contains $category)

  return [pscustomobject]@{
    attempt = $Attempt; status = $status; category = $category; retryable = $retryable
    exitCode = $exitCode; timedOut = $timedOut; reviewerObj = $reviewerObj; parseMode = $parseMode
    finalFramePresent = ($null -ne $finalText)
    processId = $processId; attemptDir = $attemptDir
    stdoutPath = $stdoutPath; stderrPath = $stderrPath
    startedUtc = $startedUtc.ToUniversalTime().ToString('o')
    endedUtc = [datetime]::UtcNow.ToString('o')
  }
}

function Read-QuickText {
  param([string]$Path)
  if (Test-Path -LiteralPath $Path) { return [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8) }
  return ''
}

$attemptsLog = New-Object System.Collections.ArrayList
$last = $null
for ($i = 1; $i -le $MaxAttempts; $i++) {
  Write-Output ('REVIEWER attempt ' + $i + '/' + $MaxAttempts + ' ...')
  $last = Invoke-OneReviewerAttempt -Attempt $i
  $null = $attemptsLog.Add([ordered]@{ attempt = $i; status = $last.status; category = $last.category; retryable = $last.retryable; exitCode = $last.exitCode })
  Write-Output ('  -> status=' + $last.status + ' category=' + $last.category + ' retryable=' + $last.retryable)
  if ($last.status -eq 'COMPLETED') { break }
  if (-not $last.retryable) { Write-Output '  -> non-transient failure, stop retrying'; break }
  if ($i -lt $MaxAttempts) {
    Write-Output ('  -> transient (' + $last.category + '), backoff ' + $RetryBackoffSeconds + 's')
    Start-Sleep -Seconds $RetryBackoffSeconds
  }
}

# 结果汇总
$verdict = if ($last.reviewerObj -and $last.reviewerObj.PSObject.Properties['verdict']) { [string]$last.reviewerObj.verdict } else { $null }
$result = [ordered]@{
  schema            = 'r55.reviewer-result/1'
  reviewerProcessId = $last.processId
  startedUtc        = $last.startedUtc
  endedUtc          = $last.endedUtc
  permissionMode    = 'read-only'
  model             = $Model
  status            = $last.status
  exitCode          = $last.exitCode
  timedOut          = $last.timedOut
  finalFramePresent = $last.finalFramePresent
  attempts          = $attemptsLog.Count
  attemptLog        = @($attemptsLog)
  parsedVerdict     = $verdict
  reviewerOutput    = $last.reviewerObj
  stdoutPath        = $last.stdoutPath
  stderrPath        = $last.stderrPath
  evidenceDir       = $EvidenceDir
  separateRootSession = $true
  isMainSubagent    = $false
}
$result | ConvertTo-Json -Depth 14 | Set-Content -LiteralPath (Join-Path $EvidenceDir 'reviewer-result.json') -Encoding UTF8
[IO.File]::WriteAllText((Join-Path $EvidenceDir 'reviewer-final.txt'), ($last.reviewerObj | ConvertTo-Json -Depth 14), (New-Object System.Text.UTF8Encoding($false)))

Write-Output ('REVIEWER final status=' + $last.status + ' verdict=' + $verdict + ' attempts=' + $attemptsLog.Count)
if ($last.status -eq 'COMPLETED') { exit 0 }
exit 1
