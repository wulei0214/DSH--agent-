#requires -Version 5.1
<#
  R3 conformance check (deterministic, reproducible).
  Verifies the mechanical consistency requirements A-J from the R3 brief.
  Read-only: reads documents under runtime-001\07_identity and README.md.
  Exit code 0 = all checks PASS, 1 = at least one FAIL.
#>
[CmdletBinding()]
param(
  [string]$RepoRoot = 'F:\DSH\test_demo\draft\gh-sync'
)

$ErrorActionPreference = 'Stop'
$dir = Join-Path $RepoRoot 'runtime-001\07_identity'
$readme = Join-Path $RepoRoot 'README.md'

function Get-Text { param($p) if (Test-Path -LiteralPath $p) { [IO.File]::ReadAllText($p, [Text.Encoding]::UTF8) } else { '' } }

$docs = @{}
foreach ($f in Get-ChildItem -LiteralPath $dir -Filter '*.md') { $docs[$f.Name] = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8) }
$readmeText = Get-Text $readme

$results = New-Object System.Collections.ArrayList
function Add-Result {
  param([string]$Id, [string]$Name, [bool]$Pass, [string]$Detail)
  [void]$results.Add([pscustomobject]@{ Id = $Id; Check = $Name; Result = $(if ($Pass) { 'PASS' } else { 'FAIL' }); Detail = $Detail })
}

# ---------- A: matrix self-consistency ----------
$r21 = $docs['RUNTIME-21_角色目录权限矩阵.md']
$p4ok   = ($r21 -match '\(OI\)\(CI\)\(WD,AD,D\)')
$p1ok   = ($r21 -match '\(OI\)\(CI\)\(F\)')
$badP4  = ($r21 -match '/deny ''DSH-ISOLATED:\(WD,AD,D\)''')
Add-Result 'A1' 'P4 使用 (OI)(CI)(WD,AD,D)' $p4ok 'RUNTIME-21 §5.2'
Add-Result 'A2' 'P1 使用 (OI)(CI)(F)' $p1ok 'RUNTIME-21 §4.2'
Add-Result 'A3' '不存在无继承 P4 命令' (-not $badP4) 'grep /deny DSH-ISOLATED:(WD,AD,D)'
$groupOk = ($r21 -match 'DSH-ISOLATED') -and ($r21 -match 'DSH-WORKERS')
Add-Result 'A4' '两组职责区分存在' $groupOk 'DSH-ISOLATED=父目录/安装目录/根；DSH-WORKERS=worktrees 遍历'

# ---------- B: no stale "can read F:\DSH" ----------
$stale = @()
foreach ($k in $docs.Keys) {
  if ($k -like 'RUNTIME-002-R1*') { continue }   # archival, has banner
  # RUNTIME-31/32 are audit reports: they quote the very patterns being scanned
  if ($k -like 'RUNTIME-31*' -or $k -like 'RUNTIME-32*') { continue }
  $t = $docs[$k]
  if ($t -match '读允许' -and $t -notmatch 'R3 纠错') { $stale += "$k(读允许)" }
  if ($t -match '只读或不可见') { $stale += "$k(只读或不可见)" }
}
Add-Result 'B1' '无「读允许」类旧结论（除纠错说明）' ($stale.Count -eq 0) ($stale -join '; ')

# ---------- C: order/commands/rollback ----------
$hasSeq   = ($r21 -match '## 12\. P1–P4 实施序列')
$hasOrder = ($r21 -match 'P3 → P1/P2 → P4' -or $r21 -match 'P3.*→.*P1.*→.*P4')
$hasRb    = ($r21 -match '/remove:d')
Add-Result 'C1' '存在 P1–P4 唯一实施序列章节' $hasSeq 'RUNTIME-21 §12'
Add-Result 'C2' '顺序 P3→P1/P2→P4 明确' $hasOrder '§12.2'
Add-Result 'C3' '含回滚命令' $hasRb '§12.5'

# ---------- D: PROTECTED_DACL interaction explained ----------
$hasProtected = ($r21 -match 'PROTECTED_DACL') -and ($r21 -match '阻断')
$hasNotInfer  = ($r21 -match '不能仅凭 ACE 列表推断' -or $r21 -match '不能靠枚举父链 ACE 推导')
Add-Result 'D1' '解释 PROTECTED_DACL 阻断继承' $hasProtected '§5.2 / §7'
Add-Result 'D2' '声明不能仅凭 ACE 列表推断' $hasNotInfer '§12.4'

# ---------- E: A4 not reopened ----------
$r23 = $docs['RUNTIME-23_权限变更与回滚审批材料.md']
$a4fixed = ($r23 -match '已裁定：禁止读取') -and ($r23 -notmatch '只读（推荐）/ 不可见')
Add-Result 'E1' 'A4 标记为已裁定禁止读取' $a4fixed 'RUNTIME-23 §7'

# ---------- F: credentials/network consistency ----------
$r26 = $docs['RUNTIME-26_Worker模型凭据与网络边界设计.md']
$noForce = ($r26 -match '不是强制网络隔离') -and ($r26 -match '当前\*\*没有任何强制网络隔离\*\*|没有任何强制网络隔离')
$netUnverified = ($r26 -match 'UNVERIFIED')
Add-Result 'F1' '明确 baseURL/环境变量非强制隔离' $noForce 'RUNTIME-26 §11.5/§11.6'
Add-Result 'F2' '网络项标注 UNVERIFIED' $netUnverified '§11.5'

# ---------- G: crash recovery stays BLOCKED ----------
$hasDoc = Test-Path -LiteralPath (Join-Path $dir 'RUNTIME-30_Worker生命周期保护与崩溃回收设计.md')
$r30 = Get-Text (Join-Path $dir 'RUNTIME-30_Worker生命周期保护与崩溃回收设计.md')
$blocked = ($r30 -match 'B-3.*BLOCKED|BLOCKED.*B-3') -or ($r30 -match '\*\*BLOCKED\*\*')
$noFakePass = -not ($r30 -match 'Main 崩溃.*\*\*PASS\*\*')
Add-Result 'G1' '存在崩溃回收设计文档' $hasDoc 'RUNTIME-30'
Add-Result 'G2' 'B-3 保持 BLOCKED' $blocked 'RUNTIME-30 §6'
Add-Result 'G3' '未把崩溃回收写成 PASS' $noFakePass 'RUNTIME-30 §0'

# ---------- H: no fake PASS in test plan ----------
$r22 = $docs['RUNTIME-22_OS级隔离负向测试计划.md']
$t32 = ($r22 -match 'T32') -and ($r22 -match 'T39')
$notRun = ($r22 -match 'NOT RUN')
Add-Result 'H1' '测试计划含 T32–T39（A4 专项）' $t32 'RUNTIME-22 §13'
Add-Result 'H2' '未执行项标注 NOT RUN' $notRun '§13'

# ---------- I: A1-A8 unique ----------
$a1a8 = ($r23 -match 'A1–A8 唯一审批清单') -and ($r23 -match '\*\*A8\*\*')
$noOptionA4 = -not ($r23 -match 'A4\*\* \|.*只读')
Add-Result 'I1' 'A1–A8 唯一清单存在' $a1a8 'RUNTIME-23 §7'
Add-Result 'I2' 'A4 未作为选项' $noOptionA4 '§7'

# ---------- J: baseline consistency ----------
$base = 'main@273fade'
$mis = @()
foreach ($k in $docs.Keys) {
  if ($k -like 'RUNTIME-002-R1*') { continue }  # archival
  if ($docs[$k] -notmatch [regex]::Escape($base) -and $docs[$k] -match '\*\*基线\*\*') { $mis += $k }
}
Add-Result 'J1' '非归档文档基线统一 main@273fade' ($mis.Count -eq 0) ($mis -join '; ')

# ---------- output ----------
$results | Format-Table -AutoSize | Out-String -Width 200 | Write-Output
$fail = @($results | Where-Object { $_.Result -eq 'FAIL' })
Write-Output ("TOTAL=" + $results.Count + " PASS=" + (@($results | Where-Object { $_.Result -eq 'PASS' }).Count) + " FAIL=" + $fail.Count)
if ($fail.Count -gt 0) { exit 1 } else { exit 0 }
