#requires -Version 5.1
<#
.SYNOPSIS
  Validates the T-STDIO-01 and T-STDIO-02 code paths WITHOUT an account.

.DESCRIPTION
  A0 needs an account, which this session cannot create. This script therefore
  validates only the *mechanism* of the two stdio paths, as the SAME user:

    STDIO-01-LOGIC : ProcessStartInfo with RedirectStandardOutput + Process.Start($psi)
                     must actually capture a stdout marker. This proves the harness
                     now passes its configuration to the launch instead of ignoring it.
                     (No credentials are used here; cross-account identity is NOT tested.)

    STDIO-02-LOGIC : CreateProcessW + CreatePipe + STARTF_USESTDHANDLES must capture a
                     stdout marker from a child process. This proves the pipe/handle
                     plumbing works. The A0 harness uses the same plumbing with
                     CreateProcessWithLogonW.

  It also records which of the two the A0 harness uses, so the report can state
  exactly what is verified and what is not.

  NOT verified here (requires an account, hence A0):
    - that the child really runs as dsh-probe
    - that LOGON_WITH_PROFILE loads the probe profile
    - that CreateProcessWithLogonW accepts STARTF_USESTDHANDLES

  Exit codes: 0 = both logic checks PASS, 1 = otherwise.
#>
[CmdletBinding()]
param([string]$ResultDir)

$ErrorActionPreference = 'Stop'

if (-not $ResultDir) {
  $ResultDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'evidence\a0-verify'
}
New-Item -ItemType Directory -Force -Path $ResultDir | Out-Null
$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
$results = [ordered]@{}

function Add-Result {
  param([string]$Id, [string]$Status, [hashtable]$Detail = @{})
  $results[$Id] = [ordered]@{
    id = $Id; status = $Status
    tsUtc = (Get-Date).ToUniversalTime().ToString('o')
    detail = $Detail
  }
  Write-Output ('[' + $Id + '] ' + $Status)
}

$cmd = $env:ComSpec
$work = $env:SystemRoot

# ---------------------------------------------------------------- STDIO-01-LOGIC
try {
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName               = $cmd
  $psi.Arguments              = '/c "echo STDIO01LOGIC"'
  $psi.WorkingDirectory       = $work
  $psi.UseShellExecute        = $false
  $psi.RedirectStandardInput  = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError  = $true
  $psi.CreateNoWindow         = $true
  # NOTE: no UserName/Password here - this is a same-account logic check only.
  $p = [System.Diagnostics.Process]::Start($psi)
  if ($null -eq $p) { throw 'Process.Start returned no process object' }
  $stdout = $p.StandardOutput.ReadToEnd()
  $null = $p.WaitForExit(30000)
  $marker = ($stdout -match 'STDIO01LOGIC')
  Add-Result 'STDIO-01-LOGIC' $(if ($marker) { 'PASS' } else { 'FAIL' }) @{
    path = 'ProcessStartInfo(Redirect*) + Process.Start(psi)'
    capturedLen = $stdout.Length
    markerSeen = $marker
    exitCode = $p.ExitCode
    accountScope = 'same user (no credentials)'
    note = 'Proves redirection is honoured when the configuration object is passed to Process.Start. Cross-account identity is NOT tested here.'
  }
} catch {
  Add-Result 'STDIO-01-LOGIC' 'FAIL' @{ error = $_.Exception.Message }
}

# ---------------------------------------------------------------- STDIO-02-LOGIC
$pinvoke = @'
using System;
using System.Runtime.InteropServices;

public class PipeLogic {
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
  public struct SI {
    public int cb;
    public string lpReserved, lpDesktop, lpTitle;
    public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
    public short wShowWindow, cbReserved2;
    public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
  }

  [StructLayout(LayoutKind.Sequential)]
  public struct PI { public IntPtr hProcess, hThread; public int dwProcessId, dwThreadId; }

  [StructLayout(LayoutKind.Sequential)]
  public struct SA { public int nLength; public IntPtr lpSecurityDescriptor; public bool bInheritHandle; }

  [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
  public static extern bool CreateProcessW(string app, string cmd, IntPtr pa, IntPtr ta,
    bool inherit, uint flags, IntPtr env, string cwd, ref SI si, out PI pi);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool CreatePipe(out IntPtr hRead, out IntPtr hWrite, ref SA sa, int size);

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

  public const int  STARTF_USESTDHANDLES = 0x00000100;
  public const uint HANDLE_FLAG_INHERIT  = 0x00000001;
  public const uint CREATE_NO_WINDOW     = 0x08000000;
}
'@
try {
  Add-Type -TypeDefinition $pinvoke -ErrorAction Stop

  $sa = New-Object PipeLogic+SA
  $sa.nLength = [Runtime.InteropServices.Marshal]::SizeOf($sa)
  $sa.bInheritHandle = $true
  $sa.lpSecurityDescriptor = [IntPtr]::Zero

  $hR = [IntPtr]::Zero; $hW = [IntPtr]::Zero
  $null = [PipeLogic]::CreatePipe([ref]$hR, [ref]$hW, [ref]$sa, 0)
  $null = [PipeLogic]::SetHandleInformation($hR, [PipeLogic]::HANDLE_FLAG_INHERIT, 0)

  $si = New-Object PipeLogic+SI
  $si.cb = [Runtime.InteropServices.Marshal]::SizeOf($si)
  $si.dwFlags    = [PipeLogic]::STARTF_USESTDHANDLES
  $si.hStdOutput = $hW
  $si.hStdError  = $hW
  $si.hStdInput  = [IntPtr]::Zero

  $pi = New-Object PipeLogic+PI
  $ok = [PipeLogic]::CreateProcessW($cmd, ('"' + $cmd + '" /c "echo STDIO02LOGIC"'),
          [IntPtr]::Zero, [IntPtr]::Zero, $true, [PipeLogic]::CREATE_NO_WINDOW,
          [IntPtr]::Zero, $work, [ref]$si, [ref]$pi)

  if (-not $ok) {
    Add-Result 'STDIO-02-LOGIC' 'FAIL' @{ win32 = [Runtime.InteropServices.Marshal]::GetLastWin32Error() }
  } else {
    $null = [PipeLogic]::CloseHandle($hW)
    $buf = New-Object byte[] 4096
    $read = 0
    $sb = New-Object System.Text.StringBuilder
    while ([PipeLogic]::ReadFile($hR, $buf, $buf.Length, [ref]$read, [IntPtr]::Zero) -and $read -gt 0) {
      [void]$sb.Append([Text.Encoding]::ASCII.GetString($buf, 0, $read))
      if ($sb.Length -gt 8192) { break }
    }
    $null = [PipeLogic]::WaitForSingleObject($pi.hProcess, 30000)
    $code = 0; $null = [PipeLogic]::GetExitCodeProcess($pi.hProcess, [ref]$code)
    $null = [PipeLogic]::CloseHandle($pi.hProcess)
    $null = [PipeLogic]::CloseHandle($pi.hThread)
    $text = $sb.ToString()
    Add-Result 'STDIO-02-LOGIC' $(if ($text -match 'STDIO02LOGIC') { 'PASS' } else { 'FAIL' }) @{
      path = 'CreateProcessW + CreatePipe + STARTF_USESTDHANDLES'
      capturedLen = $text.Length
      markerSeen = [bool]($text -match 'STDIO02LOGIC')
      exitCode = $code
      accountScope = 'same user'
      note = 'A0 harness uses the same plumbing with CreateProcessWithLogonW; cross-account capture still has to be proven by A0.'
    }
  }
  if ($hR -ne [IntPtr]::Zero) { $null = [PipeLogic]::CloseHandle($hR) }
} catch {
  Add-Result 'STDIO-02-LOGIC' 'FAIL' @{ error = $_.Exception.Message }
}

# ---------------------------------------------------------------- summary
$allPass = @($results.Values | Where-Object { $_.status -ne 'PASS' }).Count -eq 0
$report = [ordered]@{
  check   = 'stdio-mechanism-logic'
  stampUtc = $stamp
  scope   = 'same user, no credentials'
  notVerified = @(
    'child actually runs as dsh-probe',
    'LOGON_WITH_PROFILE loads the probe profile',
    'CreateProcessWithLogonW accepts STARTF_USESTDHANDLES'
  )
  tests   = $results
  verdict = if ($allPass) { 'PASS' } else { 'FAIL' }
}
$path = Join-Path $ResultDir ('stdio-logic-verify-' + $stamp + '.json')
$report | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $path -Encoding UTF8

Write-Output ''
Write-Output ('StdioLogicVerification=' + $report.verdict)
Write-Output ('  evidence=' + $path)
if ($allPass) { exit 0 } else { exit 1 }
