#requires -Version 5.1
<#
  RUNTIME-53 process primitives.

  wd-lib.ps1 (RUNTIME-49/52) is frozen and hash-pinned by earlier deliverables, so
  R53 does not edit it. This file adds only what R53 needs on top of it:

    - R53P.CreateFileW        : open the stdio redirection files INHERITABLE
    - R53P.TerminateProcess   : controlled kill of a single process (not the job)
    - Start-R53WorkerProcess  : CREATE_SUSPENDED + stdio redirection + CREATE_NO_WINDOW

  The result is that the process the launcher resumes IS the worker itself (the
  DSH node process), not a cmd.exe wrapper that would outlive or predecease it.
#>

$r53pinvoke = @'
using System;
using System.Runtime.InteropServices;

public class R53P {
  [StructLayout(LayoutKind.Sequential)]
  public struct SECURITY_ATTRIBUTES {
    public int nLength;
    public IntPtr lpSecurityDescriptor;
    [MarshalAs(UnmanagedType.Bool)] public bool bInheritHandle;
  }

  [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
  public static extern IntPtr CreateFileW(string name, uint access, uint share,
    ref SECURITY_ATTRIBUTES sa, uint disposition, uint flags, IntPtr template);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool TerminateProcess(IntPtr hProcess, uint exitCode);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool SetHandleInformation(IntPtr h, uint mask, uint flags);

  public const uint GENERIC_READ  = 0x80000000;
  public const uint GENERIC_WRITE = 0x40000000;
  public const uint FILE_SHARE_READ  = 0x00000001;
  public const uint FILE_SHARE_WRITE = 0x00000002;
  public const uint OPEN_EXISTING = 3;
  public const uint CREATE_ALWAYS = 2;
  public const uint FILE_ATTRIBUTE_NORMAL = 0x80;
  public const uint HANDLE_FLAG_INHERIT = 0x1;
  public const uint STARTF_USESTDHANDLES = 0x00000100;
}
'@

if (-not ('R53P' -as [type])) { Add-Type -TypeDefinition $r53pinvoke -ErrorAction Stop }

function Open-R53InheritableFile {
  param(
    [Parameter(Mandatory = $true)][string]$Path,
    [ValidateSet('read', 'write')][string]$Mode = 'read'
  )
  $sa = New-Object R53P+SECURITY_ATTRIBUTES
  $sa.nLength = [Runtime.InteropServices.Marshal]::SizeOf($sa)
  $sa.bInheritHandle = $true
  $sa.lpSecurityDescriptor = [IntPtr]::Zero

  if ($Mode -eq 'read') {
    $access = [R53P]::GENERIC_READ
    $disposition = [R53P]::OPEN_EXISTING
  } else {
    $access = [R53P]::GENERIC_WRITE
    $disposition = [R53P]::CREATE_ALWAYS
  }
  $h = [R53P]::CreateFileW($Path, $access,
        ([R53P]::FILE_SHARE_READ -bor [R53P]::FILE_SHARE_WRITE),
        [ref]$sa, $disposition, [R53P]::FILE_ATTRIBUTE_NORMAL, [IntPtr]::Zero)
  if ($h -eq [IntPtr]::Zero -or $h.ToInt64() -eq -1) {
    throw ('CreateFileW failed for ' + $Path + ', win32=' + [Runtime.InteropServices.Marshal]::GetLastWin32Error())
  }
  return $h
}

function Start-R53WorkerProcess {
  <#
    Launch $Exe with stdio redirected from/to real files, suspended, so the caller
    can assign it to a job before it runs a single instruction.

    $w1.ps1 requires wd-lib.ps1 to be dot-sourced first (WD + STARTUPINFO).
  #>
  param(
    [Parameter(Mandatory = $true)][string]$Exe,
    [Parameter(Mandatory = $true)][string]$ArgumentLine,
    [Parameter(Mandatory = $true)][string]$WorkDir,
    [string]$StdInPath  = $null,
    [string]$StdOutPath = $null,
    [string]$StdErrPath = $null
  )

  $hIn = [IntPtr]::Zero; $hOut = [IntPtr]::Zero; $hErr = [IntPtr]::Zero
  try {
    if ($StdInPath)  { $hIn  = Open-R53InheritableFile -Path $StdInPath  -Mode 'read' }
    if ($StdOutPath) { $hOut = Open-R53InheritableFile -Path $StdOutPath -Mode 'write' }
    if ($StdErrPath) { $hErr = Open-R53InheritableFile -Path $StdErrPath -Mode 'write' }

    $si = New-Object WD+STARTUPINFO
    $si.cb = [Runtime.InteropServices.Marshal]::SizeOf($si)
    if ($StdInPath -or $StdOutPath -or $StdErrPath) {
      $si.dwFlags = [R53P]::STARTF_USESTDHANDLES
      $si.hStdInput  = $hIn
      $si.hStdOutput = if ($hOut -ne [IntPtr]::Zero) { $hOut } else { $hErr }
      $si.hStdError  = $hErr
    }
    $pi = New-Object WD+PROCESS_INFORMATION
    $full = '"' + $Exe + '" ' + $ArgumentLine

    $ok = [WD]::CreateProcessW($Exe, $full, [IntPtr]::Zero, [IntPtr]::Zero, $true,
            ([WD]::CREATE_SUSPENDED -bor [WD]::CREATE_NO_WINDOW), [IntPtr]::Zero, $WorkDir,
            [ref]$si, [ref]$pi)
    if (-not $ok) {
      return [pscustomobject]@{
        launched = $false; win32 = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        pid = $null; tid = $null; hProcess = [IntPtr]::Zero; hThread = [IntPtr]::Zero
      }
    }
    return [pscustomobject]@{
      launched = $true; win32 = 0
      pid = $pi.dwProcessId; tid = $pi.dwThreadId
      hProcess = $pi.hProcess; hThread = $pi.hThread
    }
  }
  finally {
    foreach ($h in @($hIn, $hOut, $hErr)) {
      if ($h -ne [IntPtr]::Zero -and $h.ToInt64() -ne -1) { $null = [WD]::CloseHandle($h) }
    }
  }
}
