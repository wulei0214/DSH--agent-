#requires -Version 5.1
<#
.SYNOPSIS
  RUNTIME-49 WD-02 root-cause-analysis support library (diagnostic only).

.DESCRIPTION
  This file is NOT production code. It exists to obtain the raw two-sided
  evidence that decides whether Main and the Watchdog operate on the SAME job
  object, and whether the job actually contains the worker tree.

  Job-object identity cannot be proven by name equality. Two independent
  identity proofs are collected here:

    1. FINGERPRINT: Main sets a pseudo-random ActiveProcessLimit on its named
       job (JOB_OBJECT_LIMIT_ACTIVE_PROCESS). Any other process that opens the
       job can read the value back with QueryInformationJobObject. A different
       job object would have to coincidentally carry the same limit.
    2. MEMBERSHIP: Main records pid + startUtc of every pid in its job while it
       is alive. Another process that opened the same job sees those exact pids,
       and their startUtc must match.

  Neither proof is accepted alone; both are reported side by side.
#>

$ErrorActionPreference = 'Stop'

$rcaPinvoke = @'
using System;
using System.Runtime.InteropServices;

public class RCA {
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

  [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
  public static extern IntPtr CreateJobObjectW(IntPtr attrs, string name);

  [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
  public static extern IntPtr OpenJobObjectW(uint access, bool inherit, string name);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool AssignProcessToJobObject(IntPtr job, IntPtr proc);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool IsProcessInJob(IntPtr proc, IntPtr job,
    [MarshalAs(UnmanagedType.Bool)] out bool result);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool TerminateJobObject(IntPtr job, uint exitCode);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool SetInformationJobObject(IntPtr job, int infoClass, IntPtr info, int len);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool QueryInformationJobObject(IntPtr job, int infoClass, IntPtr info, int len, out int ret);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern IntPtr OpenProcess(uint access, bool inherit, int pid);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern IntPtr OpenThread(uint access, bool inherit, int tid);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern uint ResumeThread(IntPtr hThread);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool CloseHandle(IntPtr h);

  [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
  public static extern bool CreateProcessW(string app, string cmd, IntPtr pa, IntPtr ta,
    bool inherit, uint flags, IntPtr env, string cwd, ref STARTUPINFO si, out PROCESS_INFORMATION pi);

  public const uint CREATE_SUSPENDED = 0x00000004;
  public const uint CREATE_NO_WINDOW = 0x08000000;
  public const uint JOB_OBJECT_ALL_ACCESS = 0x1F001F;
  public const uint PROCESS_SET_QUOTA = 0x0100;
  public const uint PROCESS_TERMINATE = 0x0001;
  public const uint PROCESS_QUERY_LIMITED_INFORMATION = 0x1000;
  public const uint THREAD_SUSPEND_RESUME = 0x0002;
  public const uint JOB_OBJECT_LIMIT_ACTIVE_PROCESS = 0x00000008;
  public const uint JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE = 0x00002000;
  public const int  JobObjectBasicProcessIdList = 3;
  public const int  JobObjectExtendedLimitInformation = 9;
}
'@

if (-not ('RCA' -as [type])) {
  Add-Type -TypeDefinition $rcaPinvoke -ErrorAction Stop
}

function Get-RcaJobPidList {
  param([IntPtr]$Job)
  if ($Job -eq [IntPtr]::Zero) { return [pscustomobject]@{ ok = $false; pids = @(); error = 'null job handle'; win32 = 0 } }
  $slots = 4096
  $size  = 8 + ($slots * [IntPtr]::Size)
  $buf   = [Runtime.InteropServices.Marshal]::AllocHGlobal($size)
  try {
    [Runtime.InteropServices.Marshal]::WriteInt32($buf, 0, $slots)
    [Runtime.InteropServices.Marshal]::WriteInt32($buf, 4, 0)
    $ret = 0
    $ok = [RCA]::QueryInformationJobObject($Job, [RCA]::JobObjectBasicProcessIdList, $buf, $size, [ref]$ret)
    if (-not $ok) {
      $w = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
      return [pscustomobject]@{ ok = $false; pids = @(); error = ('QueryInformationJobObject(BasicProcessIdList) failed, win32=' + $w); win32 = $w }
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
    return [pscustomobject]@{ ok = $true; pids = $pids; error = $null; win32 = 0 }
  } finally {
    [Runtime.InteropServices.Marshal]::FreeHGlobal($buf)
  }
}

function Set-RcaJobFingerprint {
  # Returns the limit actually set (or an error), never assumes success.
  #
  # NOTE: PowerShell silently drops writes to a field reached through a property
  # chain on a nested VALUE type ($ext.BasicLimitInformation.LimitFlags = x has
  # no effect). The basic struct must be built in a local, then assigned back.
  param([IntPtr]$Job, [int]$ActiveProcessLimit)
  $ext = New-Object RCA+JOBOBJECT_EXTENDED_LIMIT_INFORMATION
  $basic = New-Object RCA+JOBOBJECT_BASIC_LIMIT_INFORMATION
  $basic.LimitFlags = [RCA]::JOB_OBJECT_LIMIT_ACTIVE_PROCESS
  $basic.ActiveProcessLimit = [uint32]$ActiveProcessLimit
  $ext.BasicLimitInformation = $basic
  $size = [Runtime.InteropServices.Marshal]::SizeOf($ext)
  $buf = [Runtime.InteropServices.Marshal]::AllocHGlobal($size)
  try {
    [Runtime.InteropServices.Marshal]::StructureToPtr($ext, $buf, $false)
    $ok = [RCA]::SetInformationJobObject($Job, [RCA]::JobObjectExtendedLimitInformation, $buf, $size)
    $w = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
    return [pscustomobject]@{ ok = [bool]$ok; win32 = $w; requested = $ActiveProcessLimit }
  } finally {
    [Runtime.InteropServices.Marshal]::FreeHGlobal($buf)
  }
}

function Set-RcaJobKillOnClose {
  # Returns what the OS reports back after setting KILL_ON_JOB_CLOSE.
  param([IntPtr]$Job, [bool]$Enable = $true)
  $current = Get-RcaJobFingerprint -Job $Job
  $ext = New-Object RCA+JOBOBJECT_EXTENDED_LIMIT_INFORMATION
  $basic = New-Object RCA+JOBOBJECT_BASIC_LIMIT_INFORMATION
  $flags = if ($current.ok) { [uint32]$current.limitFlags } else { [uint32]0 }
  if ($Enable) { $flags = $flags -bor [RCA]::JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE }
  else { $flags = $flags -band (-bnot [RCA]::JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE) }
  $basic.LimitFlags = [uint32]$flags
  $basic.ActiveProcessLimit = if ($current.ok) { [uint32]$current.activeProcessLimit } else { [uint32]0 }
  $basic.PriorityClass = if ($current.ok) { [uint32]$current.priorityClass } else { [uint32]0 }
  $ext.BasicLimitInformation = $basic
  $size = [Runtime.InteropServices.Marshal]::SizeOf($ext)
  $buf = [Runtime.InteropServices.Marshal]::AllocHGlobal($size)
  try {
    [Runtime.InteropServices.Marshal]::StructureToPtr($ext, $buf, $false)
    $ok = [RCA]::SetInformationJobObject($Job, [RCA]::JobObjectExtendedLimitInformation, $buf, $size)
    $w = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
    $back = Get-RcaJobFingerprint -Job $Job
    return [pscustomobject]@{
      ok = [bool]$ok; win32 = $w; requestedFlags = ('0x{0:X}' -f $flags)
      readBackFlags = if ($back.ok) { ('0x{0:X}' -f [uint32]$back.limitFlags) } else { $null }
      killOnCloseActive = if ($back.ok) { (([uint32]$back.limitFlags -band [RCA]::JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE) -ne 0) } else { $null }
    }
  } finally {
    [Runtime.InteropServices.Marshal]::FreeHGlobal($buf)
  }
}

function Get-RcaJobFingerprint {
  param([IntPtr]$Job)
  if ($Job -eq [IntPtr]::Zero) { return [pscustomobject]@{ ok = $false; limitFlags = $null; activeProcessLimit = $null; error = 'null job handle' } }
  $ext = New-Object RCA+JOBOBJECT_EXTENDED_LIMIT_INFORMATION
  $size = [Runtime.InteropServices.Marshal]::SizeOf($ext)
  $buf = [Runtime.InteropServices.Marshal]::AllocHGlobal($size)
  try {
    $ret = 0
    $ok = [RCA]::QueryInformationJobObject($Job, [RCA]::JobObjectExtendedLimitInformation, $buf, $size, [ref]$ret)
    if (-not $ok) {
      $w = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
      return [pscustomobject]@{ ok = $false; limitFlags = $null; activeProcessLimit = $null; error = ('QueryInformationJobObject(ExtendedLimit) failed, win32=' + $w) }
    }
    $back = [Runtime.InteropServices.Marshal]::PtrToStructure($buf, [type]('RCA+JOBOBJECT_EXTENDED_LIMIT_INFORMATION'))
    return [pscustomobject]@{
      ok = $true
      limitFlags = $back.BasicLimitInformation.LimitFlags
      activeProcessLimit = $back.BasicLimitInformation.ActiveProcessLimit
      priorityClass = $back.BasicLimitInformation.PriorityClass
      error = $null
    }
  } finally {
    [Runtime.InteropServices.Marshal]::FreeHGlobal($buf)
  }
}

function Get-RcaOwner {
  param([int]$ProcId)
  try {
    $ci = Get-CimInstance Win32_Process -Filter ('ProcessId=' + $ProcId) -ErrorAction Stop
    $o = Invoke-CimMethod -InputObject $ci -MethodName GetOwner -ErrorAction Stop
    return ($o.Domain + '\' + $o.User)
  } catch { return $null }
}

function Get-RcaTriple {
  param([int]$ProcId)
  $p = Get-Process -Id $ProcId -ErrorAction SilentlyContinue
  $parentPid = $null
  try {
    $parentPid = (Get-CimInstance Win32_Process -Filter ('ProcessId=' + $ProcId) -ErrorAction Stop).ParentProcessId
  } catch { $parentPid = $null }
  return [pscustomobject]@{
    pid = $ProcId
    startUtc = if ($p) { $p.StartTime.ToUniversalTime().ToString('o') } else { $null }
    owner = Get-RcaOwner -ProcId $ProcId
    parentPid = $parentPid
    capturedWhileAlive = [bool]$p
  }
}

function Test-RcaAlive {
  param([int]$ProcId)
  return [bool](Get-Process -Id $ProcId -ErrorAction SilentlyContinue)
}

function Start-RcaSuspended {
  param([string]$CommandLine, [string]$WorkDir)
  $si = New-Object RCA+STARTUPINFO
  $si.cb = [Runtime.InteropServices.Marshal]::SizeOf($si)
  $pi = New-Object RCA+PROCESS_INFORMATION
  $exe = $env:ComSpec
  $full = '"' + $exe + '" ' + $CommandLine
  $ok = [RCA]::CreateProcessW($exe, $full, [IntPtr]::Zero, [IntPtr]::Zero, $false,
          ([RCA]::CREATE_SUSPENDED -bor [RCA]::CREATE_NO_WINDOW), [IntPtr]::Zero, $WorkDir,
          [ref]$si, [ref]$pi)
  if (-not $ok) {
    return [pscustomobject]@{ launched = $false; win32 = [Runtime.InteropServices.Marshal]::GetLastWin32Error(); pid = $null; tid = $null; hProcess = [IntPtr]::Zero; hThread = [IntPtr]::Zero }
  }
  return [pscustomobject]@{ launched = $true; win32 = 0; pid = $pi.dwProcessId; tid = $pi.dwThreadId; hProcess = $pi.hProcess; hThread = $pi.hThread }
}

function Write-RcaJson {
  param([string]$Path, $Object)
  $dir = Split-Path -Parent $Path
  if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
  [IO.File]::WriteAllText($Path, ($Object | ConvertTo-Json -Depth 14), (New-Object System.Text.UTF8Encoding($false)))
  return $Path
}
