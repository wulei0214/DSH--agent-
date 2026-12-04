$ErrorActionPreference = 'Stop'
. 'F:\DSH\test_demo\draft\gh-sync\runtime-001\impl\watchdog\wd-lib.ps1'

# R51-02 (L-3) feasibility probe: can we read kernel Job accounting counters?
$jobName = 'Local\R51-ACCT-' + [guid]::NewGuid().ToString()
$job = [WD]::CreateJobObjectW([IntPtr]::Zero, $jobName)
"job_handle=$job"

$acct0 = Get-WdJobAccounting -Job $job
"initial: ok=$($acct0.ok) total=$($acct0.totalProcesses) active=$($acct0.activeProcesses) terminated=$($acct0.totalTerminated) err=$($acct0.error)"

# Launch two suspended children, assign both, then resume.
$procs = @()
for ($i = 0; $i -lt 2; $i++) {
  $p = Start-WdSuspendedProcess -CommandLine '/c "ping -n 60 127.0.0.1 > nul"' -WorkDir $env:SystemRoot
  if (-not $p.launched) { "launch failed win32=$($p.win32)"; continue }
  $a = [WD]::AssignProcessToJobObject($job, $p.hProcess)
  $null = [WD]::ResumeThread($p.hThread)
  $null = [WD]::CloseHandle($p.hProcess)
  $null = [WD]::CloseHandle($p.hThread)
  $procs += $p.pid
  "launched pid=$($p.pid) assigned=$a"
}
Start-Sleep -Milliseconds 900

$acct1 = Get-WdJobAccounting -Job $job
"after assign: ok=$($acct1.ok) total=$($acct1.totalProcesses) active=$($acct1.activeProcesses) terminated=$($acct1.totalTerminated)"

$strict = Get-WdJobPidListStrict -Job $job -InitialSlots 1
"strict list: ok=$($strict.ok) complete=$($strict.complete) assigned=$($strict.assigned) returned=$($strict.returned) pids=$($strict.pids -join ',')"

# Cross-check: accounting active count must equal strict list count.
"crosscheck_active_eq_listcount=$([int]$acct1.activeProcesses -eq @($strict.pids).Count)"

$t = [WD]::TerminateJobObject($job, 1)
"terminate=$t"
Start-Sleep -Milliseconds 900

$acct2 = Get-WdJobAccounting -Job $job
"after terminate: ok=$($acct2.ok) total=$($acct2.totalProcesses) active=$($acct2.activeProcesses) terminated=$($acct2.totalTerminated)"
"VALIDATION: active_after_terminate_is_zero=$([int]$acct2.activeProcesses -eq 0)"
"VALIDATION: total_ge_2=$([int]$acct2.totalProcesses -ge 2)"
"VALIDATION: terminated_ge_2=$([int]$acct2.totalTerminated -ge 2)"

# Negative control: does a failed read look like success?
$bad = Get-WdJobAccounting -Job ([IntPtr]::Zero)
"null_handle: ok=$($bad.ok) active=$($bad.activeProcesses) err=$($bad.error)"
"VALIDATION: null_handle_not_mistaken_for_zero=$($bad.ok -eq $false -and $null -eq $bad.activeProcesses)"

$null = [WD]::CloseHandle($job)
