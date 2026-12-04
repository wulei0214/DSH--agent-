#requires -Version 5.1
<#
.SYNOPSIS
  RUNTIME-49 watchdog support library: Job Object P/Invoke, shared state protocol,
  atomic state writes and PID-triple capture.

.DESCRIPTION
  Dot-source this file. It provides:
    - WD (P/Invoke class): CreateJobObjectW / AssignProcessToJobObject /
      TerminateJobObject / QueryInformationJobObject / OpenProcess / OpenThread /
      ResumeThread / CreateProcessW (suspended launch)
    - New-WdState / Read-WdState / Write-WdState / Add-WdEvent (state machine IO)
    - Get-WdJobPidList (authoritative job membership)
    - Get-WdProcessTriple (pid + startUtc + owner captured while alive)
    - Test-WdPidAlive

  The state file is the ONLY channel between Main and Watchdog. It is written with
  the replace-file dance (write .tmp then Move-Item -Force) so a reader never sees
  a half-written document.
#>

$ErrorActionPreference = 'Stop'

$pinvoke = @'
using System;
using System.Runtime.InteropServices;

public class WD {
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
  public struct JOBOBJECT_BASIC_PROCESS_ID_LIST {
    public uint NumberOfAssignedProcesses;
    public uint NumberOfProcessIdsInList;
    public IntPtr ProcessIdList;
  }

  [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
  public static extern IntPtr CreateJobObjectW(IntPtr attrs, string name);

  [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
  public static extern IntPtr OpenJobObjectW(uint access, bool inherit, string name);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool AssignProcessToJobObject(IntPtr job, IntPtr proc);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool TerminateJobObject(IntPtr job, uint exitCode);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool QueryInformationJobObject(IntPtr job, int infoClass,
    IntPtr info, int infoLength, out int returnLength);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern IntPtr OpenProcess(uint access, bool inherit, int pid);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern IntPtr OpenThread(uint access, bool inherit, int tid);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern uint ResumeThread(IntPtr hThread);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool CloseHandle(IntPtr h);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern uint WaitForSingleObject(IntPtr h, uint ms);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool GetExitCodeProcess(IntPtr h, out uint code);

  [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
  public static extern bool CreateProcessW(string app, string cmd, IntPtr pa, IntPtr ta,
    bool inherit, uint flags, IntPtr env, string cwd, ref STARTUPINFO si, out PROCESS_INFORMATION pi);

  public const uint CREATE_SUSPENDED = 0x00000004;
  public const uint CREATE_NO_WINDOW = 0x08000000;
  public const uint PROCESS_ALL_ACCESS = 0x1F0FFF;
  public const uint PROCESS_SET_QUOTA = 0x0100;
  public const uint PROCESS_TERMINATE = 0x0001;
  public const uint PROCESS_QUERY_LIMITED_INFORMATION = 0x1000;
  public const uint THREAD_SUSPEND_RESUME = 0x0002;
  public const int  JobObjectBasicProcessIdList = 3;
  public const uint JOB_OBJECT_ALL_ACCESS = 0x1F001F;
}
'@

if (-not ('WD' -as [type])) {
  Add-Type -TypeDefinition $pinvoke -ErrorAction Stop
}

# ---------------------------------------------------------------- state protocol
function New-WdState {
  param(
    [string]$StateFile,
    [string]$JobId,
    [double]$LeaseSeconds = 3
  )
  $now = (Get-Date).ToUniversalTime().ToString('o')
  $state = [ordered]@{
    schema         = 1
    jobId          = $JobId
    stage          = 'CREATED'
    leaseSeconds   = $LeaseSeconds
    createdUtc     = $now
    heartbeatUtc   = $now
    mainPid        = $null
    mainStartUtc   = $null
    watchdogPid    = $null
    watchdogStartUtc = $null
    workers        = @()
    events         = @()
    reclaim        = $null
    result         = $null
    failure        = $null
  }
  Write-WdState -StateFile $StateFile -State $state
  return $state
}

function Read-WdState {
  param([string]$StateFile)
  $raw = Get-Content -LiteralPath $StateFile -Raw -ErrorAction Stop
  return ($raw | ConvertFrom-Json)
}

function Write-WdState {
  param([string]$StateFile, $State)

  $dir = Split-Path -Parent $StateFile
  if ($dir -and -not (Test-Path -LiteralPath $dir)) {
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
  }
  $tmp = $StateFile + '.tmp'
  $json = $State | ConvertTo-Json -Depth 12
  [IO.File]::WriteAllText($tmp, $json, (New-Object System.Text.UTF8Encoding($false)))
  Move-Item -LiteralPath $tmp -Destination $StateFile -Force
}

function Add-WdEvent {
  param(
    [string]$StateFile,
    [string]$Actor,
    [string]$Kind,
    [string]$Detail = ''
  )
  for ($i = 0; $i -lt 40; $i++) {
    try {
      $state = Read-WdState -StateFile $StateFile
      $events = @($state.events)
      $events += [pscustomobject]@{
        t      = (Get-Date).ToUniversalTime().ToString('o')
        actor  = $Actor
        kind   = $Kind
        detail = $Detail
      }
      $state.events = $events
      Write-WdState -StateFile $StateFile -State $state
      return
    } catch {
      Start-Sleep -Milliseconds 50
    }
  }
  throw 'Add-WdEvent: state file stayed locked for too long'
}

function Set-WdStage {
  param([string]$StateFile, [string]$Stage, [hashtable]$Fields = @{})
  for ($i = 0; $i -lt 40; $i++) {
    try {
      $state = Read-WdState -StateFile $StateFile
      $state.stage = $Stage
      foreach ($k in $Fields.Keys) {
        if ($state.PSObject.Properties[$k]) { $state.$k = $Fields[$k] }
        else { $state | Add-Member -NotePropertyName $k -NotePropertyValue $Fields[$k] -Force }
      }
      Write-WdState -StateFile $StateFile -State $state
      return $state
    } catch {
      Start-Sleep -Milliseconds 50
    }
  }
  throw ('Set-WdStage: could not update state to ' + $Stage)
}

function Update-WdHeartbeat {
  param([string]$StateFile)
  for ($i = 0; $i -lt 20; $i++) {
    try {
      $state = Read-WdState -StateFile $StateFile
      $state.heartbeatUtc = (Get-Date).ToUniversalTime().ToString('o')
      Write-WdState -StateFile $StateFile -State $state
      return $true
    } catch {
      Start-Sleep -Milliseconds 25
    }
  }
  return $false
}

# ---------------------------------------------------------------- process helpers
function Get-WdOwnerOf {
  param([int]$ProcId)
  try {
    $ci = Get-CimInstance Win32_Process -Filter ('ProcessId=' + $ProcId) -ErrorAction Stop
    $o  = Invoke-CimMethod -InputObject $ci -MethodName GetOwner -ErrorAction Stop
    return ($o.Domain + '\' + $o.User)
  } catch { return $null }
}

function Get-WdProcessTriple {
  # pid + start time + owner, captured while the process is still alive.
  param([int]$ProcId)
  $p = Get-Process -Id $ProcId -ErrorAction SilentlyContinue
  return [pscustomobject]@{
    pid              = $ProcId
    startUtc         = if ($p) { $p.StartTime.ToUniversalTime().ToString('o') } else { $null }
    owner            = Get-WdOwnerOf -ProcId $ProcId
    capturedWhileAlive = [bool]$p
  }
}

function Test-WdPidAlive {
  param([int]$ProcId)
  return [bool](Get-Process -Id $ProcId -ErrorAction SilentlyContinue)
}

function Get-WdJobPidList {
  param([IntPtr]$Job)
  if ($Job -eq [IntPtr]::Zero) {
    return [pscustomobject]@{ ok = $false; pids = @(); error = 'null job handle' }
  }
  $slots = 4096
  $size  = 8 + ($slots * [IntPtr]::Size)
  $buf   = [Runtime.InteropServices.Marshal]::AllocHGlobal($size)
  try {
    [Runtime.InteropServices.Marshal]::WriteInt32($buf, 0, $slots)
    [Runtime.InteropServices.Marshal]::WriteInt32($buf, 4, 0)
    $ret = 0
    $ok = [WD]::QueryInformationJobObject($Job, [WD]::JobObjectBasicProcessIdList, $buf, $size, [ref]$ret)
    if (-not $ok) {
      return [pscustomobject]@{
        ok = $false; pids = @()
        error = ('QueryInformationJobObject failed, win32=' + [Runtime.InteropServices.Marshal]::GetLastWin32Error())
      }
    }
    $count = [Runtime.InteropServices.Marshal]::ReadInt32($buf, 4)
    $ptrSize = [IntPtr]::Size
    $offset = 8
    $pids = @()
    for ($i = 0; $i -lt $count; $i++) {
      $v = if ($ptrSize -eq 8) {
        [Runtime.InteropServices.Marshal]::ReadInt64($buf, $offset)
      } else {
        [Runtime.InteropServices.Marshal]::ReadInt32($buf, $offset)
      }
      $pids += [int]$v
      $offset += $ptrSize
    }
    return [pscustomobject]@{ ok = $true; pids = $pids; error = $null }
  } finally {
    [Runtime.InteropServices.Marshal]::FreeHGlobal($buf)
  }
}

function Start-WdSuspendedProcess {
  # Launch a process suspended so a job assignment can happen before it spawns
  # any child. Returns pid/tid plus the raw handles (caller must close them).
  param([string]$CommandLine, [string]$WorkDir)

  $si = New-Object WD+STARTUPINFO
  $si.cb = [Runtime.InteropServices.Marshal]::SizeOf($si)
  $pi = New-Object WD+PROCESS_INFORMATION
  $exe = $env:ComSpec
  $full = '"' + $exe + '" ' + $CommandLine

  $ok = [WD]::CreateProcessW($exe, $full, [IntPtr]::Zero, [IntPtr]::Zero, $false,
          ([WD]::CREATE_SUSPENDED -bor [WD]::CREATE_NO_WINDOW), [IntPtr]::Zero, $WorkDir,
          [ref]$si, [ref]$pi)
  if (-not $ok) {
    return [pscustomobject]@{
      launched = $false
      win32 = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
      pid = $null; tid = $null; hProcess = [IntPtr]::Zero; hThread = [IntPtr]::Zero
    }
  }
  return [pscustomobject]@{
    launched = $true; win32 = 0
    pid = $pi.dwProcessId; tid = $pi.dwThreadId
    hProcess = $pi.hProcess; hThread = $pi.hThread
  }
}

function Update-WdStateFields {
  # Patch fields WITHOUT touching `stage`: a late writer must never roll the
  # state machine backwards (that race reset RUNNING to CREATED).
  param([string]$StateFile, [hashtable]$Fields = @{})
  for ($i = 0; $i -lt 40; $i++) {
    try {
      $state = Read-WdState -StateFile $StateFile
      foreach ($k in $Fields.Keys) {
        if ($state.PSObject.Properties[$k]) { $state.$k = $Fields[$k] }
        else { $state | Add-Member -NotePropertyName $k -NotePropertyValue $Fields[$k] -Force }
      }
      Write-WdState -StateFile $StateFile -State $state
      return $true
    } catch {
      Start-Sleep -Milliseconds 50
    }
  }
  return $false
}