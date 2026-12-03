#requires -Version 5.1
<#
.SYNOPSIS
  A0 probe harness (DSH-RUNTIME-002 A0 conditional approval).

.DESCRIPTION
  Creates a temporary local standard account `dsh-probe`, runs the approved
  cross-account mechanism tests, then disables and deletes the account.

  AUTHORISED SCOPE (A0 approval):
    - create ONE temporary local standard account `dsh-probe`
    - verify: cross-account process launch, LOGON_WITH_PROFILE, stdio pipes,
      process handle wait/terminate, Job Object operations
    - collect SID / PID / handle / exit code / process-reclaim evidence
    - disable and delete `dsh-probe` immediately afterwards

  SCOPE DISCIPLINE - what this script deliberately does NOT do:
    - it does NOT probe inheritance permissions. Any test that wrote a probe file
      into F:\DSH has been REMOVED. That a fresh standard account inherits
      `Authenticated Users:Modify` on F:\DSH is asserted in the documents and is
      NOT re-tested by writing into the tree.
    - it creates NO scratch directory. Every probe launch uses %SystemRoot% as its
      working directory, and none of the approved commands writes a file, so the
      probe account never writes anywhere - let alone into F:\DSH.
    - the probe account never reads from or enumerates F:\DSH projects, code,
      governance material or historical evidence.

  FORBIDDEN by the same approval (enforced by this script):
    - adding `dsh-probe` to any DSH isolation group, granting any extra ACL
    - reading / traversing / modifying existing F:\DSH projects, code,
      governance material or historical evidence
    - modifying F:\DeepSeek Harness, app.asar or any existing project file
    - starting real DSH agents or real model tasks, writing real model credentials
    - any ACL change, DATA_ROOT creation, account pool creation, network config

  ON-DISK SIDE EFFECTS (complete list):
    - `C:\Users\dsh-probe` is created indirectly by Windows at first logon and is
      removed during cleanup (takeown + icacls + Remove-Item)
    - writes ONLY into <EvidenceRoot>\<UTC-stamp>\ - a brand-new folder that did
      not exist before the run: results.jsonl, summary.json, summary.md
    - touches nothing else on disk

  REQUIRES: administrator elevation (creating a local account needs it).

.PARAMETER EvidenceRoot
  Where to write evidence. Default: <script>\..\evidence\a0-probe

.PARAMETER KeepAccount
  For debugging only: skip the disable/delete step. NOT for normal runs.

.PARAMETER CleanupOnly
  Recovery mode: remove a leftover `dsh-probe` account and its profile, run no
  tests, write no evidence. Safe to repeat.

.EXAMPLE
  # Normal run, from an ELEVATED PowerShell 5.1
  .\a0-probe-run.ps1

.EXAMPLE
  # Recovery after an interrupted run
  .\a0-probe-run.ps1 -CleanupOnly
#>
[CmdletBinding()]
param(
  [string]$EvidenceRoot,
  [switch]$KeepAccount,
  [switch]$CleanupOnly
)

$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------- preconditions
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$isAdmin  = ([Security.Principal.WindowsPrincipal]$identity).IsInRole(
              [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
  if ($CleanupOnly) {
    Write-Output 'A0_CLEANUP_ONLY=NOT_ELEVATED'
    Write-Output 'reason=removing a local account and its profile requires administrator rights'
    Write-Output 'action=re-run with -CleanupOnly from an elevated PowerShell 5.1'
    exit 3
  }
  Write-Output 'A0_ABORT=NOT_ELEVATED'
  Write-Output ("current_user=" + $identity.Name)
  Write-Output 'reason=creating a local account requires administrator rights (Win32 5 otherwise)'
  Write-Output 'action=re-run this script from an elevated PowerShell 5.1'
  exit 3
}

if (-not $EvidenceRoot) {
  $EvidenceRoot = Join-Path (Split-Path -Parent $PSScriptRoot) 'evidence\a0-probe'
}
$stamp  = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
$runDir = Join-Path $EvidenceRoot $stamp
# No scratch directory is created for the probe. Every probe launch uses the
# Windows system directory as its working directory: it always exists, is
# readable by a standard user, and none of the approved commands writes a file.
# The probe account therefore never writes anywhere, let alone into F:\DSH.
$probeWorkDir = $env:SystemRoot
if (-not (Test-Path -LiteralPath $probeWorkDir)) { $probeWorkDir = 'C:\Windows' }

New-Item -ItemType Directory -Force -Path $runDir | Out-Null

# ---------------------------------------------------------------- cleanup-only
# Recovery entry point for an interrupted run: removes the probe account and its
# profile without touching anything else. Safe to run repeatedly.
if ($CleanupOnly) {
  $probeDir = Join-Path 'C:\Users' 'dsh-probe'
  $acct    = [bool](Get-LocalUser -Name 'dsh-probe' -ErrorAction SilentlyContinue)
  $profIn  = Test-Path -LiteralPath $probeDir
  Write-Output ('A0_CLEANUP_ONLY=1 account_before=' + $acct + ' profile_before=' + $profIn)

  if ($acct) { Disable-LocalUser -Name 'dsh-probe' -ErrorAction SilentlyContinue }
  try { if ($acct) { Remove-LocalUser -Name 'dsh-probe' -ErrorAction Stop } } catch { Write-Output ('remove_user_error=' + $_.Exception.Message) }
  if ($profIn) {
    & takeown.exe /F $probeDir /R /D Y 2>&1 | Out-Null
    & icacls.exe $probeDir /grant '*S-1-5-32-544:F' /T /C 2>&1 | Out-Null
    Remove-Item -LiteralPath $probeDir -Recurse -Force -ErrorAction SilentlyContinue
  }

  $acctAfter = [bool](Get-LocalUser -Name 'dsh-probe' -ErrorAction SilentlyContinue)
  $profAfter = Test-Path -LiteralPath $probeDir
  Write-Output ('A0_CLEANUP_ONLY_DONE=1 account_after=' + $acctAfter + ' profile_after=' + $profAfter)
  if ($acctAfter -or $profAfter) { exit 5 } else { exit 0 }
}

$results = [ordered]@{}
$phase   = 'init'

function Add-Result {
  param([string]$Id, [string]$Status, [hashtable]$Detail = @{})
  $results[$Id] = [ordered]@{
    id     = $Id
    status = $Status
    tsUtc  = (Get-Date).ToUniversalTime().ToString('o')
    detail = $Detail
  }
  Add-Content -LiteralPath (Join-Path $runDir 'results.jsonl') `
    -Value ($results[$Id] | ConvertTo-Json -Compress -Depth 8) -Encoding UTF8
  Write-Output ("[" + $Id + "] " + $Status)
}

# ---------------------------------------------------------------- P/Invoke surface
$pinvoke = @'
using System;
using System.Runtime.InteropServices;
using System.Text;

public class A0 {
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
  public struct STARTUPINFO {
    public int cb;
    public string lpReserved;
    public string lpDesktop;
    public string lpTitle;
    public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
    public short wShowWindow, cbReserved2;
    public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
  }

  [StructLayout(LayoutKind.Sequential)]
  public struct PROCESS_INFORMATION {
    public IntPtr hProcess, hThread;
    public int dwProcessId, dwThreadId;
  }

  [StructLayout(LayoutKind.Sequential)]
  public struct SECURITY_ATTRIBUTES {
    public int nLength;
    public IntPtr lpSecurityDescriptor;
    public bool bInheritHandle;
  }

  [DllImport("advapi32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
  public static extern bool CreateProcessWithLogonW(
    string lpUsername, string lpDomain, string lpPassword, uint dwLogonFlags,
    string lpApplicationName, string lpCommandLine, uint dwCreationFlags,
    IntPtr lpEnvironment, string lpCurrentDirectory,
    ref STARTUPINFO si, out PROCESS_INFORMATION pi);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool CreatePipe(out IntPtr hRead, out IntPtr hWrite, ref SECURITY_ATTRIBUTES sa, int size);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool SetHandleInformation(IntPtr h, uint mask, uint flags);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool ReadFile(IntPtr h, byte[] buf, int n, out int read, IntPtr ov);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool CloseHandle(IntPtr h);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern uint WaitForSingleObject(IntPtr h, uint ms);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool GetExitCodeProcess(IntPtr h, out uint code);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool TerminateProcess(IntPtr h, uint code);

  [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
  public static extern IntPtr CreateJobObjectW(IntPtr a, string name);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool AssignProcessToJobObject(IntPtr job, IntPtr proc);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool TerminateJobObject(IntPtr job, uint code);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool IsProcessInJob(IntPtr proc, IntPtr job, out bool result);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool GetProcessId(IntPtr h);
  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern uint ResumeThread(IntPtr hThread);


  public const uint LOGON_WITH_PROFILE = 0x00000001;
  public const uint CREATE_UNICODE_ENVIRONMENT = 0x00000400;
  public const uint CREATE_SUSPENDED           = 0x00000004;
  public const int  STARTF_USESTDHANDLES = 0x00000100;
  public const uint HANDLE_FLAG_INHERIT = 0x00000001;
}
'@
Add-Type -TypeDefinition $pinvoke -ErrorAction Stop

# Full path to cmd.exe. CreateProcessWithLogonW does not search PATH, so every
# launch must use this absolute path.
$script:cmdExe = $env:ComSpec
if (-not (Test-Path -LiteralPath $script:cmdExe)) { $script:cmdExe = (Get-Command cmd.exe).Source }

# ---------------------------------------------------------------- shell helper
function Invoke-AsProbe {
  param(
    [string]$Args,
    [string]$WorkDir,
    [int]$TimeoutMs = 60000,
    [switch]$Suspend
  )
  # Launch under dsh-probe via CreateProcessWithLogonW + LOGON_WITH_PROFILE.
  $si = New-Object A0+STARTUPINFO
  $si.cb = [Runtime.InteropServices.Marshal]::SizeOf($si)
  $pi = New-Object A0+PROCESS_INFORMATION

  # FIX (A0 run 20261203T174143Z, win32=3 ERROR_PATH_NOT_FOUND):
  # CreateProcessWithLogonW does NOT use the search path. A partial name such as
  # "cmd.exe" is resolved against the current drive/directory only, so it fails
  # once a real logon succeeds. Always pass the full executable path, both as
  # lpApplicationName and as the first token of lpCommandLine.
  $exe = $script:cmdExe
  $fullCommandLine = '"' + $exe + '" ' + $Args


  # -Suspend launches the process suspended so it can be joined to a Job BEFORE
  # it spawns any child. AssignProcessToJobObject only places the named process
  # in the job; children created earlier stay outside it.
  $flags = [A0]::CREATE_UNICODE_ENVIRONMENT
  if ($Suspend) { $flags = $flags -bor [A0]::CREATE_SUSPENDED }

  $ok = [A0]::CreateProcessWithLogonW(
          'dsh-probe', $env:COMPUTERNAME, $script:probePw,
          [A0]::LOGON_WITH_PROFILE, $exe, $fullCommandLine,
          $flags, [IntPtr]::Zero, $WorkDir,
          [ref]$si, [ref]$pi)
  if (-not $ok) {
    return [pscustomobject]@{
      launched = $false
      win32    = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
      pid      = $null
      hProcess = [IntPtr]::Zero
    }
  }
  return [pscustomobject]@{
    launched = $true
    win32    = 0
    pid      = $pi.dwProcessId
    hProcess = $pi.hProcess
    hThread  = $pi.hThread
  }
}

function Get-OwnerOf {
  param([int]$ProcId)
  try {
    $ci = Get-CimInstance Win32_Process -Filter ("ProcessId=" + $ProcId) -ErrorAction Stop
    $o  = Invoke-CimMethod -InputObject $ci -MethodName GetOwner -ErrorAction Stop
    return ($o.Domain + '\' + $o.User)
  } catch { return $null }
}

# ---------------------------------------------------------------- create account
$phase = 'create'
$probePw = $null
try {
  $bytes = New-Object byte[] 18
  [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
  $probePw = ([Convert]::ToBase64String($bytes) -replace '[^A-Za-z0-9]','').Substring(0,16)

  if (Get-LocalUser -Name 'dsh-probe' -ErrorAction SilentlyContinue) {
    throw 'dsh-probe already exists; refusing to reuse it (approval requires a fresh, single-use account)'
  }
  $sec = ConvertTo-SecureString $probePw -AsPlainText -Force
  New-LocalUser -Name 'dsh-probe' -Password $sec -PasswordNeverExpires `
    -UserMayNotChangePassword -Description 'DSH A0 temporary probe account' -ErrorAction Stop | Out-Null

  $u = Get-LocalUser -Name 'dsh-probe'
  $sid = $u.SID.Value
  Add-Result 'A0-SETUP' 'PASS' @{
    user = 'dsh-probe'; sid = $sid; enabled = $u.Enabled
    groups = @(Get-LocalGroup | Where-Object {
      (Get-LocalGroupMember -Group $_.Name -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -like '*dsh-probe' }).Count -gt 0
    } | Select-Object -ExpandProperty Name)
    note = 'password kept in memory only; never written to disk'
  }
} catch {
  Add-Result 'A0-SETUP' 'FAIL' @{ error = $_.Exception.Message }
  Write-Output 'A0_ABORT=ACCOUNT_SETUP_FAILED'
  exit 4
}

# ---------------------------------------------------------------- T-CROSS-01/02
$phase = 'cross'
try {
  $r = Invoke-AsProbe -Args '/c "echo A0CROSS & set USERPROFILE"' -WorkDir $probeWorkDir -TimeoutMs 60000
  $owner = if ($r.pid) { Get-OwnerOf -ProcId $r.pid } else { $null }
  if ($r.launched) {
    $null = [A0]::WaitForSingleObject($r.hProcess, 60000)
    $code = 0
    $null = [A0]::GetExitCodeProcess($r.hProcess, [ref]$code)
    Add-Result 'T-CROSS-01' 'PASS' @{
      pid = $r.pid; owner = $owner; exitCode = $code
      launchedVia = 'CreateProcessWithLogonW + LOGON_WITH_PROFILE'
    }
    Add-Result 'T-CROSS-02' $(if ($owner -like '*dsh-probe') { 'PASS' } else { 'FAIL' }) @{
      expectedOwner = ($env:COMPUTERNAME + '\dsh-probe'); observedOwner = $owner
      logonFlags = 'LOGON_WITH_PROFILE'
    }
  } else {
    Add-Result 'T-CROSS-01' 'FAIL' @{ win32 = $r.win32; hint = 'CreateProcessWithLogonW refused' }
    Add-Result 'T-CROSS-02' 'BLOCKED' @{ reason = 'launch failed' }
  }
} catch {
  Add-Result 'T-CROSS-01' 'FAIL' @{ error = $_.Exception.Message }
  Add-Result 'T-CROSS-02' 'BLOCKED' @{ reason = $_.Exception.Message }
}

# ---------------------------------------------------------------- T-CROSS-04
$phase = 'handle'
try {
  $r = Invoke-AsProbe -Args '/c "ping -n 6 127.0.0.1 > nul"' -WorkDir $probeWorkDir -TimeoutMs 60000
  if ($r.launched) {
    $wait0   = [A0]::WaitForSingleObject($r.hProcess, 0)        # 0x102 = WAIT_TIMEOUT expected
    $termOk  = [A0]::TerminateProcess($r.hProcess, 1)
    $wait1   = [A0]::WaitForSingleObject($r.hProcess, 15000)    # 0x0 expected
    Add-Result 'T-CROSS-04' $(if ($termOk -and $wait1 -eq 0) { 'PASS' } else { 'FAIL' }) @{
      pid = $r.pid; waitBefore = $wait0; terminateOk = $termOk; waitAfter = $wait1
      note = 'WAIT_TIMEOUT=258, WAIT_OBJECT_0=0'
    }
    $null = [A0]::CloseHandle($r.hProcess)
  } else {
    Add-Result 'T-CROSS-04' 'BLOCKED' @{ win32 = $r.win32 }
  }
} catch { Add-Result 'T-CROSS-04' 'FAIL' @{ error = $_.Exception.Message } }

# ---------------------------------------------------------------- T-STDIO-01
$phase = 'stdio-dotnet'
try {
  $sec = ConvertTo-SecureString $probePw -AsPlainText -Force
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName  = $script:cmdExe          # full path: CreateProcessWithLogonW has no PATH search
  $psi.Arguments = '/c "echo DOTNETSTDIO"'
  $psi.UseShellExecute = $false
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardInput  = $true
  $psi.RedirectStandardError  = $true
  $psi.CreateNoWindow = $true
  $p = [System.Diagnostics.Process]::Start($psi.FileName, $psi.Arguments, 'dsh-probe', $sec, $env:COMPUTERNAME)
  if ($null -eq $p) {
    throw 'Process.Start returned $null (credential overload produced no process object)'
  }
  $out = $p.StandardOutput.ReadToEnd()
  $null = $p.WaitForExit(30000)
  $owner = Get-OwnerOf -ProcId $p.Id
  Add-Result 'T-STDIO-01' 'PASS' @{
    note = 'credential overload + redirection coexist'
    owner = $owner; stdoutLen = $out.Length; exitCode = $p.ExitCode
  }
} catch {
  Add-Result 'T-STDIO-01' 'FAIL' @{
    error = $_.Exception.Message
    interpretation = 'the .NET credential overload does not support redirected stdio; fall back to T-STDIO-02'
  }
}

# ---------------------------------------------------------------- T-STDIO-02
$phase = 'stdio-pipe'
try {
  $sa = New-Object A0+SECURITY_ATTRIBUTES
  $sa.nLength = [Runtime.InteropServices.Marshal]::SizeOf($sa)
  $sa.bInheritHandle = $true
  $sa.lpSecurityDescriptor = [IntPtr]::Zero

  $hOutR = [IntPtr]::Zero; $hOutW = [IntPtr]::Zero
  $piperr = [A0]::CreatePipe([ref]$hOutR, [ref]$hOutW, [ref]$sa, 0)
  $null = [A0]::SetHandleInformation($hOutR, [A0]::HANDLE_FLAG_INHERIT, 0)

  $si = New-Object A0+STARTUPINFO
  $si.cb = [Runtime.InteropServices.Marshal]::SizeOf($si)
  $si.dwFlags = [A0]::STARTF_USESTDHANDLES
  $si.hStdOutput = $hOutW
  $si.hStdError  = $hOutW
  $si.hStdInput  = [IntPtr]::Zero

  $pi = New-Object A0+PROCESS_INFORMATION
  $cmdArgs = '/c "echo PIPESTDIO"'
  $pipeCmdLine = '"' + $script:cmdExe + '" ' + $cmdArgs
  $ok = [A0]::CreateProcessWithLogonW('dsh-probe', $env:COMPUTERNAME, $probePw,
          [A0]::LOGON_WITH_PROFILE, $script:cmdExe, $pipeCmdLine, [A0]::CREATE_UNICODE_ENVIRONMENT,
          [IntPtr]::Zero, $probeWorkDir, [ref]$si, [ref]$pi)
  if ($ok) {
    $null = [A0]::CloseHandle($hOutW)
    $buf = New-Object byte[] 4096
    $read = 0
    $sb = New-Object System.Text.StringBuilder
    while ([A0]::ReadFile($hOutR, $buf, $buf.Length, [ref]$read, [IntPtr]::Zero) -and $read -gt 0) {
      [void]$sb.Append([Text.Encoding]::ASCII.GetString($buf, 0, $read))
      if ($sb.Length -gt 8192) { break }
    }
    $null = [A0]::WaitForSingleObject($pi.hProcess, 30000)
    $code = 0; $null = [A0]::GetExitCodeProcess($pi.hProcess, [ref]$code)
    $null = [A0]::CloseHandle($pi.hProcess); $null = [A0]::CloseHandle($pi.hThread)
    $text = $sb.ToString()
    Add-Result 'T-STDIO-02' $(if ($text -match 'PIPESTDIO') { 'PASS' } else { 'FAIL' }) @{
      pid = $pi.dwProcessId; exitCode = $code; capturedLen = $text.Length
      capturedHasMarker = [bool]($text -match 'PIPESTDIO')
      note = 'CreateProcessWithLogonW + CreatePipe + STARTF_USESTDHANDLES'
    }
  } else {
    Add-Result 'T-STDIO-02' 'FAIL' @{ win32 = [Runtime.InteropServices.Marshal]::GetLastWin32Error() }
  }
  if ($hOutR -ne [IntPtr]::Zero) { $null = [A0]::CloseHandle($hOutR) }
} catch {
  Add-Result 'T-STDIO-02' 'FAIL' @{ error = $_.Exception.Message }
}

# ---------------------------------------------------------------- T-JOB-01/02
$phase = 'job'
try {
  $job = [A0]::CreateJobObjectW([IntPtr]::Zero, $null)
  $r = Invoke-AsProbe -Args '/c "ping -n 20 127.0.0.1 > nul"' -WorkDir $probeWorkDir -TimeoutMs 60000
  if ($r.launched) {
    $assign = [A0]::AssignProcessToJobObject($job, $r.hProcess)
    $inJob  = $false
    $null = [A0]::IsProcessInJob($r.hProcess, $job, [ref]$inJob)
    $term   = [A0]::TerminateJobObject($job, 1)
    $wait   = [A0]::WaitForSingleObject($r.hProcess, 15000)
    Add-Result 'T-JOB-01' $(if ($assign -and $term -and $wait -eq 0) { 'PASS' } else { 'FAIL' }) @{
      pid = $r.pid; assignOk = $assign; isInJob = $inJob
      terminateJobOk = $term; waitAfterTerminate = $wait
      note = 'TerminateJobObject is the reliable path; KILL_ON_JOB_CLOSE proved unreliable earlier'
    }
    $null = [A0]::CloseHandle($r.hProcess)
  } else {
    Add-Result 'T-JOB-01' 'BLOCKED' @{ win32 = $r.win32 }
  }
  $null = [A0]::CloseHandle($job)
} catch { Add-Result 'T-JOB-01' 'FAIL' @{ error = $_.Exception.Message } }

try {
  # 3-level tree: cmd -> cmd -> cmd, each sleeping, all under one Job
  $job = [A0]::CreateJobObjectW([IntPtr]::Zero, $null)
  $cmdArgs = '/c "start /b cmd /c start /b cmd /c ping -n 40 127.0.0.1 > nul & ping -n 40 127.0.0.1 > nul"'
  # Suspended launch is mandatory here: the whole point of T-JOB-02 is that the
  # descendants are created AFTER the process is in the job.
  $r = Invoke-AsProbe -Args $cmdArgs -WorkDir $probeWorkDir -TimeoutMs 60000 -Suspend
  if ($r.launched) {
    $assign = [A0]::AssignProcessToJobObject($job, $r.hProcess)
    # Resume only after the job assignment, so every descendant is captured.
    $null = [A0]::ResumeThread($r.hThread)
    $null = [A0]::CloseHandle($r.hThread)
    Start-Sleep -Seconds 3
    $before = @(Get-CimInstance Win32_Process -Filter "Name='cmd.exe'" -ErrorAction SilentlyContinue |
                 Where-Object { (Get-OwnerOf -ProcId $_.ProcessId) -like '*dsh-probe' })
    $term = [A0]::TerminateJobObject($job, 1)
    Start-Sleep -Seconds 3
    $after = @(Get-CimInstance Win32_Process -Filter "Name='cmd.exe'" -ErrorAction SilentlyContinue |
                Where-Object { (Get-OwnerOf -ProcId $_.ProcessId) -like '*dsh-probe' })
    Add-Result 'T-JOB-02' $(if ($term -and $after.Count -eq 0) { 'PASS' } else { 'FAIL' }) @{
      assignOk = $assign; probeCmdBefore = $before.Count; probeCmdAfter = $after.Count
      note = 'verifies the whole tree is captured and reclaimed'
    }
    $null = [A0]::CloseHandle($r.hProcess)
  } else {
    Add-Result 'T-JOB-02' 'BLOCKED' @{ win32 = $r.win32 }
  }
  $null = [A0]::CloseHandle($job)
} catch { Add-Result 'T-JOB-02' 'FAIL' @{ error = $_.Exception.Message } }

# ---------------------------------------------------------------- T-REC-01
$phase = 'pid-reuse'
try {
  $r1 = Invoke-AsProbe -Args '/c "exit 0"' -WorkDir $probeWorkDir -TimeoutMs 30000
  $identity1 = $null
  if ($r1.launched) {
    $pobj = Get-Process -Id $r1.pid -ErrorAction SilentlyContinue
    $identity1 = @{
      pid = $r1.pid
      startUtc = if ($pobj) { $pobj.StartTime.ToUniversalTime().ToString('o') } else { $null }
      owner = Get-OwnerOf -ProcId $r1.pid
    }
    $null = [A0]::WaitForSingleObject($r1.hProcess, 15000)
    $null = [A0]::CloseHandle($r1.hProcess)
  }
  Add-Result 'T-REC-01' $(if ($identity1.pid) { 'PASS' } else { 'BLOCKED' }) @{
    identity = $identity1
    note = 'triple (pid + startUtc + owner) captured while the process was alive'
  }
} catch { Add-Result 'T-REC-01' 'FAIL' @{ error = $_.Exception.Message } }

# ---------------------------------------------------------------- cleanup
# One routine serves both the normal end-of-run path and -CleanupOnly, so an
# interrupted run can always be recovered with the same code.
function Invoke-ProbeCleanup {
  param([switch]$ReportResult)

  $gone = $false
  $prof = Join-Path 'C:\Users' 'dsh-probe'
  $profExisted = Test-Path -LiteralPath $prof
  $profRemoved = $false
  $err = $null

  try {
    if (Get-LocalUser -Name 'dsh-probe' -ErrorAction SilentlyContinue) {
      Disable-LocalUser -Name 'dsh-probe' -ErrorAction SilentlyContinue
      Remove-LocalUser  -Name 'dsh-probe' -ErrorAction Stop
    }
    $gone = -not [bool](Get-LocalUser -Name 'dsh-probe' -ErrorAction SilentlyContinue)
  } catch {
    $err = $_.Exception.Message
  }

  # The profile folder is owned by the (now deleted) account SID, so a plain
  # Remove-Item fails. Elevated runs can take ownership first.
  if ($profExisted) {
    try {
      & takeown.exe /F $prof /R /D Y 2>&1 | Out-Null
      & icacls.exe $prof /grant '*S-1-5-32-544:F' /T /C 2>&1 | Out-Null
      Remove-Item -LiteralPath $prof -Recurse -Force -ErrorAction Stop
      $profRemoved = $true
    } catch {
      $profRemoved = $false
    }
  }

  if ($ReportResult) {
    Add-Result 'A0-CLEANUP' $(if ($gone) { 'PASS' } else { 'FAIL' }) @{
      accountDeleted = $gone; profileDirExisted = $profExisted
      profileRemoved = $profRemoved; error = $err
      note = 'account disabled then deleted; single-use, never reused'
    }
  }

  return [pscustomobject]@{
    accountDeleted = $gone; profileDirExisted = $profExisted
    profileRemoved = $profRemoved; error = $err
  }
}

$phase = 'cleanup'
if ($KeepAccount) {
  Add-Result 'A0-CLEANUP' 'SKIPPED' @{ note = '-KeepAccount was supplied (debug only)' }
} else {
  $null = Invoke-ProbeCleanup -ReportResult
}
$probePw = $null
[GC]::Collect()

# ---------------------------------------------------------------- summary
$summary = [ordered]@{
  runDir   = $runDir
  stampUtc = $stamp
  probeSid = $sid
  tests    = $results
}
$summary | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $runDir 'summary.json') -Encoding UTF8

$lines = @('# A0 probe run ' + $stamp, '', '| test | status |', '|---|---|')
foreach ($k in $results.Keys) { $lines += ('| ' + $k + ' | ' + $results[$k].status + ' |') }
$lines += ''
$lines += 'Evidence: `results.jsonl` + `summary.json` + this folder.'
($lines -join "`n") | Set-Content -LiteralPath (Join-Path $runDir 'summary.md') -Encoding UTF8

Write-Output ''
Write-Output ('A0_DONE=1 evidence=' + $runDir)
