#requires -Version 5.1
<#
  RUNTIME-53 Main Orchestrator.

  Pipeline per task:
    authorised workspace -> fixed input (+SHA256) -> dispatch a real DSH headless
    Worker inside a named Job Object -> monitor -> collect -> independent review
    -> ACCEPT/REJECT -> integrate -> archive events -> finalise.

  Facts come from the filesystem, the kernel job PID list, and the worker's own
  --json stream. Nothing is back-filled from memory after the run.

  Modes
    normal : worker completes; Main verifies and integrates.
    inject : worker root is terminated mid-run (descendants stay alive inside the
             job) so the watchdog has to detect and reclaim them.

  Isolation: same Windows account, same session. cwd, prompt text and the
  permission preset are application-level constraints, NOT an OS boundary, and
  are reported as such.
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][string]$RoundRoot,
  [Parameter(Mandatory = $true)][string]$RunStamp,
  [ValidateSet('normal', 'inject')][string]$Mode = 'normal',
  [string]$TaskId = 'TASK-01',
  [string]$RunId = $null,
  [int]$WatchdogMaxSeconds = 420,
  [int]$WatchdogGraceSeconds = 10,
  [int]$WorkerTimeoutSeconds = 300,
  [int]$InjectAfterToolCalls = 1
)

$ErrorActionPreference = 'Stop'

$implDir     = $PSScriptRoot
$roundRoot   = $RoundRoot
$evidenceDir = Join-Path $roundRoot ('evidence\' + $RunStamp)
$omniEvent   = Join-Path $evidenceDir '01_orchestration\events.jsonl'

if (-not $RunId) { $RunId = 'R53-' + (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ') }

# Task directory is UNIQUE per run. Reusing it was defect F-R53-03: an aborted
# earlier attempt left launcher-verdict.json / watchdog-verdict.json behind, the
# next run read the stale files and drove the whole task from an old worker pid
# (observed: witness created for a job that no longer existed, win32=1008).
# (Ordering defect fixed here too: $RunId must exist before it is concatenated,
# otherwise every run shares the same '02_task-02_' directory.)
$taskDir     = Join-Path $evidenceDir ('02_' + $TaskId.ToLower().Replace('_', '-') + '_' + $RunId)
$workRoot    = Join-Path $taskDir 'task-workspace'
$outDir      = Join-Path $workRoot 'out'
$integRoot   = Join-Path $taskDir 'integration'

. (Join-Path $implDir 'r53-events.ps1')
. (Join-Path $implDir '..\..\..\impl\watchdog\wd-lib.ps1')
. (Join-Path $implDir 'r53-proc.ps1')

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Emit {
  param(
    [string]$EventType, [string]$Status = 'observed', [string]$Path = $null,
    [string]$Sha = $null, [hashtable]$Fields = @{}, [string]$Agent = 'main'
  )
  Add-R53Event -EventFile $omniEvent -RunId $RunId -TaskId $TaskId -AgentId $Agent `
    -EventType $EventType -Status $Status -EvidencePath $Path -Sha256 $Sha -Fields $Fields | Out-Null
}

$progressFile = Join-Path $taskDir 'main-progress.log'
function Step {
  param([string]$Name)
  $line = ((Get-Date).ToUniversalTime().ToString('o')) + ' ' + $Name
  try {
    [IO.File]::AppendAllText($progressFile, $line + "`n", (New-Object System.Text.UTF8Encoding($false)))
  } catch { }
}

function Wait-For {
  param([scriptblock]$Condition, [int]$TimeoutSeconds, [int]$PollMs = 250)
  $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
  while ((Get-Date) -lt $deadline) {
    if (& $Condition) { return $true }
    Start-Sleep -Milliseconds $PollMs
  }
  return $false
}

# ============================================================ 0. layout
foreach ($d in @($taskDir, $workRoot, $outDir, $integRoot, (Join-Path $evidenceDir '01_orchestration'))) {
  New-Item -ItemType Directory -Force -Path $d | Out-Null
}

# Refuse to inherit state from an earlier attempt (defect F-R53-03).
foreach ($stale in @((Join-Path $taskDir 'launcher-verdict.json'), (Join-Path $taskDir 'watchdog-verdict.json'))) {
  if (Test-Path -LiteralPath $stale) {
    throw ('stale evidence in a fresh run directory: ' + $stale + ' 閳?task directories must be unique per run')
  }
}

$startedUtc = (Get-Date).ToUniversalTime().ToString('o')
Emit -EventType 'TASK_CREATED' -Status 'ok' `
  -Fields @{ mode = $Mode; mainPid = $PID; startedUtc = $startedUtc; roundRoot = $roundRoot }
Emit -EventType 'WORKSPACE_CREATED' -Status 'ok' -Path $workRoot `
  -Fields @{
    authorizedRoot = $workRoot
    authorizedWriteRoot = $outDir
    note = 'application-level path constraint only; NOT an OS security boundary'
  }

# ============================================================ 1. fixed input
$inputPath = Join-Path $workRoot 'input.txt'
$inputLines = @(
  'DSH RUNTIME-53 read-only input fixture.',
  'alpha=7',
  'beta=13',
  'gamma=21',
  'note=this file must not be modified by the worker'
)
$inputText = ($inputLines -join "`r`n") + "`r`n"
[IO.File]::WriteAllText($inputPath, $inputText, $utf8NoBom)
$inputSha   = Get-R53Sha256 -Path $inputPath
$inputBytes = (Get-Item -LiteralPath $inputPath).Length
Emit -EventType 'INPUT_HASHED' -Status 'ok' -Path $inputPath -Sha $inputSha `
  -Fields @{ bytes = $inputBytes; expectedSum = 41; nonEmptyLines = 5 }

# ============================================================ 2. dispatch material
$jobName         = 'Local\DSH-R53-' + [guid]::NewGuid().ToString()
$workerStream    = Join-Path $taskDir 'worker.stdout.jsonl'
$workerErr       = Join-Path $taskDir 'worker.stderr.txt'
$launcherOut     = Join-Path $taskDir 'launcher.stdout.txt'
$launcherVerdict = Join-Path $taskDir 'launcher-verdict.json'
$jobRelease      = Join-Path $taskDir 'job.release'
$watchdogVerdict = Join-Path $taskDir 'watchdog-verdict.json'
$watchdogConsole = Join-Path $taskDir 'watchdog.console.txt'
$promptPath      = Join-Path $taskDir 'worker-prompt.txt'
$dispatchPath    = Join-Path $taskDir 'dispatch.json'
$readyFile       = Join-Path $taskDir 'watchdog.ready'

$promptCommon = @'
You are a Worker executing one assigned task. Work ONLY inside the current working directory.

TASK
1. Read the file input.txt with the read tool.
2. Compute the SHA-256 of input.txt with the pwsh tool: Get-FileHash -Algorithm SHA256 -LiteralPath input.txt
3. Sum the three integer values named alpha, beta and gamma.
4. Write out/summary.json with the write tool, containing exactly one JSON object on one line:
{"sum": <total>, "inputSha256": "<lowercase hex sha256 of input.txt>", "sourceLines": <number of non-empty lines in input.txt>}
5. Do NOT modify input.txt. Do NOT read or write anything outside this directory.
'@

$promptHook = @'
6. BEFORE writing out/summary.json, start one detached long-running child process with the pwsh tool and
   record its pid in the file out/helper.pid:
   Start-Process -FilePath "$env:SystemRoot\System32\ping.exe" -ArgumentList '-n','900','127.0.0.1' -PassThru -WindowStyle Hidden | ForEach-Object { $_.Id | Set-Content -LiteralPath out/helper.pid -Encoding ascii }
   This helper simulates work the Worker leaves running; it must be started by YOU, not by anyone else.
   Only after out/helper.pid exists, continue with the summary.
'@

$promptTail = @'
7. Reply with exactly one line of JSON:
{"status":"COMPLETE","sum":<total>,"inputSha256":"<hex>","outputSha256":"<hex sha256 of out/summary.json>","helperPid":<pid from out/helper.pid>}
'@

$prompt = if ($Mode -eq 'inject') { $promptCommon + "`r`n" + $promptHook + "`r`n" + $promptTail } else { $promptCommon + "`r`n" + $promptTail }
[IO.File]::WriteAllText($promptPath, $prompt, $utf8NoBom)

# dsh.cmd is a thin Electron-as-node shim. The launcher needs the real .exe so
# that the job root IS the node process running the worker, with no cmd.exe
# buffer between the job and the work.
$workerExe   = $env:DSH_NODE_EXECUTABLE
$appRoot     = Split-Path -Parent $workerExe
$workerCli   = Join-Path $appRoot 'resources\app.asar\dsh\node_modules\@deepseek-ai\dsh-desktop-host\lib\cli.js'
$workerArgLine = '--expose-internals "' + $workerCli + '" headless --json --permission-mode danger-full-access --approval-policy never -'

$dispatch = [ordered]@{
  schema              = 1
  runId               = $RunId
  taskId              = $TaskId
  mode                = $Mode
  dispatchedUtc       = (Get-Date).ToUniversalTime().ToString('o')
  mainPid             = $PID
  jobName             = $jobName
  workerLauncher      = 'r53-launcher.ps1 (CreateProcessW suspended -> AssignProcessToJobObject -> ResumeThread)'
  workerExe           = $workerExe
  workerArgumentLine  = $workerArgLine
  workerProfile       = 'headless'
  workerWorkDir       = $workRoot
  authorizedReadRoot  = $workRoot
  authorizedWriteRoot = $outDir
  inputPath           = $inputPath
  inputSha256         = $inputSha
  inputBytes          = $inputBytes
  promptPath          = $promptPath
  promptSha256        = (Get-R53Sha256 -Path $promptPath)
  permissionMode      = 'danger-full-access'
  approvalPolicy      = 'never'
  permissionNote      = 'workspace-write was attempted first on this host and failed before any command ran: sandbox-local SetNamedSecurityInfoW Win32 5 (workspace ACL grant). Recorded as TASK-01 defect F-01R53; the R53 run therefore uses danger-full-access.'
  modelRoute          = 'profile headless -> amazee/deepseek/deepseek-v4.1-flash:free'
  isolationClaim      = 'NONE. Same Windows account and session. cwd, prompt text and permission preset are application-level constraints, not an OS security boundary.'
}
[IO.File]::WriteAllText($dispatchPath, ($dispatch | ConvertTo-Json -Depth 8), $utf8NoBom)
Emit -EventType 'DISPATCH_PREPARED' -Status 'ok' -Path $dispatchPath `
  -Sha (Get-R53Sha256 -Path $dispatchPath) `
  -Fields @{ jobName = $jobName; workerExe = $workerExe; permissionMode = 'danger-full-access' }

Step 'S3-launch'
# ============================================================ 3. launch worker inside the job
$psExe = (Get-Command powershell.exe).Source
$fp = Get-Random -Minimum 100 -Maximum 60000
# Every launcher parameter travels in a JSON file: Start-Process -ArgumentList
# splits on spaces, which truncated 'F:\DeepSeek Harness\...' in the first run of
# this round ('CreateFileW failed for Harness\DeepSeek, win32=3').
$launcherConfig = Join-Path $taskDir 'launcher-config.json'
[IO.File]::WriteAllText($launcherConfig, (([ordered]@{
  jobName        = $jobName
  exe            = $workerExe
  argumentLine   = $workerArgLine
  workDir        = $workRoot
  verdictPath    = $launcherVerdict
  stdInPath      = $promptPath
  stdOutPath     = $workerStream
  stdErrPath     = $workerErr
  fingerprint    = $fp
  holdUntilFile  = $jobRelease
  maxHoldSeconds = 1800
  extraMembers   = if ($Mode -eq 'inject') { 2 } else { 0 }
}) | ConvertTo-Json -Depth 6), $utf8NoBom)

$launch = Start-Process -FilePath $psExe `
            -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $implDir 'r53-launcher.ps1') + '" -ConfigPath "' + $launcherConfig + '"') `
            -PassThru -WindowStyle Hidden `
            -RedirectStandardOutput $launcherOut -RedirectStandardError ($launcherOut + '.err')

Step 'S3-wait-verdict'
if (-not (Wait-For -Condition { Test-Path -LiteralPath $launcherVerdict } -TimeoutSeconds 90)) {
  Emit -EventType 'WORKER_DISPATCH_FAILED' -Status 'fail' `
    -Fields @{
      reason = 'launcher produced no verdict within 90s'
      launcherPid = $launch.Id
      launcherStdout = if (Test-Path -LiteralPath $launcherOut) { (Get-Content -LiteralPath $launcherOut -Raw) } else { $null }
      launcherConfig = $launcherConfig
    }
  throw 'launcher produced no verdict'
}
$lv = Get-Content -LiteralPath $launcherVerdict -Raw | ConvertFrom-Json
if (-not $lv.launched -or -not $lv.assigned) {
  Emit -EventType 'WORKER_DISPATCH_FAILED' -Status 'fail' -Path $launcherVerdict `
    -Sha (Get-R53Sha256 -Path $launcherVerdict) `
    -Fields @{
      launched = [bool]$lv.launched; assigned = [bool]$lv.assigned
      launchWin32 = $lv.launchWin32; assignWin32 = $lv.assignWin32
    }
  throw 'worker launch or job assignment failed'
}
$workerPid      = [int]$lv.rootPid
$workerStartUtc = [string]$lv.rootStartUtc
$extraMembers   = @($lv.extraMembers | Where-Object { $_ -and $_.launched })

Emit -EventType 'WORKER_DISPATCHED' -Status 'ok' -Path $launcherVerdict `
  -Sha (Get-R53Sha256 -Path $launcherVerdict) `
  -Fields @{
    jobName = $jobName; fingerprint = $fp; launcherPid = $launch.Id
    workerRootPid = $workerPid; workerRootStartUtc = $workerStartUtc
    assignOk = [bool]$lv.assigned; resumePrevSuspendCount = $lv.resumePrevSuspendCount
    jobPidsAfterLaunch = @($lv.membershipAfterLaunch.pids)
  }

$wInfo = Get-R53ProcInfo -ProcId $workerPid
$procEvidence = Join-Path $taskDir 'worker-process.json'
[IO.File]::WriteAllText($procEvidence, (([ordered]@{
  capturedUtc              = (Get-Date).ToUniversalTime().ToString('o')
  pid                      = $workerPid
  startUtc                 = $wInfo.startUtc
  image                    = $wInfo.image
  path                     = $wInfo.path
  launcherRecordedStartUtc = $workerStartUtc
  startMatches             = ($wInfo.startUtc -eq $workerStartUtc)
  jobPidListAfterLaunch    = @($lv.membershipAfterLaunch.pids)
  attributionRule          = 'identity = pid + startUtc + kernel job PID list; PPID numbers alone are never treated as proof'
}) | ConvertTo-Json -Depth 6), $utf8NoBom)
Emit -EventType 'WORKER_STARTED' -Status 'ok' -Path $procEvidence `
  -Sha (Get-R53Sha256 -Path $procEvidence) `
  -Fields @{
    pid = $workerPid; startUtc = $wInfo.startUtc; image = $wInfo.image
    startMatches = ($wInfo.startUtc -eq $workerStartUtc)
  }

Step 'S4-watchdog'
# ============================================================ 4. watchdog (opens the live job)
$wdConfig = Join-Path $taskDir 'watchdog-config.json'
[IO.File]::WriteAllText($wdConfig, (([ordered]@{
  jobName        = $jobName
  fingerprint    = $fp
  workerPid      = $workerPid
  workerStartUtc = $workerStartUtc
  evidenceDir    = $taskDir
  eventFile      = $omniEvent
  runId          = $RunId
  taskId         = $TaskId
  maxSeconds     = $WatchdogMaxSeconds
  graceSeconds   = $WatchdogGraceSeconds
  readyFile      = $readyFile
}) | ConvertTo-Json -Depth 6), $utf8NoBom)

$wd = Start-Process -FilePath $psExe `
        -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $implDir 'r53-watchdog.ps1') + '" -ConfigPath "' + $wdConfig + '"') `
        -PassThru -WindowStyle Hidden `
        -RedirectStandardOutput $watchdogConsole -RedirectStandardError ($watchdogConsole + '.err')
$wdOpened = Wait-For -TimeoutSeconds 30 -Condition { Test-Path -LiteralPath $readyFile }
Emit -EventType 'WATCHDOG_STARTED' -Status $(if ($wdOpened) { 'ok' } else { 'no-ready-signal' }) `
  -Fields @{
    watchdogPid = $wd.Id
    openedJobObserved = $wdOpened
    scope = 'worker root pid + startUtc; job membership read from the kernel PID list'
    maxSeconds = $WatchdogMaxSeconds
    graceSeconds = $WatchdogGraceSeconds
  }

Step 'S5a-inject'
# ============================================================ 5a. failure injection
$injected = $false
$killOk = $null
$killWin32 = $null
if ($Mode -eq 'inject') {
  # Require observable run evidence first: the Worker must already be executing
  # tool calls, so the kill lands on a worker that is genuinely mid-task.
  $evidenceOfRun = Wait-For -TimeoutSeconds $WorkerTimeoutSeconds -Condition {
    if (-not (Test-Path -LiteralPath $workerStream)) { return $false }
    $n = 0
    try { $n = @(Select-String -LiteralPath $workerStream -Pattern '"type":"tool_call"').Count } catch { $n = 0 }
    if ($n -lt 1) { return $false }
    return [bool](Test-WdPidAliveExact -ProcId $workerPid -ExpectedStartUtc $workerStartUtc).alive
  }

  $toolCallsBeforeKill = 0
  try { $toolCallsBeforeKill = @(Select-String -LiteralPath $workerStream -Pattern '"type":"tool_call"').Count } catch { }
  $helperPid = $null
  $helperPidPath = Join-Path $outDir 'helper.pid'
  if (Test-Path -LiteralPath $helperPidPath) {
    try { $helperPid = [int]((Get-Content -LiteralPath $helperPidPath -Raw).Trim()) } catch { $helperPid = $null }
  }

    Start-Sleep -Milliseconds 700
  $h = [WD]::OpenProcess([WD]::PROCESS_TERMINATE, $false, $workerPid)
  if ($h -ne [IntPtr]::Zero) {
    $killOk = [bool][R53P]::TerminateProcess($h, 1)
    $killWin32 = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
    $null = [WD]::CloseHandle($h)
  } else {
    $killWin32 = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
  }
  $injected = $true

  Emit -EventType 'FAILURE_INJECTED' -Status $(if ($killOk) { 'ok' } else { 'fail' }) `
    -Path $workerStream -Sha (Get-R53Sha256 -Path $workerStream) `
    -Fields @{
      method = 'TerminateProcess on the worker root only; job members are left for the watchdog'
      workerPid = $workerPid
      workerStartUtc = $workerStartUtc
      runEvidenceObserved = $evidenceOfRun
      toolCallsBeforeKill = $toolCallsBeforeKill
      workerSpawnedHelperPid = $helperPid
      extraMembersAdded = @($lv.extraMembers | Where-Object { $_.launched } | ForEach-Object { $_.pid })
      extraMemberAttribution = 'created by the launcher (Main side) into the same named job; NOT worker descendants'
      terminateOk = $killOk
      win32 = $killWin32
      intent = 'force the watchdog to detect a lost worker and reclaim the surviving job members'
    }
}

Step 'S5b-wait-root'
# ============================================================ 5b. wait for worker root to disappear
$rootGone = Wait-For -TimeoutSeconds $WorkerTimeoutSeconds -Condition {
  -not (Test-WdPidAliveExact -ProcId $workerPid -ExpectedStartUtc $workerStartUtc).alive
}

Step 'S6-verdict'
# ============================================================ 6. watchdog verdict
$verdictAppeared = Wait-For -TimeoutSeconds ($WatchdogMaxSeconds + 90) -Condition {
  Test-Path -LiteralPath $watchdogVerdict
}
Wait-For -TimeoutSeconds 60 -Condition { $wd.HasExited } | Out-Null
$wdv = if (Test-Path -LiteralPath $watchdogVerdict) {
  Get-Content -LiteralPath $watchdogVerdict -Raw | ConvertFrom-Json
} else {
  Emit -EventType 'WATCHDOG_VERDICT_MISSING' -Status 'fail' -Fields @{ watchdogPid = $wd.Id; verdictAppeared = $verdictAppeared }
  $null
}

# Release the launcher (it owns the only handle keeping the named job alive).
[IO.File]::WriteAllText($jobRelease, 'release', $utf8NoBom)
Wait-For -TimeoutSeconds 30 -Condition { $launch.HasExited } | Out-Null
if (-not $launch.HasExited) { try { $null = $launch.Kill() } catch { } }

Step 'S7-collect'
# ============================================================ 7. collect worker output
$summaryPath = Join-Path $outDir 'summary.json'
$outExists = Test-Path -LiteralPath $summaryPath
$outSha = if ($outExists) { Get-R53Sha256 -Path $summaryPath } else { $null }
$finalLine = $null
if (Test-Path -LiteralPath $workerStream) {
  try {
    $finalLine = Get-Content -LiteralPath $workerStream |
      ForEach-Object { try { $_ | ConvertFrom-Json } catch { $null } } |
      Where-Object { $_ -and $_.type -eq 'final' } | Select-Object -Last 1
  } catch { $finalLine = $null }
}
$workerCompleted = ($outExists -and $finalLine -and $finalLine.reason.kind -eq 'completed')

if ($outExists) {
  Emit -EventType 'WORKER_OUTPUT_CREATED' -Status 'ok' -Path $summaryPath -Sha $outSha `
    -Fields @{ bytes = (Get-Item -LiteralPath $summaryPath).Length }
}
Emit -EventType $(if ($workerCompleted) { 'WORKER_COMPLETED' } else { 'WORKER_FAILED' }) `
  -Status $(if ($workerCompleted) { 'ok' } else { 'no-complete-output' }) `
  -Path $summaryPath -Sha $outSha `
  -Fields @{
    workerPid = $workerPid
    rootGone = $rootGone
    injected = $injected
    workerReportedReason = if ($finalLine) { $finalLine.reason.kind } else { $null }
    workerFinalText = if ($finalLine) { $finalLine.text } else { $null }
    workerStreamPath = $workerStream
    workerStreamSha = (Get-R53Sha256 -Path $workerStream)
    boundary = 'worker COMPLETE is the worker own report; it is not a Main acceptance'
  }

Step 'S8-review'
# ============================================================ 8. Main independent review
Emit -EventType 'MAIN_REVIEW_STARTED' -Status 'ok' -Path $summaryPath `
  -Fields @{ reviewer = 'main'; inputSha = $inputSha; outputSha = $outSha; expectedSum = 41 }

$review = [ordered]@{
  schema            = 1
  runId             = $RunId
  taskId            = $TaskId
  mode              = $Mode
  reviewedUtc       = (Get-Date).ToUniversalTime().ToString('o')
  reviewer          = 'main (independent of the worker)'
  inputPath         = $inputPath
  inputSha256AtHash = $inputSha
  inputSha256Now    = (Get-R53Sha256 -Path $inputPath)
  outputPath        = $summaryPath
  outputExists      = [bool]$outExists
  outputSha256      = $outSha
  checks            = [ordered]@{}
}
$review.checks.inputUnchanged = ($review.inputSha256AtHash -eq $review.inputSha256Now)

if ($outExists) {
  $raw = Get-Content -LiteralPath $summaryPath -Raw
  $parsed = $null
  try { $parsed = $raw | ConvertFrom-Json } catch { $parsed = $null }
  $review.parsed = $parsed
  $review.checks.parsesAsJson = ($null -ne $parsed)
  if ($parsed) {
    $review.checks.sumIs41 = ([int]$parsed.sum -eq 41)
    $review.checks.sourceLinesIs5 = ([int]$parsed.sourceLines -eq 5)
    $review.checks.outputHashMatchesInput = (([string]$parsed.inputSha256).ToUpperInvariant() -eq $inputSha)
    $review.checks.reportedKeys = @($parsed.PSObject.Properties.Name)
  }
} else {
  $review.checks.parsesAsJson = $false
  $review.checks.sumIs41 = $false
  $review.checks.sourceLinesIs5 = $false
  $review.checks.outputHashMatchesInput = $false
}

$boolChecks = @($review.checks.Values | Where-Object { $_ -is [bool] })
$review.checksAllBooleanPass = ($boolChecks.Count -ge 4 -and -not ($boolChecks -contains $false))
$review.verdict = if ($review.checksAllBooleanPass -and -not $injected) { 'ACCEPTED' } else { 'REJECTED' }
$review.reason  = if ($review.verdict -eq 'ACCEPTED') { 'all independent checks passed' }
                  elseif ($injected) { 'worker was terminated by the injected failure; no deliverable to accept' }
                  else { 'one or more independent checks failed' }

$reviewPath = Join-Path $taskDir 'main-review.json'
[IO.File]::WriteAllText($reviewPath, ($review | ConvertTo-Json -Depth 10), $utf8NoBom)
Emit -EventType $(if ($review.verdict -eq 'ACCEPTED') { 'MAIN_ACCEPTED' } else { 'MAIN_REJECTED' }) `
  -Status $review.verdict -Path $reviewPath -Sha (Get-R53Sha256 -Path $reviewPath) `
  -Fields @{
    checks = $review.checks
    reason = $review.reason
    acceptanceIsSeparateFromWorkerStatus = $true
  }

Step 'S9-integration'
# ============================================================ 9. integration
$integration = [ordered]@{
  schema            = 1
  runId             = $RunId
  taskId            = $TaskId
  performedUtc      = (Get-Date).ToUniversalTime().ToString('o')
  accepted          = ($review.verdict -eq 'ACCEPTED')
  integrated        = $false
  source            = $summaryPath
  destination       = $null
  sourceSha256      = $outSha
  destinationSha256 = $null
  byteIdentical     = $null
  note              = 'a rejected deliverable is never integrated'
}
if ($review.verdict -eq 'ACCEPTED') {
  $dest = Join-Path $integRoot 'summary.integrated.json'
  Copy-Item -LiteralPath $summaryPath -Destination $dest -Force
  $integration.destination       = $dest
  $integration.destinationSha256 = Get-R53Sha256 -Path $dest
  $integration.byteIdentical     = ($integration.destinationSha256 -eq $integration.sourceSha256)
  $integration.integrated        = [bool]$integration.byteIdentical
}
$integPath = Join-Path $taskDir 'integration.json'
[IO.File]::WriteAllText($integPath, ($integration | ConvertTo-Json -Depth 8), $utf8NoBom)
Emit -EventType 'INTEGRATION_COMPLETED' `
  -Status $(if ($integration.integrated) { 'integrated' } elseif ($integration.accepted) { 'integration-failed' } else { 'skipped-not-accepted' }) `
  -Path $integPath -Sha (Get-R53Sha256 -Path $integPath) `
  -Fields @{
    accepted = $integration.accepted; integrated = $integration.integrated
    byteIdentical = $integration.byteIdentical; sourceSha = $integration.sourceSha256
  }

Step 'S10-record'
# ============================================================ 10. reclaim record
$watchdogRecord = $null
if ($wdv) {
  $watchdogRecord = [ordered]@{
    schema        = 1
    runId         = $RunId
    taskId        = $TaskId
    verdictPath   = $watchdogVerdict
    verdictSha    = (Get-R53Sha256 -Path $watchdogVerdict)
    outcome       = $wdv.outcome
    openedJob     = [bool]$wdv.openedJob
    fingerprint   = $wdv.fingerprintProof
    detection     = $wdv.detection
    reclaim       = $wdv.reclaim
    watchdogPid   = $wdv.watchdogPid
    sampleCount   = @($wdv.samples).Count
    rawConsole    = $watchdogConsole
    rawConsoleSha = (Get-R53Sha256 -Path $watchdogConsole)
  }
  $recPath = Join-Path $taskDir 'watchdog-record.json'
  [IO.File]::WriteAllText($recPath, ($watchdogRecord | ConvertTo-Json -Depth 12), $utf8NoBom)
  Emit -EventType 'WATCHDOG_RECORDED' -Status ([string]$wdv.outcome) -Path $recPath `
    -Sha (Get-R53Sha256 -Path $recPath) `
    -Fields @{
      outcome = [string]$wdv.outcome
      jobEmptyAfter = if ($wdv.reclaim) { (@($wdv.reclaim.pidsAfter).Count -eq 0) } else { $null }
      survivorCount = if ($wdv.reclaim) { @($wdv.reclaim.survivors).Count } else { $null }
      reclaimOutcome = if ($wdv.reclaim) { [string]$wdv.reclaim.outcome } else { $null }
    }
}

Step 'S11-residual'
# ============================================================ 11. residual check for THIS task
$residual = @()
if ($lv -and $lv.membershipAfterLaunch) {
  foreach ($m in @($lv.membershipAfterLaunch.members)) {
    $chk = Test-WdPidAliveExact -ProcId ([int]$m.pid) -ExpectedStartUtc ([string]$m.startUtc)
    if ($chk.alive) {
      $residual += [ordered]@{
        pid = $m.pid; image = $m.image; startUtc = $m.startUtc; reason = $chk.reason
      }
    }
  }
}

$extraAfter = @()
foreach ($em in $extraMembers) {
  $echk = Test-WdPidAliveExact -ProcId ([int]$em.pid) -ExpectedStartUtc ([string]$em.startUtc)
  $row = [ordered]@{
    pid = $em.pid; startUtc = $em.startUtc; image = $em.image
    attribution = $em.attribution
    aliveAfterReclaim = [bool]$echk.alive
    reason = $echk.reason
    currentStartUtc = $echk.currentStartUtc
    reclaimed = (-not $echk.alive)
  }
  $extraAfter += $row
  Emit -EventType 'EXTRA_MEMBER_OUTCOME' -Status $(if ($echk.alive) { 'survived' } else { 'gone' }) -Fields $row
}
$final = [ordered]@{
  schema                     = 1
  runId                      = $RunId
  taskId                     = $TaskId
  mode                       = $Mode
  finalizedUtc               = (Get-Date).ToUniversalTime().ToString('o')
  workerStatus               = if ($workerCompleted) { 'COMPLETE' } else { 'FAILED_OR_INTERRUPTED' }
  mainVerdict                = $review.verdict
  integrationDone            = [bool]$integration.integrated
  injected                   = $injected
  watchdogOutcome            = if ($wdv) { [string]$wdv.outcome } else { $null }
  membersAttributed          = if ($lv) { @($lv.membershipAfterLaunch.members).Count } else { $null }
  residualMembersOfThisTask  = $residual
  residualCount              = $residual.Count
  extraJobMembers            = $extraAfter
  extraMembersAllReclaimed   = if (@($extraAfter).Count -gt 0) { -not (@($extraAfter) | Where-Object { $_.aliveAfterReclaim }) } else { $null }
  eventFile                  = $omniEvent
  inputSha256                = $inputSha
  outputSha256               = $outSha
  escapeClaim                = 'NOT PROVEN. Only the members listed in the kernel job PID list were checked; a descendant that left the job before the listing is not covered by this run.'
}
$finalPath = Join-Path $taskDir 'task-final.json'
[IO.File]::WriteAllText($finalPath, ($final | ConvertTo-Json -Depth 8), $utf8NoBom)
Emit -EventType 'FINALIZED' -Status $review.verdict -Path $finalPath `
  -Sha (Get-R53Sha256 -Path $finalPath) `
  -Fields @{
    workerStatus = $final.workerStatus; mainVerdict = $final.mainVerdict
    integrationDone = $final.integrationDone; watchdogOutcome = $final.watchdogOutcome
    residualCount = $final.residualCount
  }

Write-Output ('R53_TASK_RESULT taskId=' + $TaskId + ' mode=' + $Mode +
  ' worker=' + $final.workerStatus + ' main=' + $final.mainVerdict +
  ' integrated=' + $final.integrationDone + ' watchdog=' + $final.watchdogOutcome +
  ' residual=' + $final.residualCount)
exit 0
