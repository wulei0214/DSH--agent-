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

  // R51-02 (L-3): Job accounting. These counters are maintained by the kernel for
  // the job object itself, so they are an observation independent of any JSON the
  // watchdog or the driver wrote. TotalProcesses counts every process that has ever
  // been assigned; ActiveProcesses is the live membership count.
  [StructLayout(LayoutKind.Sequential)]
  public struct JOBOBJECT_BASIC_ACCOUNTING_INFORMATION {
    public long TotalUserTime;
    public long TotalKernelTime;
    public long ThisPeriodTotalUserTime;
    public long ThisPeriodTotalKernelTime;
    public uint TotalPageFaultCount;
    public uint TotalProcesses;
    public uint ActiveProcesses;
    public uint TotalTerminatedProcesses;
  }

  [StructLayout(LayoutKind.Sequential)]
  public struct IO_COUNTERS {
    public ulong ReadOperationCount, WriteOperationCount, OtherOperationCount;
    public ulong ReadTransferCount, WriteTransferCount, OtherTransferCount;
  }

  [StructLayout(LayoutKind.Sequential)]
  public struct JOBOBJECT_BASIC_LIMIT_INFORMATION {
    public long PerProcessUserTimeLimit;
    public long PerJobUserTimeLimit;
    public uint LimitFlags;
    public UIntPtr MinimumWorkingSetSize;
    public UIntPtr MaximumWorkingSetSize;
    public uint ActiveProcessLimit;
    public UIntPtr Affinity;
    public uint PriorityClass;
    public uint SchedulingClass;
  }

  [StructLayout(LayoutKind.Sequential)]
  public struct JOBOBJECT_EXTENDED_LIMIT_INFORMATION {
    public JOBOBJECT_BASIC_LIMIT_INFORMATION BasicLimitInformation;
    public IO_COUNTERS IoInfo;
    public UIntPtr ProcessMemoryLimit;
    public UIntPtr JobMemoryLimit;
    public UIntPtr PeakProcessMemoryUsed;
    public UIntPtr PeakJobMemoryUsed;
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
  public static extern bool SetInformationJobObject(IntPtr job, int infoClass,
    IntPtr info, int infoLength);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool IsProcessInJob(IntPtr proc, IntPtr job,
    [MarshalAs(UnmanagedType.Bool)] out bool result);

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
  public const int  JobObjectBasicAccountingInformation = 1;
  public const int  JobObjectBasicProcessIdList = 3;
  public const int  JobObjectExtendedLimitInformation = 9;
  public const uint JOB_OBJECT_ALL_ACCESS = 0x1F001F;
  public const uint JOB_OBJECT_LIMIT_ACTIVE_PROCESS = 0x00000008;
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

function Get-WdJobAccounting {
  # R51-02 (L-3): read the kernel-maintained accounting counters for a job object.
  # This is an INDEPENDENT observation: it comes from the job itself through our own
  # handle, not from anything the watchdog or the driver serialised to JSON.
  #
  # Returns ok=false with an error when the read fails - a failed read must never be
  # mistaken for "zero active processes".
  param([IntPtr]$Job)
  if ($Job -eq [IntPtr]::Zero) {
    return [pscustomobject]@{ ok = $false; error = 'null job handle'; win32 = 0
      totalProcesses = $null; activeProcesses = $null; totalTerminated = $null }
  }
  $acct = New-Object WD+JOBOBJECT_BASIC_ACCOUNTING_INFORMATION
  $size = [Runtime.InteropServices.Marshal]::SizeOf($acct)
  $buf = [Runtime.InteropServices.Marshal]::AllocHGlobal($size)
  try {
    $ret = 0
    $ok = [WD]::QueryInformationJobObject($Job, [WD]::JobObjectBasicAccountingInformation, $buf, $size, [ref]$ret)
    $w = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
    if (-not $ok) {
      return [pscustomobject]@{ ok = $false
        error = ('QueryInformationJobObject(BasicAccounting) failed, win32=' + $w); win32 = $w
        totalProcesses = $null; activeProcesses = $null; totalTerminated = $null
        returnedLength = $ret; expectedLength = $size }
    }
    if ($ret -ne 0 -and $ret -lt $size) {
      return [pscustomobject]@{ ok = $false
        error = ('short accounting read: got ' + $ret + ' want ' + $size); win32 = $w
        totalProcesses = $null; activeProcesses = $null; totalTerminated = $null
        returnedLength = $ret; expectedLength = $size }
    }
    $back = [Runtime.InteropServices.Marshal]::PtrToStructure($buf, [type]('WD+JOBOBJECT_BASIC_ACCOUNTING_INFORMATION'))
    return [pscustomobject]@{
      ok = $true; error = $null; win32 = $w
      totalProcesses   = [uint32]$back.TotalProcesses
      activeProcesses  = [uint32]$back.ActiveProcesses
      totalTerminated  = [uint32]$back.TotalTerminatedProcesses
      totalPageFaults  = [uint32]$back.TotalPageFaultCount
      returnedLength   = $ret; expectedLength = $size
    }
  } finally {
    [Runtime.InteropServices.Marshal]::FreeHGlobal($buf)
  }
}

function Get-WdJobPidListStrict {
  # R51-02 (L-3): a PID list read is only usable when we can prove it was NOT
  # truncated. QueryInformationJobObject reports NumberOfAssignedProcesses (total)
  # and NumberOfProcessIdsInList (how many fit). If the caller's buffer was too
  # small, the API succeeds but the list is partial - and a partial list is exactly
  # how "some members still alive" would be silently hidden.
  #
  # This wrapper grows the buffer until it is provably large enough, then re-reads
  # and refuses to return a list that still does not cover every assigned process.
  param([IntPtr]$Job, [int]$InitialSlots = 64, [int]$MaxSlots = 65536)
  if ($Job -eq [IntPtr]::Zero) {
    return [pscustomobject]@{ ok = $false; pids = @(); complete = $false
      assigned = $null; returned = $null; error = 'null job handle' }
  }

  $slots = $InitialSlots
  while ($slots -le $MaxSlots) {
    $size = 8 + ($slots * [IntPtr]::Size)
    $buf = [Runtime.InteropServices.Marshal]::AllocHGlobal($size)
    try {
      [Runtime.InteropServices.Marshal]::WriteInt32($buf, 0, $slots)
      [Runtime.InteropServices.Marshal]::WriteInt32($buf, 4, 0)
      $ret = 0
      $ok = [WD]::QueryInformationJobObject($Job, [WD]::JobObjectBasicProcessIdList, $buf, $size, [ref]$ret)
      $w = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
      if (-not $ok) {
        # ERROR_MORE_DATA (234) means our buffer was too small, NOT that the job is
        # unreadable. The API still fills NumberOfAssignedProcesses so we can size
        # the next attempt. Treating 234 as a hard failure would either abort on a
        # healthy job or, worse, be read as "no members" by a careless caller.
        if ($w -eq 234) {
          $need = [int][Runtime.InteropServices.Marshal]::ReadInt32($buf, 0)
          $slots = [Math]::Max($slots * 4, [Math]::Max($need + 8, 32))
          continue
        }
        return [pscustomobject]@{ ok = $false; pids = @(); complete = $false
          assigned = $null; returned = $null
          error = ('QueryInformationJobObject(BasicProcessIdList) failed, win32=' + $w) }
      }
      $assigned = [uint32][Runtime.InteropServices.Marshal]::ReadInt32($buf, 0)
      $count    = [uint32][Runtime.InteropServices.Marshal]::ReadInt32($buf, 4)
      $ptrSize  = [IntPtr]::Size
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
      # Complete only when the whole assigned set fit AND we got that many back.
      if ([int64]$count -ge [int64]$assigned) {
        return [pscustomobject]@{ ok = $true; pids = $pids; complete = $true
          assigned = [int]$assigned; returned = [int]$count; error = $null }
      }
      # Truncated: the caller's buffer was too small. Grow and retry.
      $slots = [Math]::Max($slots * 4, [int]$assigned + 8)
    } finally {
      [Runtime.InteropServices.Marshal]::FreeHGlobal($buf)
    }
  }
  return [pscustomobject]@{ ok = $false; pids = @(); complete = $false
    assigned = $null; returned = $null
    error = ('PID list still truncated after growing to ' + $MaxSlots + ' slots') }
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

# ------------------------------------------------------- job object identity
# A job NAME proves nothing: two different job objects can never share a name
# while both are alive, but a re-created job after a crash reuses the same name.
# So identity is proven by a value only the creator wrote into the object:
# an ActiveProcessLimit used as a fingerprint. Any process that opens the job
# can read it back; a different object cannot carry it by accident.
function Set-WdJobFingerprint {
  # NOTE: writes through a nested value-type property chain ($ext.Basic.X = y)
  # are silently dropped by PowerShell. The inner struct must be built in a
  # local and assigned back, or the job keeps LimitFlags=0 (this exact mistake
  # produced activeProcessLimit=0 in the first RCA probe).
  param([IntPtr]$Job, [int]$ActiveProcessLimit)
  if ($Job -eq [IntPtr]::Zero) { return [pscustomobject]@{ ok = $false; win32 = 0; requested = $ActiveProcessLimit } }
  $ext = New-Object WD+JOBOBJECT_EXTENDED_LIMIT_INFORMATION
  $basic = New-Object WD+JOBOBJECT_BASIC_LIMIT_INFORMATION
  $basic.LimitFlags = [WD]::JOB_OBJECT_LIMIT_ACTIVE_PROCESS
  $basic.ActiveProcessLimit = [uint32]$ActiveProcessLimit
  $ext.BasicLimitInformation = $basic
  $size = [Runtime.InteropServices.Marshal]::SizeOf($ext)
  $buf = [Runtime.InteropServices.Marshal]::AllocHGlobal($size)
  try {
    [Runtime.InteropServices.Marshal]::StructureToPtr($ext, $buf, $false)
    $ok = [WD]::SetInformationJobObject($Job, [WD]::JobObjectExtendedLimitInformation, $buf, $size)
    $w = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
    return [pscustomobject]@{ ok = [bool]$ok; win32 = $w; requested = $ActiveProcessLimit }
  } finally {
    [Runtime.InteropServices.Marshal]::FreeHGlobal($buf)
  }
}

function Get-WdJobFingerprint {
  param([IntPtr]$Job)
  if ($Job -eq [IntPtr]::Zero) {
    return [pscustomobject]@{ ok = $false; limitFlags = $null; activeProcessLimit = $null; error = 'null job handle' }
  }
  $ext = New-Object WD+JOBOBJECT_EXTENDED_LIMIT_INFORMATION
  $size = [Runtime.InteropServices.Marshal]::SizeOf($ext)
  $buf = [Runtime.InteropServices.Marshal]::AllocHGlobal($size)
  try {
    $ret = 0
    $ok = [WD]::QueryInformationJobObject($Job, [WD]::JobObjectExtendedLimitInformation, $buf, $size, [ref]$ret)
    if (-not $ok) {
      return [pscustomobject]@{
        ok = $false; limitFlags = $null; activeProcessLimit = $null
        error = ('QueryInformationJobObject(ExtendedLimit) failed, win32=' + [Runtime.InteropServices.Marshal]::GetLastWin32Error())
      }
    }
    $back = [Runtime.InteropServices.Marshal]::PtrToStructure($buf, [type]('WD+JOBOBJECT_EXTENDED_LIMIT_INFORMATION'))
    return [pscustomobject]@{
      ok = $true
      limitFlags = [uint32]$back.BasicLimitInformation.LimitFlags
      activeProcessLimit = [uint32]$back.BasicLimitInformation.ActiveProcessLimit
      error = $null
    }
  } finally {
    [Runtime.InteropServices.Marshal]::FreeHGlobal($buf)
  }
}

function Test-WdSameJobObject {
  # Returns a structured verdict, never a bare bool: a failed readback is
  # NOT "different object", it is "identity not proven".
  param([IntPtr]$Job, [uint32]$ExpectedActiveProcessLimit)
  $fp = Get-WdJobFingerprint -Job $Job
  if (-not $fp.ok) {
    return [pscustomobject]@{ proven = $false; observable = $false; observed = $null; expected = $ExpectedActiveProcessLimit; error = $fp.error }
  }
  $limitBit = (($fp.limitFlags -band [WD]::JOB_OBJECT_LIMIT_ACTIVE_PROCESS) -ne 0)
  $match = ($limitBit -and ([uint32]$fp.activeProcessLimit -eq [uint32]$ExpectedActiveProcessLimit))
  return [pscustomobject]@{
    proven = [bool]$match; observable = $true
    observed = [uint32]$fp.activeProcessLimit; expected = [uint32]$ExpectedActiveProcessLimit
    limitFlags = [uint32]$fp.limitFlags; error = $null
  }
}

function Test-WdPidAliveExact {
  # PID reuse guard: a pid alone is not evidence. If the process at this pid has
  # a DIFFERENT start time than the one recorded while alive, the original
  # process is gone (a new one now owns the number).
  param([int]$ProcId, [string]$ExpectedStartUtc)
  $p = Get-Process -Id $ProcId -ErrorAction SilentlyContinue
  if (-not $p) {
    return [pscustomobject]@{ pid = $ProcId; alive = $false; reason = 'no process at pid'; startMatches = $null; currentStartUtc = $null }
  }
  if (-not $ExpectedStartUtc) {
    return [pscustomobject]@{ pid = $ProcId; alive = $true; reason = 'alive, no recorded start time to compare'; startMatches = $null; currentStartUtc = $p.StartTime.ToUniversalTime().ToString('o') }
  }
  $cur = $p.StartTime.ToUniversalTime().ToString('o')
  $same = ($cur -eq $ExpectedStartUtc)
  return [pscustomobject]@{
    pid = $ProcId
    alive = [bool]$same             # a different start time means the original is gone
    reason = if ($same) { 'same process still alive' } else { 'pid reused by a newer process; original is gone' }
    startMatches = [bool]$same
    currentStartUtc = $cur
  }
}

function Wait-WdPidGone {
  # Replaces fixed sleeps: poll the actual lifecycle fact until it holds or the
  # deadline passes. Returns observed evidence either way.
  param([int]$ProcId, [string]$ExpectedStartUtc = $null, [int]$TimeoutMs = 15000, [int]$PollMs = 100)
  $deadline = (Get-Date).AddMilliseconds($TimeoutMs)
  $checks = 0
  while ($true) {
    $checks++
    $r = Test-WdPidAliveExact -ProcId $ProcId -ExpectedStartUtc $ExpectedStartUtc
    if (-not $r.alive) {
      return [pscustomobject]@{ pid = $ProcId; gone = $true; timedOut = $false; checks = $checks; last = $r }
    }
    if ((Get-Date) -ge $deadline) {
      return [pscustomobject]@{ pid = $ProcId; gone = $false; timedOut = $true; checks = $checks; last = $r }
    }
    Start-Sleep -Milliseconds $PollMs
  }
}

function Wait-WdJobEmpty {
  param([IntPtr]$Job, [int]$TimeoutMs = 20000, [int]$PollMs = 100)
  $deadline = (Get-Date).AddMilliseconds($TimeoutMs)
  $samples = @()
  while ($true) {
    $l = Get-WdJobPidList -Job $Job
    $samples += [pscustomobject]@{ t = (Get-Date).ToUniversalTime().ToString('o'); ok = $l.ok; count = @($l.pids).Count; pids = @($l.pids) }
    if (-not $l.ok) { return [pscustomobject]@{ empty = $false; ok = $false; pids = @(); error = $l.error; samples = $samples } }
    if (@($l.pids).Count -eq 0) { return [pscustomobject]@{ empty = $true; ok = $true; pids = @(); error = $null; samples = $samples } }
    if ((Get-Date) -ge $deadline) { return [pscustomobject]@{ empty = $false; ok = $true; pids = @($l.pids); error = 'timeout waiting for empty job'; samples = $samples } }
    Start-Sleep -Milliseconds $PollMs
  }
}

function Get-WdField {
  # Local field accessor: the watchdog must not depend on the A0 judge library.
  # (The previous revision called Get-Dv here without dot-sourcing it — a latent
  # failure masked by the "never opens the named job" bug.)
  param($Object, [string]$Name)
  if ($null -eq $Object) { return $null }
  $p = $Object.PSObject.Properties[$Name]
  if ($null -eq $p) { return $null }
  return ,$p.Value
}

# ------------------------------------------------------- external lineage scan
# R50-03. The Job member list answers "who is in the job", never "who escaped it".
# This walker answers the second question by following PARENTAGE from known roots,
# independent of the job, and records pid + ppid + creation time for each member so
# pid reuse cannot be mistaken for survival.
#
# Deliberately NOT command-line matching: a command line can change after launch
# (and cmd.exe rewrites it), so matching on text both misses real members and can
# match unrelated processes. Parentage + creation time are stable identities.
#
# Reliability rules:
#   - snapshots taken in several passes; a process seen in only ONE pass is
#     reported as a race (it may have been exiting) and marks the scan non-final
#   - a scan is "authoritative" only when every pass agreed on the member set
function Invoke-WdLineageScan {
  param(
    [int[]]$RootPids = @(),
    [int[]]$MustIncludePids = @(),
    [int]$Passes = 3,
    [int]$PassDelayMs = 200
  )

  $snapshots = @()
  $errors = @()
  for ($pass = 0; $pass -lt $Passes; $pass++) {
    try {
      $procs = @(Get-CimInstance Win32_Process -ErrorAction Stop | Select-Object ProcessId, ParentProcessId, Name, CreationDate, CommandLine)
      $snapshots += ,$procs
    } catch {
      $errors += ('pass ' + $pass + ': ' + $_.Exception.Message)
    }
    if ($pass -lt $Passes - 1) { Start-Sleep -Milliseconds $PassDelayMs }
  }
  if ($snapshots.Count -eq 0) {
    return [pscustomobject]@{
      ok = $false; authoritative = $false; scanComplete = $false
      members = @(); raceWarnings = @($errors + 'no snapshot succeeded'); passes = 0; error = ($errors -join '; ')
    }
  }

  # Union of pids seen, plus first-seen metadata.
  $meta = @{}      # pid -> @{ pid, ppid, name, startUtc, seenInPasses }
  foreach ($snap in $snapshots) {
    foreach ($p in $snap) {
      $id = [int]$p.ProcessId
      if (-not $meta.ContainsKey($id)) {
        $startUtc = $null
        try { $startUtc = ([datetime]$p.CreationDate).ToUniversalTime().ToString('o') } catch { $startUtc = $null }
        $meta[$id] = [pscustomobject]@{
          pid = $id
          ppid = [int]$p.ParentProcessId
          name = $p.Name
          startUtc = $startUtc
          seenInPasses = 0
        }
      }
      $meta[$id].seenInPasses++
    }
  }

  # Build the descendant closure from the roots AND from any pid we must include.
  $roots = @($RootPids | Where-Object { $meta.ContainsKey([int]$_) })
  $seed = @($roots)
  foreach ($m in $MustIncludePids) {
    if ($meta.ContainsKey([int]$m)) { $seed += [int]$m }
  }
  # Also seed with anything that matches a known descendant pattern by parentage.
  $childrenOf = @{}
  foreach ($k in $meta.Keys) {
    $pp = $meta[$k].ppid
    if (-not $childrenOf.ContainsKey($pp)) { $childrenOf[$pp] = @() }
    $childrenOf[$pp] += $k
  }

  $closure = New-Object 'System.Collections.Generic.HashSet[int]'
  $queue = New-Object 'System.Collections.Generic.Queue[int]'
  foreach ($s in $seed) { if ($closure.Add([int]$s)) { $queue.Enqueue([int]$s) } }
  while ($queue.Count -gt 0) {
    $cur = $queue.Dequeue()
    if ($childrenOf.ContainsKey($cur)) {
      foreach ($c in $childrenOf[$cur]) { if ($closure.Add([int]$c)) { $queue.Enqueue([int]$c) } }
    }
  }
  # Any pid we were told to include must be in the result even if parentage broke
  # (e.g. the parent already exited and the child was re-parented).
  foreach ($m in $MustIncludePids) { $null = $closure.Add([int]$m) }

  $members = @()
  $races = @()
  foreach ($id in @($closure)) {
    if (-not $meta.ContainsKey($id)) {
      # Known from the job but already gone / never observable in any pass.
      $races += ('pid=' + $id + ':not-observable-in-any-pass')
      $members += [pscustomobject]@{
        pid = $id; ppid = $null; name = $null; startUtc = $null
        observable = $false; seenInPasses = 0
      }
      continue
    }
    $m = $meta[$id]
    if ($m.seenInPasses -lt $snapshots.Count) {
      $races += ('pid=' + $id + ':seen-in-' + $m.seenInPasses + '/' + $snapshots.Count + '-passes')
    }
    $members += [pscustomobject]@{
      pid = $m.pid; ppid = $m.ppid; name = $m.name; startUtc = $m.startUtc
      observable = $true; seenInPasses = $m.seenInPasses
    }
  }

  # Verify every must-include pid made it into the member set.
  $memberPids = @($members | ForEach-Object { [int]$_.pid })
  $missed = @($MustIncludePids | Where-Object { $memberPids -notcontains [int]$_ })
  foreach ($m in $missed) { if ($races -notcontains ('pid=' + $m + ':not-observable-in-any-pass')) { $races += ('pid=' + $m + ':missing-from-scan') } }

  # A scan is authoritative only if every pass saw the same member set.
  $passSets = @()
  foreach ($snap in $snapshots) {
    $passSets += ,(@($snap | ForEach-Object { [int]$_.ProcessId }) | Sort-Object)
  }
  # Authoritative means: the MEMBER SET (the descendant closure) was the same in every
  # pass. It does NOT mean the whole machine was frozen - comparing all system pids
  # would never be stable and would make every scan on a live host non-authoritative
  # (that was a real defect: WD-01/WD-02 were failed for a busy-machine reason, not a
  # real one). What matters is whether the tree we care about held still.
  $authoritative = $true
  if ($races.Count -gt 0) { $authoritative = $false }
  # Additionally: every member must have been seen in EVERY pass.
  foreach ($m in $members) {
    if ($m.observable -eq $true -and [int]$m.seenInPasses -lt $snapshots.Count) { $authoritative = $false }
  }

  return [pscustomobject]@{
    ok = $true
    authoritative = [bool]$authoritative
    scanComplete = [bool]($errors.Count -eq 0)
    members = @($members)
    raceWarnings = @($races)
    passes = $snapshots.Count
    passedWithErrors = @($errors)
    error = $null
  }
}

function Test-WdLineageGone {
  # Re-check each captured member: same pid AND same creation time => still alive.
  # A different creation time at the same pid means the ORIGINAL is gone.
  param([object[]]$Members, [int]$TimeoutMs = 15000, [int]$PollMs = 150)
  $deadline = (Get-Date).AddMilliseconds($TimeoutMs)
  $checks = @()
  $unresolved = @($Members | Where-Object { -not $_.startUtc })
  if ($unresolved.Count -gt 0) {
    foreach ($u in $unresolved) {
      $checks += [pscustomobject]@{ pid = [int]$u.pid; startUtc = $null; alive = $null; reason = 'no captured creation time: cannot distinguish reuse' }
    }
  }
  $tracked = @($Members | Where-Object { $_.startUtc })
  while ($true) {
    $pending = @()
    $now = @{}
    try {
      $procs = @(Get-CimInstance Win32_Process -ErrorAction Stop | Select-Object ProcessId, CreationDate)
      foreach ($p in $procs) { $now[[int]$p.ProcessId] = $p.CreationDate }
    } catch {
      $now = @{}
    }
    foreach ($m in $tracked) {
      $id = [int]$m.pid
      if (-not $now.ContainsKey($id)) { continue }
      $cur = $null
      try { $cur = ([datetime]$now[$id]).ToUniversalTime().ToString('o') } catch { $cur = $null }
      if ($cur -eq $m.startUtc) { $pending += $m }
    }
    if ($pending.Count -eq 0) { break }
    if ((Get-Date) -ge $deadline) { break }
    Start-Sleep -Milliseconds $PollMs
  }

  # Final determination pass.
  $finalNow = @{}
  try {
    $procs = @(Get-CimInstance Win32_Process -ErrorAction Stop | Select-Object ProcessId, CreationDate)
    foreach ($p in $procs) { $finalNow[[int]$p.ProcessId] = $p.CreationDate }
  } catch { $finalNow = @{} }

  $existing = @($checks | ForEach-Object { $_.pid })
  foreach ($m in $tracked) {
    $id = [int]$m.pid
    if ($existing -contains $id) { continue }
    if (-not $finalNow.ContainsKey($id)) {
      $checks += [pscustomobject]@{ pid = $id; startUtc = $m.startUtc; alive = $false; reason = 'no process at pid' }
    } else {
      $cur = $null
      try { $cur = ([datetime]$finalNow[$id]).ToUniversalTime().ToString('o') } catch { $cur = $null }
      if ($cur -eq $m.startUtc) {
        $checks += [pscustomobject]@{ pid = $id; startUtc = $m.startUtc; alive = $true; reason = 'same pid and same creation time: original still alive' }
      } else {
        $checks += [pscustomobject]@{ pid = $id; startUtc = $m.startUtc; alive = $false; reason = 'pid reused by a newer process; original is gone' }
      }
    }
  }
  $stillAlive = @($checks | Where-Object { $_.alive -eq $true })
  $indeterminate = @($checks | Where-Object { $null -eq $_.alive })
  return [pscustomobject]@{
    checks = @($checks)
    stillAlive = @($stillAlive | ForEach-Object { [int]$_.pid })
    indeterminate = @($indeterminate | ForEach-Object { [int]$_.pid })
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