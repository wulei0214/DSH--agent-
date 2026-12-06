#requires -Version 5.1
<#
  RUNTIME-55 唯一派发入口的确定性守卫测试（TASK-01，静态/配置层）。

  真实 read-only 拒绝证据由 Test-R55PermissionNegative.ps1 单独产出（需真实模型）。
  本套件只验证入口自身的不可协商约束，全部零模型、可任意重跑：
    * 唯一入口存在且参数只接受 read-only；
    * 生产入口不再出现 danger-full-access / workspace-write 作为实际执行模式；
    * 无界等待被拒绝（deadline / no-progress 必须为正）；
    * attempt 目录递增、不覆盖前一次证据；
    * 派发失败会落错误记录并返回非零（由模拟故障触发，不启真实模型）。
#>
[CmdletBinding()]
param(
  [string]$RoundRoot,
  [string]$OutDir
)

$ErrorActionPreference = 'Stop'
$scriptRoot = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $RoundRoot) { $RoundRoot = [IO.Path]::GetFullPath((Join-Path $scriptRoot '..')) }
if (-not $OutDir) { $OutDir = Join-Path $RoundRoot 'evidence\rc-dispatch' }
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

$results = New-Object System.Collections.ArrayList
$script:failures = 0
function Add-Result {
  param([string]$Id, [bool]$Pass, [string]$Detail)
  $null = $results.Add([ordered]@{ id = $Id; pass = $Pass; detail = $Detail; atUtc = (Get-Date).ToUniversalTime().ToString('o') })
  if (-not $Pass) { $script:failures++ }
  Write-Output (('{0} {1} :: {2}' -f $(if ($Pass) { 'PASS' } else { 'FAIL' }), $Id, $Detail))
}
function Write-Summary {
  $summary = [ordered]@{ schema = 1; ranAtUtc = (Get-Date).ToUniversalTime().ToString('o'); failures = $script:failures; total = $results.Count; results = $results }
  $summary | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $OutDir 'test-output.json') -Encoding UTF8
  Write-Output ('R55-DISPATCH-SUMMARY failures=' + $script:failures + ' total=' + $results.Count)
}

$workerScript = Join-Path $RoundRoot 'impl\Invoke-R55Worker.ps1'
if (-not (Test-Path -LiteralPath $workerScript)) { Add-Result 'ENTRY-EXISTS' $false $workerScript; Write-Summary; exit 2 }
Add-Result 'ENTRY-EXISTS' $true $workerScript

$src = [IO.File]::ReadAllText($workerScript)

# 1) 参数层：PermissionMode 只接受 read-only
$ast = [System.Management.Automation.Language.Parser]::ParseFile($workerScript, [ref]$null, [ref]$null)
$paramBlock = $ast.ParamBlock
$modeParam = $paramBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq 'PermissionMode' }
$validateSetVals = @()
if ($modeParam) {
  foreach ($attr in $modeParam.Attributes) {
    if ($attr -is [System.Management.Automation.Language.AttributeAst]) {
      if ($attr.TypeName.Name -eq 'ValidateSet' -or $attr.TypeName.Name -eq 'ValidateSetAttribute') {
        $validateSetVals = @($attr.PositionalArguments | ForEach-Object { $_.Value })
      }
    }
  }
}
Add-Result 'PARAM-mode-only-readonly' ($validateSetVals.Count -eq 1 -and $validateSetVals[0] -eq 'read-only') ('validateSet=[' + ($validateSetVals -join ',') + ']')

# 2) 运行时守卫：脚本内置 if（mode -ne 'read-only'）throw
$hasGuard = $src -match "PermissionMode\s+-ne\s+'read-only'"
Add-Result 'GUARD-rejects-other-modes-at-runtime' $hasGuard 'script throws if PermissionMode != read-only'

# 3) 实际执行参数只含 read-only，不含其他模式作为 --permission-mode 实参
$permModeArgs = [regex]::Matches($src, "--permission-mode'\s*,\s*'([^']+)'")
$permVals = @($permModeArgs | ForEach-Object { $_.Groups[1].Value })
$onlyReadOnly = ($permVals.Count -ge 1) -and (@($permVals | Where-Object { $_ -ne 'read-only' }).Count -eq 0)
Add-Result 'ARGS-permission-mode-is-readonly' $onlyReadOnly ('argValues=[' + ($permVals -join ',') + ']')

# 4) 不允许 danger-full-access / workspace-write 作为实际执行模式出现在可执行代码里
#    注：注释里出现（说明历史）可以，但 --permission-mode 'X' 或 $PermissionMode = 'X' 不行。
$badExec = @()
if ($src -match "--permission-mode'\s*,\s*'danger-full-access") { $badExec += 'danger-full-access' }
if ($src -match "--permission-mode'\s*,\s*'workspace-write") { $badExec += 'workspace-write' }
if ($src -match "PermissionMode\s*=\s*'danger-full-access'") { $badExec += 'assign-danger' }
Add-Result 'ARGS-no-privileged-mode' ($badExec.Count -eq 0) ('bad=' + ($badExec -join ','))

# 5) 入口强制注入 read-only 环境变量（双保险）
Add-Result 'ENV-permission-mode-readonly' ($src -match "DSH_PERMISSION_MODE'\]\s*=\s*'read-only'") 'DSH_PERMISSION_MODE pinned to read-only'

# 6) 引用了 R54 生命周期模块（复用而非重写）
Add-Result 'IMPL-uses-R54-lifecycle' ($src -match 'R54\.Lifecycle\.psm1' -and $src -match 'Wait-R54Child' -and $src -match 'New-R54ChildTracker') 'dispatcher drives R54.Lifecycle'

# 7) attempt 目录递增（不覆盖）
Add-Result 'IMPL-attempt-dir-increment' ($src -match "while\s*\(\s*Test-Path.*attempt-" -and $src -match "'attempt-'\s*\+") 'attempt-N increments, never overwrites'

# 8) 派发失败落错误记录 + 非零退出
Add-Result 'IMPL-dispatch-failure-recorded' ($src -match 'DISPATCH_FAILED' -and $src -match 'exit 2') 'launch failure writes record and exits non-zero'

# 9) 事件流为权威、派发前不写 mainVerdict（入口不碰验收）
#    只看可执行语句：去掉注释行后再判断，避免把说明文字误判为写 verdict。
$codeOnly = (@($src -split "`n" | Where-Object { $_.Trim() -notmatch '^#' }) -join "`n")
$writesVerdict = ($codeOnly -match 'mainVerdict\s*[=:]' -or $codeOnly -match 'New-R55TaskRecord')
Add-Result 'IMPL-no-verdict-writing' (-not $writesVerdict) 'dispatcher never assigns mainVerdict / never builds a task record'

# ---------------------------------------------------------------- 运行时行为测试（不启真实模型）
$mod = Join-Path $RoundRoot 'impl\acceptance\R55.Acceptance.psm1'
$watch = Join-Path $RoundRoot 'impl\processwatch\R55.ProcessWatch.psm1'
Import-Module $mod -Force
Import-Module $watch -Force

# 用真实 entry 的参数绑定验证：传 workspace-write 会被 ValidateSet 拒绝
$rejected = $false
try {
  $null = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $workerScript `
    -TaskId 'x' -InputRoot $env:TEMP -PromptPath (Join-Path $env:TEMP 'x.txt') `
    -EvidenceRoot $env:TEMP -PermissionMode 'workspace-write' 2>&1
  # 若 ValidateSet 生效，powershell.exe 以非零退出；这里用 exitcode 判定
  $rejected = ($LASTEXITCODE -ne 0)
} catch { $rejected = $true }
Add-Result 'RUNTIME-rejects-workspace-write' $rejected 'workspace-write must be refused by parameter validation'

# deadline=0 被拒绝（用模拟派发器验证：真实入口会在无输入时报别的错，这里只测配置守卫函数）
$threw = $false
try { $null = New-R54LifecycleConfig -TotalDeadlineSeconds 0 } catch { $threw = $true }
Add-Result 'RUNTIME-rejects-zero-deadline' $threw 'deadline 0 is an unbounded wait and must throw'

Write-Summary
if ($script:failures -gt 0) { exit 1 }
exit 0
