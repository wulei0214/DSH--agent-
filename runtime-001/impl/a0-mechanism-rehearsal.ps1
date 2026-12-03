#requires -Version 5.1
<#
.SYNOPSIS
  A0 mechanism rehearsal (same-account, non-destructive).

.DESCRIPTION
  Pre-validates the A0 harness logic WITHOUT creating the dsh-probe account.
  Everything here runs as the current user and proves only the *mechanism*,
  not cross-account isolation.

  What it establishes:
    R1  CreateProcessWithLogonW is callable from a non-elevated process;
        with a non-existent account it fails with Win32 1326 (ERROR_LOGON_FAILURE),
        which proves the API path works and only a real account is missing.
    R2  The .NET credential overload reaches credential validation and throws
        Win32Exception "user name or password is incorrect" for the same reason.
    R3  Job Object pattern: CREATE_SUSPENDED -> AssignProcessToJobObject ->
        ResumeThread -> TerminateJobObject reclaims the whole tree.
    R4  Counter-example: assigning AFTER children already exist leaves them
        outside the job, so they survive TerminateJobObject. This is why the
        suspended pattern is mandatory.
    R5  PID triple (pid + startUtc + owner) is capturable while the process lives.

  NOT a substitute for A0. Cross-account identity, LOGON_WITH_PROFILE and
  stdio-with-credentials remain UNVERIFIED until A0 runs with elevation.

.PARAMETER EvidenceRoot
  Default: <script>\..\evidence\a0-probe
#>
[CmdletBinding()]
param([string]$EvidenceRoot)

$ErrorActionPreference = 'Stop'

if (-not $EvidenceRoot) {
  $EvidenceRoot = Join-Path (Split-Path -Parent $PSScriptRoot) 'evidence\a0-probe'
}
$stamp  = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
$runDir = Join-Path $EvidenceRoot ('rehearsal-' + $stamp)
New-Item -ItemType Directory -Force -Path $runDir | Out-Null

function Add-Result {
  param([string]$Id, [string]$Status, [hashtable]$Detail = @{})
  $row = [ordered]@{
    id = $Id; status = $Status
    tsUtc = (Get-Date).ToUniversalTime().ToString('o')
    detail = $Detail
  }
  Add-Content -LiteralPath (Join-Path $runDir 'results.jsonl') `
    -Value ($row | ConvertTo-Json -Compress -Depth 8) -Encoding UTF8
  Write-Output ('[' + $Id + '] ' + $Status)
}

# ------------------------------------------------------------------ type surface
$src = @'
using System;
using System.Runtime.InteropServices;

public class A0Reh {
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
  public struct SI {
    public int cb;
    public string lpReserved, lpDesktop, lpTitle;
    public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
    public short wShowWindow, cbReserved2;
    public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
  }

  [StructLayout(LayoutKind.Sequential)]
  public struct PI {
    public IntPtr hProcess, hThread;
    public int dwProcessId, dwThreadId;
  }

  [DllImport("advapi32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
  public static extern bool CreateProcessWithLogonW(
    string u, string d, string p, uint flags,
    string app, string cmd, uint cflags, IntPtr env, string cwd,
    ref SI si, out PI pi);

  [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
  public static extern bool CreateProcessW(
    string app, string cmd, IntPtr pa, IntPtr ta, bool inherit,
    uint flags, IntPtr env, string cwd, ref SI si, out PI pi);

  [DllImport("kernel32.dll", SetLastError=true)] public static extern uint ResumeThread(IntPtr h);
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool CloseHandle(IntPtr h);
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool IsProcessInJob(IntPtr p, IntPtr j, out bool r);

  [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
  public static extern IntPtr CreateJobObjectW(IntPtr a, string n);

  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool AssignProcessToJobObject(IntPtr j, IntPtr p);
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool TerminateJobObject(IntPtr j, uint c);

  public const uint LOGON_WITH_PROFILE = 1;
  public const uint CREATE_UNICODE_ENVIRONMENT = 0x400;
  public const uint CREATE_SUSPENDED = 0x4;
  public const uint CREATE_NO_WINDOW = 0x8000000;
}
'@
Add-Type -TypeDefinition $src -ErrorAction Stop

function Get-DescendantPids {
  param([int]$RootPid)
  if ($RootPid -le 0) { return @() }
  $parent = @{}
  foreach ($p in (Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)) {
    $parent[[int]$p.ProcessId] = [int]$p.ParentProcessId
  }
  $acc = New-Object System.Collections.ArrayList
  $q   = New-Object System.Collections.Queue
  $q.Enqueue($RootPid)
  $guard = 0
  while ($q.Count -gt 0 -and $guard -lt 5000) {
    $guard++
    $cur = [int]$q.Dequeue()
    foreach ($kv in $parent.GetEnumerator()) {
      if ($kv.Value -eq $cur -and -not $acc.Contains($kv.Key)) {
        [void]$acc.Add($kv.Key)
        $q.Enqueue($kv.Key)
      }
    }
  }
  return @($acc)
}

function Get-OwnerOf {
  param([int]$ProcId)
  try {
    $ci = Get-CimInstance Win32_Process -Filter ('ProcessId=' + $ProcId) -ErrorAction Stop
    $o  = Invoke-CimMethod -InputObject $ci -MethodName GetOwner -ErrorAction Stop
    return ($o.Domain + '\' + $o.User)
  } catch { return $null }
}

# ------------------------------------------------------------------ R1
try {
  $si = New-Object A0Reh+SI
  $si.cb = [Runtime.InteropServices.Marshal]::SizeOf($si)
  $pi = New-Object A0Reh+PI
  $ok = [A0Reh]::CreateProcessWithLogonW(
          'dsh-probe-nonexistent', $env:COMPUTERNAME, '<dummy-not-a-real-password>',
          [A0Reh]::LOGON_WITH_PROFILE, $null, 'cmd.exe /c "exit 0"',
          [A0Reh]::CREATE_UNICODE_ENVIRONMENT, [IntPtr]::Zero, $env:TEMP,
          [ref]$si, [ref]$pi)
  $err = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
  $verdict = if ((-not $ok) -and $err -eq 1326) { 'PASS' } elseif ($ok) { 'ANOMALY_LAUNCHED' } else { 'FAIL' }
  Add-Result 'R1-CPLW-CALLPATH' $verdict @{
    callSucceeded = $ok
    win32 = $err
    win32Meaning = '1326 = ERROR_LOGON_FAILURE (account absent or bad password)'
    interpretation = 'The API path is reachable from a non-elevated caller; only a real account is missing.'
    elevated = $false
    privilegeNote = 'CreateProcessWithLogonW does not require SeTcbPrivilege / SeAssignPrimaryToken'
  }
  if ($ok) {
    $null = [A0Reh]::CloseHandle($pi.hProcess); $null = [A0Reh]::CloseHandle($pi.hThread)
  }
} catch {
  Add-Result 'R1-CPLW-CALLPATH' 'FAIL' @{ error = $_.Exception.Message }
}

# ------------------------------------------------------------------ R2
try {
  $sec = ConvertTo-SecureString '<dummy-not-a-real-password>' -AsPlainText -Force
  $p = [System.Diagnostics.Process]::Start('cmd.exe', '/c "exit 0"', 'dsh-probe-nonexistent', $sec, $env:COMPUTERNAME)
  Add-Result 'R2-DOTNET-CRED' 'ANOMALY_LAUNCHED' @{ pid = $p.Id }
} catch {
  $inner = $_.Exception.InnerException
  $msg = if ($inner) { $inner.Message } else { $_.Exception.Message }
  $type = if ($inner) { $inner.GetType().FullName } else { $_.Exception.GetType().FullName }
  $ok = ($msg -match 'user name or password is incorrect') -or ($msg -match '用户名或密码不正确')
  Add-Result 'R2-DOTNET-CRED' $(if ($ok) { 'PASS' } else { 'INCONCLUSIVE' }) @{
    exceptionType = $type
    message = $msg
    interpretation = 'Stops at credential validation, before any stdio handling. T-STDIO-01 therefore remains UNVERIFIED.'
  }
}

# ------------------------------------------------------------------ R3
try {
  $job = [A0Reh]::CreateJobObjectW([IntPtr]::Zero, $null)
  $si = New-Object A0Reh+SI
  $si.cb = [Runtime.InteropServices.Marshal]::SizeOf($si)
  $pi = New-Object A0Reh+PI
  $cmd = 'cmd.exe /c "start /b cmd /c start /b cmd /c ping -n 60 127.0.0.1 > nul & ping -n 60 127.0.0.1 > nul"'
  $ok = [A0Reh]::CreateProcessW($env:ComSpec, $cmd, [IntPtr]::Zero, [IntPtr]::Zero, $false,
          ($([A0Reh]::CREATE_SUSPENDED) -bor $([A0Reh]::CREATE_NO_WINDOW)),
          [IntPtr]::Zero, $env:TEMP, [ref]$si, [ref]$pi)
  if (-not $ok) { throw ('CreateProcessW failed, win32=' + [Runtime.InteropServices.Marshal]::GetLastWin32Error()) }

  $rootPid = $pi.dwProcessId
  $assign  = [A0Reh]::AssignProcessToJobObject($job, $pi.hProcess)
  $inJob   = $false
  $null    = [A0Reh]::IsProcessInJob($pi.hProcess, $job, [ref]$inJob)
  $null    = [A0Reh]::ResumeThread($pi.hThread)

  Start-Sleep -Seconds 4
  $tree   = @(Get-DescendantPids -RootPid $rootPid)
  $all    = @($rootPid) + $tree
  $before = @($all | Where-Object { Get-Process -Id $_ -ErrorAction SilentlyContinue })
  $term   = [A0Reh]::TerminateJobObject($job, 1)
  Start-Sleep -Seconds 3
  $after  = @($all | Where-Object { Get-Process -Id $_ -ErrorAction SilentlyContinue })

  Add-Result 'R3-JOB-SUSPENDED' $(if ($assign -and $term -and $after.Count -eq 0) { 'PASS' } else { 'FAIL' }) @{
    rootPid = $rootPid
    assignOk = $assign; isInJob = $inJob
    descendants = $tree.Count
    aliveBefore = $before.Count
    terminateJobOk = $term
    aliveAfter = $after.Count
    survivingPids = $after
    pattern = 'CREATE_SUSPENDED -> AssignProcessToJobObject -> ResumeThread -> TerminateJobObject'
  }

  foreach ($x in $after) { try { Stop-Process -Id $x -Force -ErrorAction SilentlyContinue } catch {} }
  $null = [A0Reh]::CloseHandle($job)
  $null = [A0Reh]::CloseHandle($pi.hProcess)
  $null = [A0Reh]::CloseHandle($pi.hThread)
} catch {
  Add-Result 'R3-JOB-SUSPENDED' 'FAIL' @{ error = $_.Exception.Message }
}

# ------------------------------------------------------------------ R4
try {
  $job = [A0Reh]::CreateJobObjectW([IntPtr]::Zero, $null)
  $si = New-Object A0Reh+SI
  $si.cb = [Runtime.InteropServices.Marshal]::SizeOf($si)
  $pi = New-Object A0Reh+PI
  $cmd = 'cmd.exe /c "start /b cmd /c ping -n 60 127.0.0.1 > nul & ping -n 60 127.0.0.1 > nul"'
  $ok = [A0Reh]::CreateProcessW($env:ComSpec, $cmd, [IntPtr]::Zero, [IntPtr]::Zero, $false,
          ($([A0Reh]::CREATE_SUSPENDED) -bor $([A0Reh]::CREATE_NO_WINDOW)),
          [IntPtr]::Zero, $env:TEMP, [ref]$si, [ref]$pi)
  if (-not $ok) { throw ('CreateProcessW failed, win32=' + [Runtime.InteropServices.Marshal]::GetLastWin32Error()) }

  $rootPid = $pi.dwProcessId
  $null = [A0Reh]::ResumeThread($pi.hThread)   # resume FIRST: children spawn before assignment
  Start-Sleep -Seconds 4
  $tree = @(Get-DescendantPids -RootPid $rootPid)
  $assign = [A0Reh]::AssignProcessToJobObject($job, $pi.hProcess)   # too late for existing children
  $all = @($rootPid) + $tree
  $term = [A0Reh]::TerminateJobObject($job, 1)
  Start-Sleep -Seconds 3
  $after = @($all | Where-Object { Get-Process -Id $_ -ErrorAction SilentlyContinue })

  Add-Result 'R4-JOB-LATE-ASSIGN' $(if ($after.Count -gt 0) { 'PASS' } else { 'INCONCLUSIVE' }) @{
    rootPid = $rootPid
    assignOk = $assign
    descendants = $tree.Count
    terminateJobOk = $term
    aliveAfter = $after.Count
    survivingPids = $after
    interpretation = 'Assigning after children already exist leaves them outside the job; they survive TerminateJobObject. Hence the suspended pattern is MANDATORY.'
  }

  foreach ($x in $after) { try { Stop-Process -Id $x -Force -ErrorAction SilentlyContinue } catch {} }
  $null = [A0Reh]::CloseHandle($job)
  $null = [A0Reh]::CloseHandle($pi.hProcess)
  $null = [A0Reh]::CloseHandle($pi.hThread)
} catch {
  Add-Result 'R4-JOB-LATE-ASSIGN' 'FAIL' @{ error = $_.Exception.Message }
}

# ------------------------------------------------------------------ R5
try {
  $p = Start-Process -FilePath 'cmd.exe' -ArgumentList '/c','ping -n 5 127.0.0.1 > nul' -PassThru -WindowStyle Hidden
  $live = Get-Process -Id $p.Id -ErrorAction Stop
  $triple = [ordered]@{
    pid      = $p.Id
    startUtc = $live.StartTime.ToUniversalTime().ToString('o')
    owner    = Get-OwnerOf -ProcId $p.Id
    capturedWhileAlive = $true
  }
  $null = $p.WaitForExit(20000)
  Add-Result 'R5-PID-TRIPLE' $(if ($triple.startUtc -and $triple.owner) { 'PASS' } else { 'FAIL' }) @{
    triple = $triple
    interpretation = 'A dead PID cannot prove reuse; the triple must be captured while the process is alive.'
  }
} catch {
  Add-Result 'R5-PID-TRIPLE' 'FAIL' @{ error = $_.Exception.Message }
}

# ------------------------------------------------------------------ summary
$rows = @()
$resultsFile = Join-Path $runDir 'results.jsonl'
if (Test-Path -LiteralPath $resultsFile) {
  foreach ($line in (Get-Content -LiteralPath $resultsFile -Encoding UTF8)) {
    if ($line.Trim()) { $rows += ($line | ConvertFrom-Json) }
  }
}
$md = @('# A0 mechanism rehearsal ' + $stamp, '',
        'Run as: `' + $env:USERNAME + '` (non-elevated). No account was created.', '',
        '| rehearsal | status |', '|---|---|')
foreach ($r in $rows) { $md += ('| ' + $r.id + ' | ' + $r.status + ' |') }
$md += @('', 'These are MECHANISM rehearsals only. They do not verify cross-account identity.',
         'Cross-account items stay UNVERIFIED until A0 runs elevated.')
($md -join "`n") | Set-Content -LiteralPath (Join-Path $runDir 'summary.md') -Encoding UTF8

Write-Output ''
Write-Output ('REHEARSAL_DONE=1 evidence=' + $runDir)
