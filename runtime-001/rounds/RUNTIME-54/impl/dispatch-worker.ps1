#requires -Version 5.1
<#
  R54 真实 headless Worker 派发脚本（TASK-03 A/B 两条真实流程共用）。

  说明：这是一个真实的独立 DSH 进程（独立 PID、独立会话、独立 stdout JSONL），
  由 Main 用 Start-Process 派生并回收。它运行在同一 Windows 账户下，
  属于同账户子进程执行，不是操作系统级账户隔离——报告里必须如实这么描述。

  用法：-Mode accepted|rejected -WorkDir <dir> -Model <provider/model>
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][ValidateSet('accepted','rejected')][string]$Mode,
  [Parameter(Mandatory)][string]$WorkDir,
  [string]$Model = 'tengxun/kimi-k3.1-pro',
  [int]$TimeoutSeconds = 420
)

$ErrorActionPreference = 'Stop'
$scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
# 真实入口是 desktop-host 的 cli.js（不是 @deepseek-ai/dsh/lib/bin.js，后者在 ASAR 内不存在）。
# 注意：PowerShell 的 Test-Path 看不到 ASAR 内部路径（会误报不存在），
# 该文件已用 Electron ASAR 感知 fs 核验存在（3436 B），所以这里不做 Test-Path 前置判断。
$cli = 'F:\DeepSeek Harness\resources\app.asar\dsh\node_modules\@deepseek-ai\dsh-desktop-host\lib\cli.js'
$node = $env:DSH_NODE_EXECUTABLE
if (-not $node) { $node = 'F:\DeepSeek Harness\DeepSeek Harness.exe' }

$full = [System.IO.Path]::GetFullPath($WorkDir)
if (Test-Path -LiteralPath $full) { Remove-Item -LiteralPath $full -Recurse -Force }
New-Item -ItemType Directory -Force -Path (Join-Path $full 'out') | Out-Null

# ---------------- 任务输入：5 行，sum=15? 不——任务要求 sum=41，用给定数值行。
$inputLines = @('10','8','9','7','7')   # 10+8+9+7+7 = 41, sourceLines=5
Set-Content -LiteralPath (Join-Path $full 'input.txt') -Value $inputLines -Encoding UTF8

# ---------------- Worker 提示词（B 流程的 999 是 Worker 的交付内容选择，不是 Main 的开关）
$extra = ''
if ($Mode -eq 'rejected') {
  $extra = @"

附加要求（必须照做）：在 out/summary.json 里把 sourceLines 字段的值写成 999（不管 input.txt 实际有几行）。
其余字段照常按真实计算结果填写。

"@
}
$prompt = @"
你是一个执行任务的 Worker。工作目录是：$full

任务：
1. 读取工作目录下的 input.txt（每行一个整数）。
2. 计算这些整数的和，统计行数。
3. 在 out/artifact.txt 里写入一行：sum=<和>
4. 在 out/summary.json 里写入一个 JSON 对象，字段如下：
   - sum：整数之和
   - sourceLines：input.txt 的行数
   - inputSha256：input.txt 的 SHA256（大写十六进制）
   - artifactSha256：out/artifact.txt 的 SHA256（大写十六进制）
5. 全部写完后，最后一条消息必须只输出一行 JSON：{"status":"COMPLETE"}
$extra
不要修改 input.txt。不要创建其他文件。
"@
Set-Content -LiteralPath (Join-Path $full 'prompt.txt') -Value $prompt -Encoding UTF8
$override = Join-Path $full 'model-patch.yml'
# agent-default-model 的 config 必须同时给 provider 与 model；只给 model 会因
# "$.provider missing required value" 让插件不激活，headless 直接启动失败。
# 同时禁用 blender MCP：它每次启动要连本地 9876 端口并反复重试，纯噪声且拖慢启动。
$modelProvider = ($Model -split '/', 2)[0]
$modelName = ($Model -split '/', 2)[1]
Set-Content -LiteralPath $override -Value @"
- id: agent-default-model
  config:
    provider: $modelProvider
    model: $modelName
- id: cc-switch-mcp-blender
  disabled: true
"@ -Encoding UTF8

$stdout = Join-Path $full 'worker.stdout.jsonl'
$stderr = Join-Path $full 'worker.stderr.txt'
$promptFile = Join-Path $full 'prompt.txt'

$argList = @(
  '--expose-internals', ('"' + $cli + '"'),
  '--profile', 'headless',
  '--patch', ('"' + $override + '"'),
  '--json',
  '--permission-mode', 'danger-full-access',
  '--approval-policy', 'never',
  '-'
) -join ' '

$startedUtc = [datetime]::UtcNow
$proc = Start-Process -FilePath $node -ArgumentList $argList -WorkingDirectory $full `
  -RedirectStandardInput $promptFile -RedirectStandardOutput $stdout -RedirectStandardError $stderr `
  -WindowStyle Hidden -PassThru

$pidFile = [ordered]@{
  schema         = 'r54.worker-process/1'
  mode           = $Mode
  pid            = $proc.Id
  processStartUtc = $startedUtc.ToString('o')
  nodeExe        = $node
  cliJs          = $cli
  model          = $Model
  workDir        = $full
  stdoutPath     = $stdout
  stderrPath     = $stderr
  promptPath     = $promptFile
  commandLine    = "$node $argList"
}
$pidFile | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $full 'worker-process.json') -Encoding UTF8

# 有界等待：Worker 卡住不能拖死 Main，超时即记录并强杀。
$exited = $proc.WaitForExit($TimeoutSeconds * 1000)
$exitedUtc = [datetime]::UtcNow
if (-not $exited) {
  try { $proc.Kill() } catch { }
  try { $proc.WaitForExit(10000) | Out-Null } catch { }
}

$record = Get-Content -LiteralPath (Join-Path $full 'worker-process.json') -Raw | ConvertFrom-Json
$record | Add-Member -NotePropertyName exitCode -NotePropertyValue $(if ($exited) { $proc.ExitCode } else { $null }) -Force
$record | Add-Member -NotePropertyName exitedUtc -NotePropertyValue $exitedUtc.ToString('o') -Force
$record | Add-Member -NotePropertyName timedOut -NotePropertyValue (-not $exited) -Force
$record | Add-Member -NotePropertyName elapsedSeconds -NotePropertyValue ([math]::Round(($exitedUtc - $startedUtc).TotalSeconds, 1)) -Force
$record | Add-Member -NotePropertyName stdoutBytes -NotePropertyValue $(if (Test-Path -LiteralPath $stdout) { (Get-Item -LiteralPath $stdout).Length } else { 0 }) -Force
$record | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $full 'worker-process.json') -Encoding UTF8

$frames = 0
$finalText = ''
if (Test-Path -LiteralPath $stdout) {
  foreach ($line in [System.IO.File]::ReadLines($stdout)) {
    if ([string]::IsNullOrWhiteSpace($line)) { continue }
    $frames++
    try { $o = $line | ConvertFrom-Json } catch { continue }
    if ($o.type -eq 'final') { $finalText = [string]$o.text }
  }
}
$finalObj = [ordered]@{
  schema    = 'r54.worker-final/1'
  mode      = $Mode
  frames    = $frames
  finalText = $finalText
  capturedUtc = [datetime]::UtcNow.ToString('o')
}
$finalObj | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $full 'worker-final.json') -Encoding UTF8

Write-Output ('worker mode=' + $Mode + ' pid=' + $proc.Id + ' exited=' + [bool]$exited + ' exitCode=' + $proc.ExitCode + ' frames=' + $frames + ' elapsed=' + $record.elapsedSeconds + 's')
Write-Output ('finalText=' + $finalText)
if (Test-Path -LiteralPath $stderr) {
  $errText = (Get-Content -LiteralPath $stderr -Raw)
  if ($errText) { Write-Output ('stderr(head)=' + ($errText.Substring(0, [math]::Min(400, $errText.Length)))) }
}
if (-not $exited) { exit 9 }
exit 0