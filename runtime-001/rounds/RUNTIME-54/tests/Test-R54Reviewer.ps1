#requires -Version 5.1
<#
  RUNTIME-54 Reviewer 可靠性测试（RC-4 / RC-5 / RC-6 / RC-7 / RC-7b + 原子写与恢复）

  确定性：时间通过 -NowUtc / -Sleep 注入，不启动真实模型、不做真实等待。
  RC-5 的进程死亡用例使用真实短命进程，但不依赖固定 PID。
#>
[CmdletBinding()]
param(
  [string]$ModulePath,
  [string]$OutDir
)

$ErrorActionPreference = 'Stop'
$scriptRoot = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ModulePath) { $ModulePath = Join-Path $scriptRoot '..\impl\reviewer\R54.Reviewer.psm1' }
if (-not $OutDir) { $OutDir = Join-Path $scriptRoot '..\evidence\rc-reviewer' }
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$results = New-Object System.Collections.ArrayList
$script:failures = 0

function Add-Result {
  param([string]$Id, [bool]$Pass, [string]$Detail)
  $null = $results.Add([ordered]@{ id = $Id; pass = $Pass; detail = $Detail; atUtc = (Get-Date).ToUniversalTime().ToString('o') })
  if (-not $Pass) { $script:failures++ }
  Write-Output (('{0} {1} :: {2}' -f $(if ($Pass) { 'PASS' } else { 'FAIL' }), $Id, $Detail))
}

function Write-Summary {
  $summary = [ordered]@{
    schema   = 1
    ranAtUtc = (Get-Date).ToUniversalTime().ToString('o')
    module   = $ModulePath
    failures = $script:failures
    results  = $results
  }
  $summary | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $OutDir 'test-output.json') -Encoding UTF8
}

function New-Clock {
  param([datetime]$Start = [datetime]'2026-12-06T00:00:00Z')
  return @{ Now = $Start }
}

function Read-Events {
  param([string]$Path)
  if (-not (Test-Path -LiteralPath $Path)) { return @() }
  $out = New-Object System.Collections.ArrayList
  foreach ($line in [System.IO.File]::ReadLines($Path)) {
    if ([string]::IsNullOrWhiteSpace($line)) { continue }
    try { $null = $out.Add(($line | ConvertFrom-Json)) } catch { }
  }
  return $out
}

# ------------------------------------------------------------------ load
if (-not (Test-Path -LiteralPath $ModulePath)) {
  Add-Result 'MODULE-LOAD' $false ('module missing: ' + $ModulePath)
  Write-Summary
  Write-Output ('R54-REVIEWER-SUMMARY failures=' + $script:failures + ' total=' + $results.Count)
  exit 2
}
Import-Module $ModulePath -Force
Add-Result 'MODULE-LOAD' $true 'module imported'
foreach ($fn in @('Get-R54ErrorCategory','New-R54ReviewerPolicy','New-R54ReviewerRun','Add-R54Finding','Save-R54Checkpoint','Resume-R54Reviewer','Invoke-R54LlmAttempt','Write-R54ReviewerExit','Watch-R54ReviewerProcess')) {
  Add-Result ('EXPORT-' + $fn) ([bool](Get-Command $fn -ErrorAction SilentlyContinue)) 'function exported'
}

# ------------------------------------------------------------------ error classification
$cat429 = Get-R54ErrorCategory -Error ([System.Exception]::new('request failed with status 429 provider capacity is exhausted'))
$catTimeout = Get-R54ErrorCategory -Error ([System.Exception]::new('the operation timed out after 60s'))
$catServer = Get-R54ErrorCategory -Error ([System.Exception]::new('upstream returned 503 service unavailable'))
$catEmpty = Get-R54ErrorCategory -Error ([System.Exception]::new('model returned empty response'))
$catTransport = Get-R54ErrorCategory -Error ([System.Exception]::new('ECONNRESET while reading from socket'))
$catOther = Get-R54ErrorCategory -Error ([System.Exception]::new('unexpected null reference'))
Add-Result 'CAT-429' ($cat429 -eq 'RATE_LIMIT') ('category=' + $cat429)
Add-Result 'CAT-timeout' ($catTimeout -eq 'TIMEOUT') ('category=' + $catTimeout)
Add-Result 'CAT-5xx' ($catServer -eq 'SERVER') ('category=' + $catServer)
Add-Result 'CAT-empty' ($catEmpty -eq 'EMPTY_RESPONSE') ('category=' + $catEmpty)
Add-Result 'CAT-transport' ($catTransport -eq 'TRANSPORT') ('category=' + $catTransport)
Add-Result 'CAT-other' ($catOther -eq 'OTHER') ('category=' + $catOther)

# ------------------------------------------------------------------ policy bounds
$policyBad = $null
try { $policyBad = New-R54ReviewerPolicy -MaxRetries 0 -PrimaryProvider p -PrimaryModel m -BackupProvider b -BackupModel bm } catch { $policyBad = $null }
Add-Result 'POLICY-zero-retries-rejected' ($null -eq $policyBad) 'MaxRetries=0 must be rejected (unbounded/zero retry not allowed)'
$policySwitch = $null
try { $policySwitch = New-R54ReviewerPolicy -MaxSwitches 2 -PrimaryProvider p -PrimaryModel m -BackupProvider b -BackupModel bm } catch { $policySwitch = $null }
Add-Result 'POLICY-maxswitches-gt1-rejected' ($null -eq $policySwitch) 'MaxSwitches=2 must be rejected this round'
$policyNoBackup = $null
try { $policyNoBackup = New-R54ReviewerPolicy -PrimaryProvider p -PrimaryModel m } catch { $policyNoBackup = $null }
Add-Result 'POLICY-backup-required' ($null -eq $policyNoBackup) 'backup provider/model must be pre-configured'

$noSleep = { param($ms) }
$fakeNow = { $script:clk.Now }

# ------------------------------------------------------------------ RC-4: 5 consecutive failures -> bounded FAILED
$clk = New-Clock
$runDir = Join-Path $OutDir 'rig-rc4'
if (Test-Path -LiteralPath $runDir) { Remove-Item -LiteralPath $runDir -Recurse -Force }
$rawJsonl = Join-Path $runDir 'reviewer.stdout.jsonl'
New-Item -ItemType Directory -Force -Path $runDir | Out-Null
Set-Content -LiteralPath $rawJsonl -Value '{"type":"session","sessionId":"s-rc4"}' -Encoding UTF8
$pol4 = New-R54ReviewerPolicy -MaxRetries 5 -ConsecutiveFailuresToFallback 2 -MaxSwitches 0 `
  -PrimaryProvider 'amazee' -PrimaryModel 'deepseek/deepseek-v4.1-flash:free' `
  -BackupProvider 'tengxun' -BackupModel 'kimi-k3.1-pro' -RetryBackoffMs 1
$run4 = New-R54ReviewerRun -Root $runDir -SessionId 's-rc4' -Policy $pol4 -ProcessId 0 -RawJsonlPath $rawJsonl
# 计数器必须放在引用类型容器里：scriptblock 由 & 调用时运行在子作用域，$attempts4++ 只会改子作用域副本。
$seen4 = New-Object System.Collections.ArrayList
$res4 = Invoke-R54LlmAttempt -Run $run4 -NowUtc $fakeNow -Sleep $noSleep -StepId 'review-rc4' -AttemptScript {
  $null = $seen4.Add(1)
  throw [System.Exception]::new('request failed with status 429 rate limit')
}
$attempts4 = $seen4.Count
$exit4 = Get-Content -LiteralPath $run4.ExitPath -Raw | ConvertFrom-Json
Add-Result 'RC-4-terminal-failed' ($res4.terminal -eq 'FAILED') ('terminal=' + $res4.terminal)
Add-Result 'RC-4-bounded-attempts' ($attempts4 -eq 5 -and $res4.attempt -eq 5) ('attempts=' + $attempts4 + ' reported=' + $res4.attempt + ' (max 5)')
Add-Result 'RC-4-step-closed' ($res4.stepOpen -eq $false) ('stepOpen=' + $res4.stepOpen)
Add-Result 'RC-4-exit-record' ($exit4.finalStatus -eq 'FAILED') ('exit.finalStatus=' + $exit4.finalStatus + ' category=' + $exit4.lastErrorCategory)
Add-Result 'RC-4-no-switch' ($res4.switchesUsed -eq 0) ('switchesUsed=' + $res4.switchesUsed)
Add-Result 'RC-4-retry-events' (@(Read-Events -Path $run4.EventPath | Where-Object { $_.eventType -eq 'LLM_ATTEMPT_FAILED' }).Count -eq 5) ('LLM_ATTEMPT_FAILED events=' + @(Read-Events -Path $run4.EventPath | Where-Object { $_.eventType -eq 'LLM_ATTEMPT_FAILED' }).Count)
$ev4 = Read-Events -Path $run4.EventPath
Add-Result 'RC-4-exhausted-event' (@($ev4 | Where-Object { $_.eventType -eq 'LLM_RETRY_EXHAUSTED' }).Count -eq 1) ('exhausted events=' + @($ev4 | Where-Object { $_.eventType -eq 'LLM_RETRY_EXHAUSTED' }).Count)

# ------------------------------------------------------------------ RC-7: 2 consecutive same-model failures -> switch to preconfigured backup
$clk = New-Clock
$runDir7 = Join-Path $OutDir 'rig-rc7'
if (Test-Path -LiteralPath $runDir7) { Remove-Item -LiteralPath $runDir7 -Recurse -Force }
New-Item -ItemType Directory -Force -Path $runDir7 | Out-Null
$rawJsonl7 = Join-Path $runDir7 'reviewer.stdout.jsonl'
Set-Content -LiteralPath $rawJsonl7 -Value '{"type":"session","sessionId":"s-rc7"}' -Encoding UTF8
$pol7 = New-R54ReviewerPolicy -MaxRetries 3 -ConsecutiveFailuresToFallback 2 -MaxSwitches 1 `
  -PrimaryProvider 'amazee' -PrimaryModel 'deepseek/deepseek-v4.1-flash:free' `
  -BackupProvider 'tengxun' -BackupModel 'kimi-k3.1-pro' -RetryBackoffMs 1
$run7 = New-R54ReviewerRun -Root $runDir7 -SessionId 's-rc7' -Policy $pol7 -RawJsonlPath $rawJsonl7
$seen7 = New-Object System.Collections.ArrayList
$res7 = Invoke-R54LlmAttempt -Run $run7 -NowUtc $fakeNow -Sleep $noSleep -StepId 'review-rc7' -AttemptScript {
  $null = $seen7.Add($run7.CurrentModel)
  throw [System.Exception]::new('upstream returned 503 service unavailable')
}
$ev7 = Read-Events -Path $run7.EventPath
$sw7 = @($ev7 | Where-Object { $_.eventType -eq 'MODEL_SWITCH' })
Add-Result 'RC-7-switch-happened' ($sw7.Count -eq 1) ('switch events=' + $sw7.Count)
if ($sw7.Count -eq 1) {
  Add-Result 'RC-7-switch-target' ($sw7[0].toProvider -eq 'tengxun' -and $sw7[0].toModel -eq 'kimi-k3.1-pro') ('to=' + $sw7[0].toProvider + '/' + $sw7[0].toModel)
  Add-Result 'RC-7-switch-trigger' ($sw7[0].trigger -eq 'CONSECUTIVE_FAILURES' -and $sw7[0].triggerFailures -eq 2) ('trigger=' + $sw7[0].trigger + ' failures=' + $sw7[0].triggerFailures)
  Add-Result 'RC-7-switch-prerecorded' ($sw7[0].fromProvider -eq 'amazee' -and [bool]$sw7[0].preConfigured) ('from=' + $sw7[0].fromProvider + '/' + $sw7[0].fromModel + ' preConfigured=' + $sw7[0].preConfigured)
}
Add-Result 'RC-7-model-sequence' (($seen7 -join ',') -eq 'deepseek/deepseek-v4.1-flash:free,deepseek/deepseek-v4.1-flash:free,kimi-k3.1-pro') ('models=' + ($seen7 -join ' | '))
Add-Result 'RC-7-bounded-terminal' ($res7.terminal -eq 'FAILED') ('terminal=' + $res7.terminal + ' switchesUsed=' + $res7.switchesUsed)

# ------------------------------------------------------------------ RC-7b: backup fails again -> no further switching, bounded terminal
$clk = New-Clock
$runDir7b = Join-Path $OutDir 'rig-rc7b'
if (Test-Path -LiteralPath $runDir7b) { Remove-Item -LiteralPath $runDir7b -Recurse -Force }
New-Item -ItemType Directory -Force -Path $runDir7b | Out-Null
$rawJsonl7b = Join-Path $runDir7b 'reviewer.stdout.jsonl'
Set-Content -LiteralPath $rawJsonl7b -Value '{"type":"session","sessionId":"s-rc7b"}' -Encoding UTF8
$pol7b = New-R54ReviewerPolicy -MaxRetries 4 -ConsecutiveFailuresToFallback 2 -MaxSwitches 1 `
  -PrimaryProvider 'amazee' -PrimaryModel 'deepseek/deepseek-v4.1-flash:free' `
  -BackupProvider 'tengxun' -BackupModel 'kimi-k3.1-pro' -RetryBackoffMs 1
$run7b = New-R54ReviewerRun -Root $runDir7b -SessionId 's-rc7b' -Policy $pol7b -RawJsonlPath $rawJsonl7b
$res7b = Invoke-R54LlmAttempt -Run $run7b -NowUtc $fakeNow -Sleep $noSleep -StepId 'review-rc7b' -AttemptScript {
  throw [System.Exception]::new('request failed with status 429 rate limit')
}
$ev7b = Read-Events -Path $run7b.EventPath
$sw7b = @($ev7b | Where-Object { $_.eventType -eq 'MODEL_SWITCH' })
Add-Result 'RC-7b-single-switch-only' ($sw7b.Count -eq 1) ('switch events=' + $sw7b.Count + ' (must not exceed MaxSwitches=1)')
Add-Result 'RC-7b-bounded-terminal' ($res7b.terminal -eq 'FAILED') ('terminal=' + $res7b.terminal)
Add-Result 'RC-7b-switches-used' ($res7b.switchesUsed -eq 1) ('switchesUsed=' + $res7b.switchesUsed)
Add-Result 'RC-7b-step-closed' (-not [bool]$res7b.stepOpen) ('stepOpen=' + $res7b.stepOpen)

# ------------------------------------------------------------------ RC-6: findings survive, resume does not redo or overwrite
$clk = New-Clock
$runDir6 = Join-Path $OutDir 'rig-rc6'
if (Test-Path -LiteralPath $runDir6) { Remove-Item -LiteralPath $runDir6 -Recurse -Force }
New-Item -ItemType Directory -Force -Path $runDir6 | Out-Null
$rawJsonl6 = Join-Path $runDir6 'reviewer.stdout.jsonl'
Set-Content -LiteralPath $rawJsonl6 -Value '{"type":"session","sessionId":"s-rc6a"}' -Encoding UTF8
$pol6 = New-R54ReviewerPolicy -PrimaryProvider 'amazee' -PrimaryModel 'deepseek/deepseek-v4.1-flash:free' `
  -BackupProvider 'tengxun' -BackupModel 'kimi-k3.1-pro'
$run6 = New-R54ReviewerRun -Root $runDir6 -SessionId 's-rc6a' -Policy $pol6 -RawJsonlPath $rawJsonl6
$srcFile = Join-Path $runDir6 'input.txt'
Set-Content -LiteralPath $srcFile -Value 'sourceLines=5' -Encoding UTF8
$null = Add-R54Finding -Run $run6 -FindingId 'F-001' -SourcePath $srcFile -FindingStatus 'PASS' -EvidencePointer 'e1' -NowUtc ([datetime]'2026-12-06T00:01:00Z')
$null = Add-R54Finding -Run $run6 -FindingId 'F-002' -SourcePath $srcFile -FindingStatus 'FAIL' -EvidencePointer 'e2' -NowUtc ([datetime]'2026-12-06T00:02:00Z')
$null = Save-R54Checkpoint -Run $run6 -NowUtc ([datetime]'2026-12-06T00:02:30Z') -LastCompletedFindingId 'F-002' -CompletedFindingIds @('F-001','F-002')
$rawBytesBefore = (Get-Item -LiteralPath $rawJsonl6).Length
$findingsBefore = (Get-Content -LiteralPath $run6.FindingsPath).Count
$cpBefore = Get-Content -LiteralPath $run6.CheckpointPath -Raw

$resumed = Resume-R54Reviewer -Root $runDir6 -SessionId 's-rc6b' -Policy $pol6 -NowUtc ([datetime]'2026-12-06T00:03:00Z')
Add-Result 'RC-6-resumed' ([bool]$resumed.resumed) ('resumed=' + $resumed.resumed)
Add-Result 'RC-6-existing-count' ($resumed.existingCount -eq 2) ('existing=' + $resumed.existingCount)
Add-Result 'RC-6-resume-point' ($resumed.resumePoint -eq 'F-002') ('resumePoint=' + $resumed.resumePoint)
$ev6 = Read-Events -Path $run6.EventPath
$rs6 = @($ev6 | Where-Object { $_.eventType -eq 'RESUME_STARTED' })
Add-Result 'RC-6-resume-started-event' ($rs6.Count -eq 1) ('RESUME_STARTED events=' + $rs6.Count)
if ($rs6.Count -eq 1) {
  Add-Result 'RC-6-resume-event-fields' ($rs6[0].existingFindingCount -eq 2 -and $rs6[0].resumePoint -eq 'F-002') ('count=' + $rs6[0].existingFindingCount + ' point=' + $rs6[0].resumePoint)
}
# replay the same findingId: must be skipped, never overwritten
$dup = Add-R54Finding -Run $resumed.run -FindingId 'F-001' -SourcePath $srcFile -FindingStatus 'FAIL' -EvidencePointer 'tampered' -NowUtc ([datetime]'2026-12-06T00:04:00Z')
$findingsAfter = (Get-Content -LiteralPath $run6.FindingsPath).Count
$f1 = (Get-Content -LiteralPath $run6.FindingsPath) | Where-Object { $_ -like '*F-001*' } | Select-Object -First 1
Add-Result 'RC-6-dedup-skip' ((-not [bool]$dup.written) -and $dup.reason -eq 'duplicate') ('written=' + $dup.written + ' reason=' + $dup.reason)
Add-Result 'RC-6-no-overwrite' ($findingsAfter -eq $findingsBefore -and $f1 -like '*PASS*') ('lines ' + $findingsBefore + '->' + $findingsAfter + ' F-001 still PASS=' + ($f1 -like '*PASS*'))
Add-Result 'RC-6-raw-jsonl-retained' ((Get-Item -LiteralPath $rawJsonl6).Length -eq $rawBytesBefore) ('bytes ' + $rawBytesBefore + '->' + (Get-Item -LiteralPath $rawJsonl6).Length)
Add-Result 'RC-6-checkpoint-kept' ((Get-Content -LiteralPath $run6.CheckpointPath -Raw) -eq $cpBefore) 'checkpoint unchanged by duplicate replay'

# ------------------------------------------------------------------ checkpoint atomic write
$clk = New-Clock
$runDirC = Join-Path $OutDir 'rig-checkpoint'
if (Test-Path -LiteralPath $runDirC) { Remove-Item -LiteralPath $runDirC -Recurse -Force }
New-Item -ItemType Directory -Force -Path $runDirC | Out-Null
$rawJsonlC = Join-Path $runDirC 'reviewer.stdout.jsonl'
Set-Content -LiteralPath $rawJsonlC -Value '{"type":"session"}' -Encoding UTF8
$polC = New-R54ReviewerPolicy -PrimaryProvider 'amazee' -PrimaryModel 'm1' -BackupProvider 'tengxun' -BackupModel 'm2'
$runC = New-R54ReviewerRun -Root $runDirC -SessionId 's-cp' -Policy $polC -RawJsonlPath $rawJsonlC
$null = Save-R54Checkpoint -Run $runC -NowUtc ([datetime]'2026-12-06T00:10:00Z') -LastCompletedFindingId 'F-001' -CompletedFindingIds @('F-001')
$null = Save-R54Checkpoint -Run $runC -NowUtc ([datetime]'2026-12-06T00:11:00Z') -LastCompletedFindingId 'F-002' -CompletedFindingIds @('F-001','F-002')
# 基准必须取「最后一次成功写入」的字节，才能证明失败写入没有破坏有效版本。
$cpGood = Get-Content -LiteralPath $runC.CheckpointPath -Raw
$tmpLeft = @(Get-ChildItem -LiteralPath $runDirC -Filter '*.tmp-*' -ErrorAction SilentlyContinue)
Add-Result 'CHECKPOINT-no-temp-left' ($tmpLeft.Count -eq 0) ('leftover tmp files=' + $tmpLeft.Count)
$cpNow = Get-Content -LiteralPath $runC.CheckpointPath -Raw | ConvertFrom-Json
Add-Result 'CHECKPOINT-valid-json' ($cpNow.lastCompletedFindingId -eq 'F-002') ('lastCompleted=' + $cpNow.lastCompletedFindingId)

# a failing write must not destroy the previous valid checkpoint
$runCBad = $runC | Select-Object *
$runCBad.CheckpointPath = (Join-Path $runC.CheckpointPath 'nested\checkpoint.json')
$writeFailed = $false
try { $null = Save-R54Checkpoint -Run $runCBad -NowUtc ([datetime]'2026-12-06T00:12:00Z') -LastCompletedFindingId 'F-999' } catch { $writeFailed = $true }
$cpAfterFail = Get-Content -LiteralPath $runC.CheckpointPath -Raw
Add-Result 'CHECKPOINT-failed-write-detected' $writeFailed 'write into a file-as-directory must fail'
Add-Result 'CHECKPOINT-previous-intact' ($cpAfterFail -eq $cpGood) 'previous checkpoint byte-identical after failed write'
Add-Result 'CHECKPOINT-no-partial-file' (-not (Test-Path -LiteralPath $runCBad.CheckpointPath)) 'no partial target created'

# ------------------------------------------------------------------ RC-5: process death is recorded
$clk = New-Clock
$runDir5 = Join-Path $OutDir 'rig-rc5'
if (Test-Path -LiteralPath $runDir5) { Remove-Item -LiteralPath $runDir5 -Recurse -Force }
New-Item -ItemType Directory -Force -Path $runDir5 | Out-Null
$rawJsonl5 = Join-Path $runDir5 'reviewer.stdout.jsonl'
Set-Content -LiteralPath $rawJsonl5 -Value '{"type":"session","sessionId":"s-rc5"}' -Encoding UTF8
$pol5 = New-R54ReviewerPolicy -PrimaryProvider 'amazee' -PrimaryModel 'm1' -BackupProvider 'tengxun' -BackupModel 'm2' -HeartbeatFreezeSeconds 300
$run5 = New-R54ReviewerRun -Root $runDir5 -SessionId 's-rc5' -Policy $pol5 -RawJsonlPath $rawJsonl5
$child = Start-Process -FilePath 'ping' -ArgumentList '-n','30','127.0.0.1' -WindowStyle Hidden -PassThru
$childStart = $child.StartTime.ToUniversalTime()
Start-Sleep -Milliseconds 300
$null = $child.Kill()
$child.WaitForExit()
$watch5 = Watch-R54ReviewerProcess -Run $run5 -TargetPid $child.Id -TargetStartUtc $childStart `
  -PollMilliseconds 100 -MaxSeconds 20 -NowUtc { [datetime]::UtcNow } -Sleep { param($ms) Start-Sleep -Milliseconds $ms }
$exit5 = Get-Content -LiteralPath $run5.ExitPath -Raw | ConvertFrom-Json
Add-Result 'RC-5-process-lost' ($watch5.outcome -eq 'PROCESS_LOST') ('outcome=' + $watch5.outcome + ' reason=' + $watch5.reason)
Add-Result 'RC-5-exit-record' ($exit5.finalStatus -eq 'FAILED') ('exit.finalStatus=' + $exit5.finalStatus + ' processExitRecorded=' + $exit5.processExitRecorded)
Add-Result 'RC-5-llm-cause-not-guessed' (-not [bool]$watch5.llmCauseKnown) ('llmCauseKnown=' + $watch5.llmCauseKnown)
Add-Result 'RC-5-evidence-insufficient' ($watch5.evidenceStatus -eq 'INSUFFICIENT_EVIDENCE') ('evidenceStatus=' + $watch5.evidenceStatus)

# ------------------------------------------------------------------ output frozen while process alive
$clk = New-Clock
$runDirF = Join-Path $OutDir 'rig-frozen'
if (Test-Path -LiteralPath $runDirF) { Remove-Item -LiteralPath $runDirF -Recurse -Force }
New-Item -ItemType Directory -Force -Path $runDirF | Out-Null
$rawJsonlF = Join-Path $runDirF 'reviewer.stdout.jsonl'
Set-Content -LiteralPath $rawJsonlF -Value '{"type":"session"}' -Encoding UTF8
$polF = New-R54ReviewerPolicy -PrimaryProvider 'amazee' -PrimaryModel 'm1' -BackupProvider 'tengxun' -BackupModel 'm2' -HeartbeatFreezeSeconds 1
$runF = New-R54ReviewerRun -Root $runDirF -SessionId 's-fz' -Policy $polF -RawJsonlPath $rawJsonlF
$watchF = Watch-R54ReviewerProcess -Run $runF -TargetPid $PID -PollMilliseconds 100 -MaxSeconds 20 `
  -NowUtc { [datetime]::UtcNow } -Sleep { param($ms) Start-Sleep -Milliseconds $ms }
Add-Result 'FROZEN-detected' ($watchF.outcome -eq 'OUTPUT_FROZEN') ('outcome=' + $watchF.outcome + ' reason=' + $watchF.reason)
$evF = Read-Events -Path $runF.EventPath
Add-Result 'FROZEN-event' (@($evF | Where-Object { $_.eventType -eq 'OUTPUT_FROZEN' }).Count -eq 1) ('OUTPUT_FROZEN events=' + @($evF | Where-Object { $_.eventType -eq 'OUTPUT_FROZEN' }).Count)

Write-Summary
Write-Output ('R54-REVIEWER-SUMMARY failures=' + $script:failures + ' total=' + $results.Count)
if ($script:failures -gt 0) { exit 1 }
exit 0