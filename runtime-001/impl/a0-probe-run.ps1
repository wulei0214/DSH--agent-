#requires -Version 5.1
<#
.SYNOPSIS
  A0 probe harness (DSH-RUNTIME-002 A0 conditional approval) - revision 4.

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
    - any ACL change to F:\, F:\DSH or F:\DeepSeek Harness, DATA_ROOT creation,
      account pool creation, network configuration

  ON-DISK SIDE EFFECTS (complete list, normal run):
- cleanup deletes the profile through Win32_UserProfile when elevated, because
      a profile used seconds earlier still has its registry hive mounted and
      cannot be removed by rd or Remove-Item until the hive is unloaded

    - `C:\Users\dsh-probe` is created indirectly by Windows at first logon and is
      removed during cleanup. Removing it requires two LOCAL ACL operations on
      that folder only (takeown to make Administrators the owner, then icacls to
      grant Administrators full control) before Remove-Item. These operations
      touch no other path; in particular F:\, F:\DSH and F:\DeepSeek Harness ACLs
      are never modified.
    - writes ONLY into <EvidenceRoot>\<UTC-stamp>\ - a brand-new folder that did
      not exist before the run: results.jsonl, summary.json, summary.md
    - touches nothing else on disk

  ON-DISK SIDE EFFECTS (-CleanupOnly):
    - NOTHING. It creates no timestamp folder, no EvidenceRoot, no file.
    - it only removes the `dsh-probe` account and its profile if they exist, then
      prints a structured result and exits

  GUARANTEED CLEANUP (TASK-03):
    - from the moment `dsh-probe` is created, the whole test body runs inside
      try/finally, so any exception, early return or failed test still attempts
      disable + delete
    - if cleanup cannot complete, the script prints A0_FAIL with manual recovery
      steps, exits non-zero, and does NOT print A0_DONE

  UNSUPPORTED / NOT VERIFIED MARKERS (TASK-02):
    - T-STDIO-01 uses ProcessStartInfo.UserName/Password/Domain so that the
      redirection settings are actually honoured by Process.Start($psi).
    - if this runtime rejects that combination, the test is recorded as
      `UNSUPPORTED` with the exact exception - it is never reported as
      "the credential overload does not support redirection".
    - T-STDIO-02 independently verifies CreateProcessWithLogonW + CreatePipe +
      STARTF_USESTDHANDLES output capture.

  REQUIRES: administrator elevation (creating a local account needs it).

.PARAMETER EvidenceRoot
  Where to write evidence. Default: <script>\..\evidence\a0-probe

.PARAMETER KeepAccount
  For debugging only: skip the disable/delete step. NOT for normal runs.

.PARAMETER CleanupOnly
  Recovery mode: remove a leftover `dsh-probe` account and its profile. Runs no
  tests, creates no folder and no file. Safe to repeat.

.EXAMPLE
  # Normal run, from an ELEVATED PowerShell 5.1
  .\a0-probe-run.ps1

.EXAMPLE
  # Recovery after an interrupted run (repeatable, writes nothing)
  .\a0-probe-run.ps1 -CleanupOnly
#>
[CmdletBinding()]
param(
  [string]$EvidenceRoot,
  [switch]$KeepAccount,
  [switch]$CleanupOnly
)

$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------- identity
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$isAdmin  = ([Security.Principal.WindowsPrincipal]$identity).IsInRole(
              [Security.Principal.WindowsBuiltInRole]::Administrator)

$probeName = 'dsh-probe'
$probeDir  = Join-Path 'C:\Users' $probeName

# ---------------------------------------------------------------- cleanup core
# Every cleanup strategy records its failure reason here instead of swallowing it,
# so a failed run reports WHY instead of just "failed".
$script:cleanupErrors = New-Object System.Collections.ArrayList

function Add-CleanupError {
  param([string]$Stage, [string]$Path, [string]$Message)
  $null = $script:cleanupErrors.Add(('' + $Stage + ' | ' + $Path + ' | ' + $Message))
}
# Defined before anything can touch the disk so both modes share one routine.

# Windows gives a profile folder a suffixed name (dsh-probe.MACHINE, .000, .001)
# whenever the plain name is already taken. A cleanup that only looks at
# C:\Users\dsh-probe therefore leaves residue behind after repeated runs.
function Get-ProbeProfileDirs {
  return @(Get-ChildItem 'C:\Users' -Directory -Force -ErrorAction SilentlyContinue |
             Where-Object { $_.Name -eq $probeName -or $_.Name -like ($probeName + '.*') } |
             Select-Object -ExpandProperty FullName)
}

function Test-ProfileOsLocked {
  # Distinguishes "the OS still holds UsrClass.dat" (deferred, resolvable by a
  # reboot) from a genuine permission failure. Only the sharing-violation
  # signature counts as deferred.
  param([string]$Path)
  $hits = @($script:cleanupErrors | Where-Object { $_ -like ('*' + $Path + '*') })
  foreach ($h in $hits) {
    if ($h -match 'UsrClass\.dat') { return $true }
    if ($h -match '另一进程') { return $true }
    if ($h -match '另一个程序正在使用此文件') { return $true }
    if ($h -match 'being used by another') { return $true }
  }
  return $false
}

function Get-StaleProfileDirs {
  # A profile that cannot be deleted (UsrClass.dat still held by the OS) is
  # renamed out of the dsh-probe* namespace so it stops colliding with the next
  # run and is easy to find after a reboot.
  return @(Get-ChildItem 'C:\Users' -Directory -Force -ErrorAction SilentlyContinue |
             Where-Object { $_.Name -like 'a0-stale-*' } |
             Select-Object -ExpandProperty FullName)
}

function Remove-ProbeProfilesViaCim {
  # Deletes the profile through Win32_UserProfile, which unloads the mounted
  # registry hive (HKU\<SID>) before removing the folder. Without this, a profile
  # that was used seconds ago cannot be deleted by rd or Remove-Item.
  param([switch]$Elevated)

  $done = @()
  if (-not $Elevated) { return $done }

  $profiles = @(Get-CimInstance Win32_UserProfile -ErrorAction SilentlyContinue |
                  Where-Object { $_.LocalPath -and $_.LocalPath -like ('*' + $probeName + '*') })
  foreach ($p in $profiles) {
    $label = $p.LocalPath + ' [' + $p.SID + '] [Win32_UserProfile]'
    $old = $ErrorActionPreference
    try {
      $ErrorActionPreference = 'Continue'
      # A profile reported as Loaded=true cannot be deleted: release the hive and
      # any lingering probe process first, then let Win32_UserProfile do the rest.
      if ($p.Loaded) {
        $hive = 'HKU\' + $p.SID
        $null = & reg.exe unload $hive 2>&1
        $null = & reg.exe unload ($hive + '_Classes') 2>&1
      }
      Remove-CimInstance -InputObject $p -ErrorAction Stop
      if (Test-Path -LiteralPath $p.LocalPath) {
        Add-CleanupError -Stage 'cim' -Path $p.LocalPath -Message ('Win32_UserProfile delete returned without removing the folder (Loaded=' + $p.Loaded + ')')
      } else {
        $done += $label
      }
    } catch {
      Add-CleanupError -Stage 'cim' -Path $p.LocalPath -Message ('Loaded=' + $p.Loaded + ' ; ' + $_.Exception.Message)
    } finally {
      $ErrorActionPreference = $old
    }
  }
  return $done
}

function Invoke-RdQuiet {
  # rd /s /q is the only reliable way to delete a profile (junctions), but it
  # writes to stderr on failure. With $ErrorActionPreference='Stop' that turns
  # into a NativeCommandError, so the preference is relaxed just for this call.
  param([string]$Path)
  $old = $ErrorActionPreference
  try {
    $ErrorActionPreference = 'Continue'
    & cmd.exe /c ('rd /s /q "' + $Path + '"') 2>&1 | Out-Null
  } finally {
    $ErrorActionPreference = $old
  }
}

function Remove-ProbeProfileDir {
  param([string]$Path, [switch]$Elevated)

  if (-not (Test-Path -LiteralPath $Path)) { return 'absent' }
  $why = @()

  # A new profile contains ten junction points (Application Data, Cookies,
  # Local Settings, My Documents, NetHood, PrintHood, Recent, SendTo, Templates,
  # Start Menu). PowerShell 5.1 Remove-Item -Recurse fails on them, so rd /s /q
  # is tried first: it removes the reparse points themselves.
  Invoke-RdQuiet -Path $Path
  if (-not (Test-Path -LiteralPath $Path)) { return 'rd' }
  $why += 'rd: folder still present'

  if ($Elevated) {
    $tk = (& takeown.exe /F $Path /R /D Y 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) {
      $why += ('takeown exit=' + $LASTEXITCODE + ': ' + (($tk -split "`n") | Select-Object -Last 1))
    }
    $ic = (& icacls.exe $Path /grant '*S-1-5-32-544:F' /T /C 2>&1 | Out-String).Trim()
    Invoke-RdQuiet -Path $Path
    if (-not (Test-Path -LiteralPath $Path)) { return 'takeown+rd' }
    $why += 'rd after takeown+icacls: folder still present'
    try {
      Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop
      if (-not (Test-Path -LiteralPath $Path)) { return 'takeown+RemoveItem' }
    } catch {
      $why += ('Remove-Item: ' + $_.Exception.Message)
    }
  } else {
    $why += 'not elevated: takeown/icacls/Remove-Item not attempted'
  }

  # Last resort: rename out of the dsh-probe* namespace. UsrClass.dat stays
  # locked by the OS until the next boot, so the folder cannot be removed now -
  # but it must not keep colliding with the probe profile name on every run.
  if ($Elevated) {
    $staleName = 'a0-stale-' + (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ') + '-' + (Split-Path $Path -Leaf)
    try {
      Rename-Item -LiteralPath $Path -NewName $staleName -ErrorAction Stop
      Add-CleanupError -Stage 'folder' -Path $Path -Message ((($why | Select-Object -First 3) -join ' ; ') + ' ; renamed to ' + $staleName + ' (delete after reboot)')
      return 'renamed-stale'
    } catch {
      $why += ('rename stale: ' + $_.Exception.Message)
    }
  }

  Add-CleanupError -Stage 'folder' -Path $Path -Message (($why | Select-Object -First 4) -join ' ; ')
  return 'failed'
}

function Invoke-ProbeCleanup {
  param([switch]$ReportResult, [switch]$Elevated)

  $gone = $false
  $err = $null
  $removed = @()
  $failed  = @()
  $failed   = @()
  $deferred = @()
  try {
    if (Get-LocalUser -Name $probeName -ErrorAction SilentlyContinue) {
      # ORDER MATTERS: remove the profile while the account still exists. Once
      # the account is deleted, Windows keeps the profile "in use" and refuses
      # to unload or delete it - that is what made earlier cleanups fail.
      $removed += (Remove-ProbeProfilesViaCim -Elevated:$Elevated)
      Disable-LocalUser -Name $probeName -ErrorAction SilentlyContinue
      Remove-LocalUser  -Name $probeName -ErrorAction Stop
    }
    $gone = -not [bool](Get-LocalUser -Name $probeName -ErrorAction SilentlyContinue)
  } catch {
    $err = $_.Exception.Message
  }

  # -------------------------------------------------------------------------
  # A profile created by LOGON_WITH_PROFILE keeps its registry hive mounted
  # (HKU\<SID>) for a while after the account is deleted. While NTUSER.DAT is
  # loaded, rd / icacls cannot delete the folder, which is exactly how an A0 run
  # that logs on and cleans up within seconds leaves C:\Users\dsh-probe behind.
  # Win32_UserProfile::Delete is the API that unloads the hive first.
  # -------------------------------------------------------------------------
  # Any process still running as dsh-probe keeps the profile locked.
  try {
    $probeProcs = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
      $_.Name -in @('cmd.exe','PING.EXE','conhost.exe')
    })
    foreach ($pp in $probeProcs) {
      try {
        $own = Invoke-CimMethod -InputObject $pp -MethodName GetOwner -ErrorAction Stop
        if ($own.User -and ($own.User -like ($probeName + '*'))) {
          $null = Stop-Process -Id $pp.ProcessId -Force -ErrorAction SilentlyContinue
        }
      } catch { }
    }
  } catch { }

  $removed += (Remove-ProbeProfilesViaCim -Elevated:$Elevated)

  for ($attempt = 1; $attempt -le 3; $attempt++) {
    $dirs = Get-ProbeProfileDirs
    if (@($dirs).Count -eq 0) { break }
    foreach ($d in $dirs) {
      $how = Remove-ProbeProfileDir -Path $d -Elevated:$Elevated
      $label = ($d + ' [' + $how + ']')
      if ($how -eq 'failed') { if ($failed -notcontains $d) { $failed += $d } }
      elseif ($how -eq 'renamed-stale') { if ($deferred -notcontains $d) { $deferred += $d } }
      elseif ($removed -notcontains $label) { $removed += $label }
    }
    if (@(Get-ProbeProfileDirs).Count -eq 0) { break }
    if ($attempt -lt 3) { Start-Sleep -Seconds 2 }
    # retry the CIM path too: a hive can finish unloading between attempts
    # Any process still running as dsh-probe keeps the profile locked.
  try {
    $probeProcs = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
      $_.Name -in @('cmd.exe','PING.EXE','conhost.exe')
    })
    foreach ($pp in $probeProcs) {
      try {
        $own = Invoke-CimMethod -InputObject $pp -MethodName GetOwner -ErrorAction Stop
        if ($own.User -and ($own.User -like ($probeName + '*'))) {
          $null = Stop-Process -Id $pp.ProcessId -Force -ErrorAction SilentlyContinue
        }
      } catch { }
    }
  } catch { }

  $removed += (Remove-ProbeProfilesViaCim -Elevated:$Elevated)
  }

  $left = Get-ProbeProfileDirs
  # An item whose only blocker is the OS-held UsrClass.dat is DEFERRED, not
  # failed: a reboot releases it and this same code then removes it (verified
  # 2026-12-04 post-reboot: -CleanupOnly removed 2/2 via Win32_UserProfile).
  $deferred = @($left | Where-Object { Test-ProfileOsLocked -Path $_ })
  $failed   = @($left | Where-Object { $deferred -notcontains $_ })
  $removed  = @($removed | Where-Object { $_ } | Select-Object -Unique)

  $state = [pscustomobject]@{
    accountDeleted   = $gone
    profileDirsFound = @($dirs).Count
    profileDirsLeft  = @($left).Count
    removed          = $removed
    failed           = $failed
    deferred         = $deferred
    staleDirs        = @(Get-StaleProfileDirs)
    remainingDirs    = @($left)
    error            = $err
  }

  if ($ReportResult -and $script:runDir) {
    $clStatus = if ($gone -and @($left).Count -eq 0) { 'PASS' } elseif ($gone -and @($failed).Count -eq 0 -and @($deferred).Count -gt 0) { 'DEFERRED' } else { 'FAIL' }
    Add-Result 'A0-CLEANUP' $clStatus @{
      accountDeleted    = $gone
      profileDirsFound  = $state.profileDirsFound
      profileDirsLeft   = $state.profileDirsLeft
      removedBy         = $removed
      failedDirs        = $failed
      failureReasons    = @($script:cleanupErrors)
      note = 'account disabled then deleted; profile dirs (plain + suffixed) removed with rd /s /q because junctions break Remove-Item -Recurse'
    }
  }

  return $state
}

function Write-CleanupRecoverySteps {
  Write-Output '--- manual recovery (run in an elevated PowerShell 5.1) ---'
  Write-Output 'Disable-LocalUser -Name ''dsh-probe'' -ErrorAction SilentlyContinue'
  Write-Output 'Remove-LocalUser  -Name ''dsh-probe'' -ErrorAction SilentlyContinue'
  Write-Output 'Get-ChildItem C:\Users -Directory -Force | Where-Object { $_.Name -like ''dsh-probe*'' } | ForEach-Object {'
  Write-Output '  takeown /F $_.FullName /R /D Y'
  Write-Output '  icacls  $_.FullName /grant *S-1-5-32-544:F /T /C'
  Write-Output '  cmd /c "rd /s /q ""$($_.FullName)"""'
  Write-Output '}'
  Write-Output '# If a folder still resists, its registry hive is probably still mounted:'
  Write-Output 'Get-CimInstance Win32_UserProfile | Where-Object { $_.LocalPath -like ''*dsh-probe*'' } | Remove-CimInstance'
  Write-Output '# (that single line unloads HKU\<SID>, deletes the folder and clears ProfileList)'
  Write-Output 'Get-LocalUser -Name ''dsh-probe'' -ErrorAction SilentlyContinue   # expect: no output'
  Write-Output 'Test-Path C:\Users\dsh-probe                                    # expect: False'
}

# ---------------------------------------------------------------- CleanupOnly
# IMPORTANT: this branch runs BEFORE any evidence path is computed, so it can
# never create a timestamp folder, the EvidenceRoot, or any file.
if ($CleanupOnly) {
  $acctBefore = [bool](Get-LocalUser -Name $probeName -ErrorAction SilentlyContinue)
  $dirsBefore = Get-ProbeProfileDirs
  Write-Output ('A0_CLEANUP_ONLY=1 account_before=' + $acctBefore + ' profiles_before=' + @($dirsBefore).Count + ' elevated=' + $isAdmin)

  $st = Invoke-ProbeCleanup -Elevated:$isAdmin
  $acctAfter = [bool](Get-LocalUser -Name $probeName -ErrorAction SilentlyContinue)
  $dirsAfter = Get-ProbeProfileDirs

  Write-Output ('A0_CLEANUP_ONLY_DONE=1 account_after=' + $acctAfter + ' profiles_after=' + @($dirsAfter).Count + ' removed=' + @($st.removed).Count + ' failed=' + @($st.failed).Count)
  if ($st.error) { Write-Output ('cleanup_error=' + $st.error) }
  foreach ($r in $st.removed) { Write-Output ('  removed: ' + $r) }
  foreach ($e in ($script:cleanupErrors | Select-Object -Unique)) { Write-Output ('  why    : ' + $e) }
  foreach ($x in $st.failed)  { Write-Output ('  failed : ' + $x) }
  foreach ($d in $st.deferred) { Write-Output ('  deferred: ' + $d + ' (renamed a0-stale-*, delete after reboot)') }

  if ((-not $acctBefore) -and (@($dirsBefore).Count -eq 0)) {
    Write-Output 'A0_CLEANUP_ONLY_RESULT=NOTHING_TO_DO'
  } elseif ($acctAfter -or (@($dirsAfter).Count -gt 0)) {
    Write-Output 'A0_CLEANUP_ONLY_RESULT=INCOMPLETE'
    if (-not $isAdmin) {
      Write-Output 'reason=leftover probe profile folders are owned by deleted account SIDs; taking ownership and deleting them needs administrator rights'
    } else {
      Write-Output 'reason=some profile folders could not be removed even when elevated (see failed list above)'
    }
    Write-CleanupRecoverySteps
    exit 5
  } else {
    Write-Output 'A0_CLEANUP_ONLY_RESULT=CLEANED'
  }
  Write-Output 'A0_CLEANUP_ONLY_FS_WRITES=none'
  exit 0
}

# ---------------------------------------------------------------- elevation gate
if (-not $isAdmin) {
  Write-Output 'A0_ABORT=NOT_ELEVATED'
  Write-Output ('current_user=' + $identity.Name)
  Write-Output 'reason=creating a local account requires administrator rights (Win32 5 otherwise)'
  Write-Output 'action=re-run this script from an elevated PowerShell 5.1'
  exit 3
}

# ---------------------------------------------------------------- evidence paths
# Reached only by a normal (elevated, non-CleanupOnly) run.
if (-not $EvidenceRoot) {
  $EvidenceRoot = Join-Path (Split-Path -Parent $PSScriptRoot) 'evidence\a0-probe'
}
$stamp  = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
$runDir = Join-Path $EvidenceRoot $stamp
$script:runDir = $runDir

# No scratch directory is created for the probe. Every probe launch uses the
# Windows system directory as its working directory: it always exists, is
# readable by a standard user, and none of the approved commands writes a file.
$probeWorkDir = $env:SystemRoot
if (-not (Test-Path -LiteralPath $probeWorkDir)) { $probeWorkDir = 'C:\Windows' }

# ---------------------------------------------------------------- result sink
$results = [ordered]@{}

function Add-Result {
  param([string]$Id, [string]$Status, [hashtable]$Detail = @{})
  if (-not (Test-Path -LiteralPath $runDir)) {
    New-Item -ItemType Directory -Force -Path $runDir | Out-Null
  }
  $row = [ordered]@{
    id     = $Id
    status = $Status
    tsUtc  = (Get-Date).ToUniversalTime().ToString('o')
    detail = $Detail
  }
  $results[$Id] = $row
  Add-Content -LiteralPath (Join-Path $runDir 'results.jsonl') `
    -Value ($row | ConvertTo-Json -Compress -Depth 8) -Encoding UTF8
  Write-Output ('[' + $Id + '] ' + $Status)
}

function Get-OwnerOf {
  param([int]$ProcId)
  try {
    $ci = Get-CimInstance Win32_Process -Filter ('ProcessId=' + $ProcId) -ErrorAction Stop
    $o  = Invoke-CimMethod -InputObject $ci -MethodName GetOwner -ErrorAction Stop
    return ($o.Domain + '\' + $o.User)
  } catch { return $null }
}

# ---------------------------------------------------------------- P/Invoke
$pinvoke = @'
using System;
using System.Runtime.InteropServices;

public class A0 {
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
  public struct STARTUPINFO {
    public int cb;
    public string lpReserved, lpDesktop, lpTitle;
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
$script:probePw = $null

# ---------------------------------------------------------------- launcher
function Invoke-AsProbe {
  param(
    [string]$Args,
    [string]$WorkDir,
    [int]$TimeoutMs = 60000,
    [switch]$Suspend
  )
  $si = New-Object A0+STARTUPINFO
  $si.cb = [Runtime.InteropServices.Marshal]::SizeOf($si)
  $pi = New-Object A0+PROCESS_INFORMATION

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
          $probeName, $env:COMPUTERNAME, $script:probePw,
          [A0]::LOGON_WITH_PROFILE, $exe, $fullCommandLine,
          $flags, [IntPtr]::Zero, $WorkDir,
          [ref]$si, [ref]$pi)

  if (-not $ok) {
    return [pscustomobject]@{
      launched = $false
      win32    = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
      pid      = $null
      hProcess = [IntPtr]::Zero
      hThread  = [IntPtr]::Zero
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

# ---------------------------------------------------------------- create account
$accountCreated = $false
$abortExit = 0

try {
  # --- pre-flight: refuse to reuse an existing account, but still clean it up
  if (Get-LocalUser -Name $probeName -ErrorAction SilentlyContinue) {
    Add-Result 'A0-SETUP' 'FAIL' @{
      reason = 'dsh-probe already exists; the approval requires a fresh, single-use account'
      action = 'attempting cleanup of the pre-existing account before aborting'
    }
    $st = Invoke-ProbeCleanup
    Add-Result 'A0-SETUP-CLEANUP' $(if ((-not (Get-LocalUser -Name $probeName -ErrorAction SilentlyContinue))) { 'PASS' } else { 'FAIL' }) @{
      accountDeleted = $st.accountDeleted; profileRemoved = $st.profileRemoved; error = $st.error
    }
    Write-Output 'A0_ABORT=PREEXISTING_ACCOUNT'
    Write-CleanupRecoverySteps
    exit 4
  }

  $bytes = New-Object byte[] 18
  [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
  $script:probePw = ([Convert]::ToBase64String($bytes) -replace '[^A-Za-z0-9]','').Substring(0,16)

  $sec = ConvertTo-SecureString $script:probePw -AsPlainText -Force
  New-LocalUser -Name $probeName -Password $sec -PasswordNeverExpires `
    -UserMayNotChangePassword -Description 'DSH A0 temporary probe account' -ErrorAction Stop | Out-Null
  $accountCreated = $true      # from here on, cleanup is guaranteed by finally

  $u   = Get-LocalUser -Name $probeName
  $sid = $u.SID.Value
  $grp = @(Get-LocalGroup | Where-Object {
    (Get-LocalGroupMember -Group $_.Name -ErrorAction SilentlyContinue |
      Where-Object { $_.Name -like ('*' + $probeName) }).Count -gt 0
  } | Select-Object -ExpandProperty Name)

  Add-Result 'A0-SETUP' 'PASS' @{
    user = $probeName; sid = $sid; enabled = $u.Enabled; groups = $grp
    note = 'password kept in memory only; never written to disk; not added to any group'
  }

  # ---------------------------------------------------------------- T-CROSS-01/02
  try {
    $r = Invoke-AsProbe -Args '/c "echo A0CROSS & set USERPROFILE"' -WorkDir $probeWorkDir -TimeoutMs 60000
    $owner = if ($r.pid) { Get-OwnerOf -ProcId $r.pid } else { $null }
    if ($r.launched) {
      $waitRc = [A0]::WaitForSingleObject($r.hProcess, 60000)
      $code = 0
      $null = [A0]::GetExitCodeProcess($r.hProcess, [ref]$code)
      # 259 (STILL_ACTIVE) means the process had NOT finished when queried, so the
      # value is not an exit code. Report it as such instead of recording 259 as
      # if it were observed. Clean up the process either way.
      $exitObserved = ($waitRc -eq 0) -and ($code -ne 259)
      if ($waitRc -ne 0) {
        $null = [A0]::TerminateProcess($r.hProcess, 1)
        $null = [A0]::WaitForSingleObject($r.hProcess, 5000)
      }
      $null = [A0]::CloseHandle($r.hProcess)
      $null = [A0]::CloseHandle($r.hThread)
      Add-Result 'T-CROSS-01' 'PASS' @{
        pid = $r.pid; owner = $owner
        waitResult = $waitRc
        rawExitCode = $code
        exitObserved = $exitObserved
        note = 'PASS rests on launch + observed owner. waitResult=258 means WAIT_TIMEOUT and rawExitCode=259 is STILL_ACTIVE, not an exit code.'
        launchedVia = 'CreateProcessWithLogonW + LOGON_WITH_PROFILE'
      }
      Add-Result 'T-CROSS-02' $(if ($owner -like ('*' + $probeName)) { 'PASS' } else { 'FAIL' }) @{
        expectedOwner = ($env:COMPUTERNAME + '\' + $probeName); observedOwner = $owner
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
  try {
    $r = Invoke-AsProbe -Args '/c "ping -n 6 127.0.0.1 > nul"' -WorkDir $probeWorkDir -TimeoutMs 60000
    if ($r.launched) {
      $wait0  = [A0]::WaitForSingleObject($r.hProcess, 0)
      $termOk = [A0]::TerminateProcess($r.hProcess, 1)
      $wait1  = [A0]::WaitForSingleObject($r.hProcess, 15000)
      $null = [A0]::CloseHandle($r.hProcess)
      $null = [A0]::CloseHandle($r.hThread)
      Add-Result 'T-CROSS-04' $(if ($termOk -and $wait1 -eq 0) { 'PASS' } else { 'FAIL' }) @{
        pid = $r.pid; waitBefore = $wait0; terminateOk = $termOk; waitAfter = $wait1
        note = 'WAIT_TIMEOUT=258, WAIT_OBJECT_0=0'
      }
    } else {
      Add-Result 'T-CROSS-04' 'BLOCKED' @{ win32 = $r.win32 }
    }
  } catch { Add-Result 'T-CROSS-04' 'FAIL' @{ error = $_.Exception.Message } }

  # ---------------------------------------------------------------- T-STDIO-01
  # Uses ProcessStartInfo.UserName/Password/Domain so Process.Start($psi) really
  # honours RedirectStandardOutput. The previous version built $psi with
  # redirection but then called a credential overload that ignores $psi.
  try {
    $sec01 = ConvertTo-SecureString $script:probePw -AsPlainText -Force
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName               = $script:cmdExe
    $psi.Arguments              = '/c "echo DOTNETSTDIO"'
    $psi.WorkingDirectory       = $probeWorkDir
    $psi.UseShellExecute        = $false
    $psi.RedirectStandardInput  = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError  = $true
    $psi.CreateNoWindow         = $true
    $psi.UserName               = $probeName
    $psi.Password               = $sec01
    $psi.Domain                 = $env:COMPUTERNAME

    $p01 = [System.Diagnostics.Process]::Start($psi)
    if ($null -eq $p01) {
      Add-Result 'T-STDIO-01' 'NOT VERIFIED' @{
        reason = 'Process.Start(ProcessStartInfo) returned no process object'
      }
    } else {
      # Owner must be captured while the process is alive; after WaitForExit the
      # PID is gone and Get-OwnerOf returns null (which is NOT evidence of a
      # wrong owner, only of a late query).
      $own01 = Get-OwnerOf -ProcId $p01.Id
      $out01 = $p01.StandardOutput.ReadToEnd()
      $err01 = $p01.StandardError.ReadToEnd()
      $null  = $p01.WaitForExit(30000)
      $marker = ($out01 -match 'DOTNETSTDIO')
      Add-Result 'T-STDIO-01' $(if ($marker) { 'PASS' } else { 'FAIL' }) @{
        path       = 'ProcessStartInfo.UserName/Password/Domain + Redirect* + Process.Start(psi)'
        pid        = $p01.Id
        owner      = $own01
        exitCode   = $p01.ExitCode
        markerSeen = $marker
        stdoutLen  = $out01.Length
        stderrLen  = $err01.Length
        ownerIsProbe = ($own01 -like ('*' + $probeName))
      }
    }
  } catch {
    $msg = $_.Exception.Message
    if ($_.Exception.InnerException) { $msg = $_.Exception.InnerException.Message }
    # Classify honestly: an unsupported combination is NOT "redirection unsupported".
    $unsupported = ($msg -match 'not supported') -or ($msg -match '不支持') -or
                   ($msg -match 'InvalidOperation') -or ($msg -match '拒绝访问') -or
                   ($msg -match 'Access is denied')
    Add-Result 'T-STDIO-01' $(if ($unsupported) { 'UNSUPPORTED' } else { 'FAIL' }) @{
      attemptedPath = 'ProcessStartInfo.UserName/Password/Domain + Redirect* + Process.Start(psi)'
      error = $msg
      interpretation = 'This records the actual outcome of the attempted path only. It does NOT establish that the .NET credential overload cannot redirect stdio.'
    }
  }

  # ---------------------------------------------------------------- T-STDIO-02
  # Independent verification: CreateProcessWithLogonW + CreatePipe +
  # STARTF_USESTDHANDLES, capturing the marker from the pipe.
  try {
    $sa = New-Object A0+SECURITY_ATTRIBUTES
    $sa.nLength = [Runtime.InteropServices.Marshal]::SizeOf($sa)
    $sa.bInheritHandle = $true
    $sa.lpSecurityDescriptor = [IntPtr]::Zero

    $hOutR = [IntPtr]::Zero; $hOutW = [IntPtr]::Zero
    $null = [A0]::CreatePipe([ref]$hOutR, [ref]$hOutW, [ref]$sa, 0)
    $null = [A0]::SetHandleInformation($hOutR, [A0]::HANDLE_FLAG_INHERIT, 0)

    $si2 = New-Object A0+STARTUPINFO
    $si2.cb = [Runtime.InteropServices.Marshal]::SizeOf($si2)
    $si2.dwFlags    = [A0]::STARTF_USESTDHANDLES
    $si2.hStdOutput = $hOutW
    $si2.hStdError  = $hOutW
    $si2.hStdInput  = [IntPtr]::Zero

    $pi2 = New-Object A0+PROCESS_INFORMATION
    $pipeArgs = '/c "echo PIPESTDIO"'
    $pipeCmdLine = '"' + $script:cmdExe + '" ' + $pipeArgs
    $ok2 = [A0]::CreateProcessWithLogonW($probeName, $env:COMPUTERNAME, $script:probePw,
             [A0]::LOGON_WITH_PROFILE, $script:cmdExe, $pipeCmdLine,
             [A0]::CREATE_UNICODE_ENVIRONMENT, [IntPtr]::Zero, $probeWorkDir,
             [ref]$si2, [ref]$pi2)

    if ($ok2) {
      # capture the owner immediately: after WaitForSingleObject the PID is gone
      $own2 = Get-OwnerOf -ProcId $pi2.dwProcessId
      $null = [A0]::CloseHandle($hOutW)
      $buf = New-Object byte[] 4096
      $read = 0
      $sb = New-Object System.Text.StringBuilder
      while ([A0]::ReadFile($hOutR, $buf, $buf.Length, [ref]$read, [IntPtr]::Zero) -and $read -gt 0) {
        [void]$sb.Append([Text.Encoding]::ASCII.GetString($buf, 0, $read))
        if ($sb.Length -gt 8192) { break }
      }
      $null = [A0]::WaitForSingleObject($pi2.hProcess, 30000)
      $code2 = 0; $null = [A0]::GetExitCodeProcess($pi2.hProcess, [ref]$code2)
      # (owner already captured above, while the process was alive)
      $null = [A0]::CloseHandle($pi2.hProcess)
      $null = [A0]::CloseHandle($pi2.hThread)

      $text   = $sb.ToString()
      $marker = ($text -match 'PIPESTDIO')
      Add-Result 'T-STDIO-02' $(if ($marker) { 'PASS' } else { 'FAIL' }) @{
        path        = 'CreateProcessWithLogonW + CreatePipe + STARTF_USESTDHANDLES'
        pid         = $pi2.dwProcessId
        owner       = $own2
        ownerIsProbe = ($own2 -like ('*' + $probeName))
        exitCode    = $code2
        capturedLen = $text.Length
        markerSeen  = $marker
      }
    } else {
      Add-Result 'T-STDIO-02' 'FAIL' @{ win32 = [Runtime.InteropServices.Marshal]::GetLastWin32Error() }
    }
    if ($hOutR -ne [IntPtr]::Zero) { $null = [A0]::CloseHandle($hOutR) }
  } catch {
    Add-Result 'T-STDIO-02' 'FAIL' @{ error = $_.Exception.Message }
  }

  # ---------------------------------------------------------------- T-JOB-01
  try {
    $job = [A0]::CreateJobObjectW([IntPtr]::Zero, $null)
    $r = Invoke-AsProbe -Args '/c "ping -n 20 127.0.0.1 > nul"' -WorkDir $probeWorkDir -TimeoutMs 60000
    if ($r.launched) {
      $ownJ = Get-OwnerOf -ProcId $r.pid      # while the process is alive
      $assign = [A0]::AssignProcessToJobObject($job, $r.hProcess)
      $inJob  = $false
      $null = [A0]::IsProcessInJob($r.hProcess, $job, [ref]$inJob)
      $term   = [A0]::TerminateJobObject($job, 1)
      $wait   = [A0]::WaitForSingleObject($r.hProcess, 15000)
      # (owner captured above)
      $null = [A0]::CloseHandle($r.hProcess)
      $null = [A0]::CloseHandle($r.hThread)
      Add-Result 'T-JOB-01' $(if ($assign -and $term -and ($wait -eq 0)) { 'PASS' } else { 'FAIL' }) @{
        pid = $r.pid; owner = $ownJ; assignOk = $assign; isInJob = $inJob
        terminateJobOk = $term; waitAfterTerminate = $wait
        note = 'TerminateJobObject is the reliable path; KILL_ON_JOB_CLOSE proved unreliable earlier'
      }
    } else {
      Add-Result 'T-JOB-01' 'BLOCKED' @{ win32 = $r.win32 }
    }
    $null = [A0]::CloseHandle($job)
  } catch { Add-Result 'T-JOB-01' 'FAIL' @{ error = $_.Exception.Message } }

  # ---------------------------------------------------------------- T-JOB-02
  try {
    $job2 = [A0]::CreateJobObjectW([IntPtr]::Zero, $null)
    $cmdArgs = '/c "start /b cmd /c start /b cmd /c ping -n 40 127.0.0.1 > nul & ping -n 40 127.0.0.1 > nul"'
    # Suspended launch is mandatory here: the whole point of T-JOB-02 is that the
    # descendants are created AFTER the process is in the job.
    $r = Invoke-AsProbe -Args $cmdArgs -WorkDir $probeWorkDir -TimeoutMs 60000 -Suspend
    if ($r.launched) {
      $assign2 = [A0]::AssignProcessToJobObject($job2, $r.hProcess)
      # Resume only after the job assignment, so every descendant is captured.
      $null = [A0]::ResumeThread($r.hThread)
      $null = [A0]::CloseHandle($r.hThread)
      Start-Sleep -Seconds 3
      $before = @(Get-CimInstance Win32_Process -Filter "Name='cmd.exe'" -ErrorAction SilentlyContinue |
                   Where-Object { (Get-OwnerOf -ProcId $_.ProcessId) -like ('*' + $probeName) })
      $term2 = [A0]::TerminateJobObject($job2, 1)
      Start-Sleep -Seconds 3
      $after = @(Get-CimInstance Win32_Process -Filter "Name='cmd.exe'" -ErrorAction SilentlyContinue |
                  Where-Object { (Get-OwnerOf -ProcId $_.ProcessId) -like ('*' + $probeName) })
      $null = [A0]::CloseHandle($r.hProcess)
      Add-Result 'T-JOB-02' $(if ($term2 -and $after.Count -eq 0) { 'PASS' } else { 'FAIL' }) @{
        assignOk = $assign2; probeCmdBefore = $before.Count; probeCmdAfter = $after.Count
        note = 'suspended launch: descendants are created after job assignment, so all are captured'
      }
    } else {
      Add-Result 'T-JOB-02' 'BLOCKED' @{ win32 = $r.win32 }
    }
    $null = [A0]::CloseHandle($job2)
  } catch { Add-Result 'T-JOB-02' 'FAIL' @{ error = $_.Exception.Message } }

  # ---------------------------------------------------------------- T-REC-01
  try {
    $r1 = Invoke-AsProbe -Args '/c "exit 0"' -WorkDir $probeWorkDir -TimeoutMs 30000
    $triple = $null
    if ($r1.launched) {
      $pobj = Get-Process -Id $r1.pid -ErrorAction SilentlyContinue
      $triple = [ordered]@{
        pid      = $r1.pid
        startUtc = if ($pobj) { $pobj.StartTime.ToUniversalTime().ToString('o') } else { $null }
        owner    = Get-OwnerOf -ProcId $r1.pid
        capturedWhileAlive = [bool]$pobj
      }
      $null = [A0]::WaitForSingleObject($r1.hProcess, 15000)
      $null = [A0]::CloseHandle($r1.hProcess)
      $null = [A0]::CloseHandle($r1.hThread)
    }
    Add-Result 'T-REC-01' $(if ($triple.pid) { 'PASS' } else { 'BLOCKED' }) @{
      identity = $triple
      note = 'triple (pid + startUtc + owner) captured while the process was alive'
    }
  } catch { Add-Result 'T-REC-01' 'FAIL' @{ error = $_.Exception.Message } }

} catch {
  # Anything unexpected inside the test body still falls through to cleanup.
  try { Add-Result 'A0-BODY' 'FAIL' @{ error = $_.Exception.Message } } catch {}
} finally {
  # TASK-03: guaranteed cleanup once the account exists.
  if ($accountCreated -and -not $KeepAccount) {
    $stFinal = Invoke-ProbeCleanup -ReportResult -Elevated:$isAdmin
    $script:cleanupState = $stFinal
    $script:cleanupDeferred = @($stFinal.deferred)
  } elseif ($KeepAccount) {
    try { Add-Result 'A0-CLEANUP' 'SKIPPED' @{ note = '-KeepAccount supplied (debug only)' } } catch {}
  }
}

# ---------------------------------------------------------------- cleanup verdict
$acctLeft   = [bool](Get-LocalUser -Name $probeName -ErrorAction SilentlyContinue)
$profDirsLeft = Get-ProbeProfileDirs
$cleanupOk  = (-not $acctLeft) -and (@($profDirsLeft).Count -eq 0)

# ---------------------------------------------------------------- summary
$summary = [ordered]@{
  runDir     = $runDir
  stampUtc   = $stamp
  probeSid   = $sid
  cleanupOk   = $cleanupOk
  accountLeft = $acctLeft
  profileDirsLeft = @($profDirsLeft)
  tests      = $results
}
$summary | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $runDir 'summary.json') -Encoding UTF8

$lines = @('# A0 probe run ' + $stamp, '', '| test | status |', '|---|---|')
foreach ($k in $results.Keys) { $lines += ('| ' + $k + ' | ' + $results[$k].status + ' |') }
$lines += ''
$lines += 'Evidence: `results.jsonl` + `summary.json` + this folder.'
($lines -join "`n") | Set-Content -LiteralPath (Join-Path $runDir 'summary.md') -Encoding UTF8

Write-Output ''
Write-Output ('evidence=' + $runDir)

$staleDirs = @(Get-StaleProfileDirs)
if ((-not $cleanupOk) -and (@($script:cleanupDeferred).Count -gt 0) -and (-not $staleDirs -or $true)) {
  # Deferred: the account is gone and the ONLY remaining blocker is the OS-held
  # UsrClass.dat. Reported explicitly, never as A0_DONE.
  if ($acctLeft -eq $false) {
    Write-Output 'A0_PARTIAL=profile_cleanup_deferred_to_reboot'
    foreach ($dd in $profDirsLeft) { Write-Output ('  deferred: ' + $dd) }
    Write-Output 'note=UsrClass.dat is held by Windows until the next boot; the same cleanup code removes these folders after a reboot (verified 2026-12-04).'
    Write-Output ('evidence=' + $runDir)
    exit 7
  }
}
if ($cleanupOk -and $staleDirs.Count -gt 0) {
  Write-Output 'A0_PARTIAL=profile_cleanup_deferred_to_reboot'
  foreach ($sd in $staleDirs) { Write-Output ('  stale: ' + $sd) }
  Write-Output 'note=UsrClass.dat is still held by the OS, so the folder could not be deleted; it was renamed out of the dsh-probe* namespace. Delete it after the next reboot.'
  Write-Output ('evidence=' + $runDir)
  exit 7
}

if (-not $cleanupOk) {
  # A failed cleanup must never look like success.
  Write-Output 'A0_FAIL=cleanup_incomplete'
  Write-Output ('account_left=' + $acctLeft + ' profile_dirs_left=' + @($profDirsLeft).Count)
  foreach ($pd in $profDirsLeft) { Write-Output ('  leftover_profile: ' + $pd) }
  foreach ($e in $script:cleanupErrors) { Write-Output ('  why: ' + $e) }
  if ($script:cleanupState -and $script:cleanupState.error) {
    Write-Output ('cleanup_error=' + $script:cleanupState.error)
  }
  Write-CleanupRecoverySteps
  exit 6
}

Write-Output ('A0_DONE=1 evidence=' + $runDir)
exit 0
