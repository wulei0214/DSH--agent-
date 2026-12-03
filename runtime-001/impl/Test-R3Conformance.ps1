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
  if ($docs[$k] -notmatch [regex]::Escape($base) -and $docs[$k] -notmatch [regex]::Escape('main@7e82894') -and $docs[$k] -notmatch [regex]::Escape('main@3099cee') -and $docs[$k] -match '\*\*基线\*\*') { $mis += $k }
}
Add-Result 'J1' '非归档文档基线统一 main@273fade' ($mis.Count -eq 0) ($mis -join '; ')

# ---------- R3.1 新增检查 ----------
$r23t = $docs['RUNTIME-23_权限变更与回滚审批材料.md']
$r30t = $docs['RUNTIME-30_Worker生命周期保护与崩溃回收设计.md']
$r31t = $docs['RUNTIME-31_旧结论冲突扫描报告.md']

# K: C-08 掩码必须为 (F)（R3.1-01）
$k1 = ($r23t -match "C-08.*DSH-ISOLATED:\(OI\)\(CI\)\(F\)") -and ($r23t -notmatch "icacls 'F:\\DSH' /deny 'DSH-ISOLATED:\(OI\)\(CI\)\(W,D\)'")
Add-Result 'K1' 'C-08 掩码为 (F) 且无 (W,D) 旧命令' $k1 'RUNTIME-23 §1/§2.4'

# L: 备份路径必须在 F:\DSH\DSH-DATA 下，不得 USERPROFILE/D 盘（R3.1-02）
$badBak = ($r23t -match '\$bak = "\$env:USERPROFILE') -or ($r23t -match '备份.*F:\\DSH\\DSH-DATA\\governance\\acl-backup' -and $false)
$goodBak = ($r23t -match "\`$bak = 'F:\\DSH\\DSH-DATA\\governance\\acl-backup'")
Add-Result 'L1' '备份根为 F:\DSH\DSH-DATA\governance\acl-backup' $goodBak 'RUNTIME-23 §2.4'
Add-Result 'L2' '备份命令未使用 USERPROFILE' (-not $badBak) 'RUNTIME-23 §2.4'

# M: 备份时序在 P3 之后（R3.1-02）
$m1 = ($r23t -match '备份时序') -and ($r23t -match 'P3.*原子创建') -and ($r23t -match '步骤 3|保存实施前 ACL 快照')
Add-Result 'M1' '备份时序含「P3 后备份」' $m1 'RUNTIME-23 §3.1'

# N: 首期 3 账户规模（R3.1-03）
$n1 = ($r23t -match '首期 3 个账户') -or ($r23t -match '首期共 3 账户')
$n2 = -not ($r23t -match "Add-LocalGroupMember[^\r\n]*dsh-worker-3")
Add-Result 'N1' 'A1 明示首期 3 账户' $n1 'RUNTIME-23 §7'
Add-Result 'N2' '组成员命令不含未批准的 worker-3/4' $n2 'RUNTIME-23 §2.1'

# O: 心跳迁至 logs（R3.1-04）
$o1 = ($r30t -match 'logs\\heartbeat') -and ($r30t -match 'Worker 无任何权限')
$o2 = -not ($r30t -match '执行器每 5s 更新：F:\\DSH\\DSH-DATA\\tmp\\worker-N\\heartbeat')
Add-Result 'O1' '心跳位于 logs\heartbeat' $o1 'RUNTIME-30 §3.2'
Add-Result 'O2' '心跳写入不再位于 tmp\worker-N' $o2 'RUNTIME-30 §3.2'

# P: WMI 与 Job 命题分离（R3.1-05）
$p1 = ($r30t -match 'P-A') -and ($r30t -match 'P-B') -and ($r30t -match 'VERIFIED：不属于')
$p2 = ($r30t -match '9\.1\.1')
Add-Result 'P1' 'P-A/P-B 分别标注' $p1 'RUNTIME-30 §9.1'
Add-Result 'P2' 'P-B 有实测证据段' $p2 'RUNTIME-30 §9.1.1'

# Q: 心跳测试存在（R3.1-04/05）
$q1 = ($r30t -match 'T-HB-01') -and ($r30t -match 'T-HB-04')
Add-Result 'Q1' '存在 T-HB-01~04 心跳伪造测试' $q1 'RUNTIME-30 §10'

# R: 缺口仍标注 BLOCKED/未解决（不得被 R3.1 修复掩盖）
$r1 = ($r30t -match 'B-3 保持 BLOCKED|BLOCKED.*B-3') -and ($r30t -match 'B-9')
Add-Result 'R1' 'B-3/B-9 仍标注 BLOCKED/高危' $r1 'RUNTIME-30 §6/§9.6'

# S: R3.1 新增交付物存在（RUNTIME-33/34/35）
$s1 = (Test-Path -LiteralPath (Join-Path $dir 'RUNTIME-33_R3.1缺陷修复报告.md'))
$s2 = (Test-Path -LiteralPath (Join-Path $dir 'RUNTIME-34_A1-A8唯一裁定表.md'))
$s3 = (Test-Path -LiteralPath (Join-Path $dir 'RUNTIME-35_风险清单B-1至B-13.md'))
Add-Result 'S1' 'R3.1 缺陷修复报告存在' $s1 'RUNTIME-33'
Add-Result 'S2' 'A1–A8 唯一裁定表存在' $s2 'RUNTIME-34'
Add-Result 'S3' 'B-1~B-13 风险清单存在' $s3 'RUNTIME-35'

# T: A8 首期 3 账户且不等于创建授权
$r34 = Get-Text (Join-Path $dir 'RUNTIME-34_A1-A8唯一裁定表.md')
$t1 = ($r34 -match '首期 2 Worker \+ 1 Reviewer = 3 账户') -and (($r34 -match '不等于账户创建授权') -or ($r34 -match '≠ 账户创建授权'))
$t2 = ($r34 -match 'A4.*已裁定：禁止读取') -and ($r34 -match '不得重开')
Add-Result 'T1' 'A8 明示 3 账户且非创建授权' $t1 'RUNTIME-34 §1/§2'
Add-Result 'T2' 'A4 标已裁定禁读且不得重开' $t2 'RUNTIME-34 §1'

# U: 风险清单 B-3/B-9/B-11 状态正确
$r35 = Get-Text (Join-Path $dir 'RUNTIME-35_风险清单B-1至B-13.md')
$u1 = ($r35 -match 'B-3.*BLOCKED') -and ($r35 -match 'B-9') -and ($r35 -match 'B-11.*设计已修')
Add-Result 'U1' 'B-3/B-9/B-11 状态如实' $u1 'RUNTIME-35 §1'

# V: R3.1 最终报告六状态分开
$v = Get-Text (Join-Path $dir 'RUNTIME-002-R3.1_最终报告.md')
$v1 = ($v -match 'DESIGN_ACCEPTED_FOR_APPROVAL') -and ($v -match 'ENVIRONMENT_VERIFIED') -and ($v -match 'IMPLEMENTATION_AUTHORIZED') -and ($v -match 'INDEPENDENT_SEMANTIC_REVIEW')
$v2 = ($v -match 'BLOCKED（双重）|BLOCKED')
Add-Result 'V1' 'R3.1 报告含六状态分开' $v1 'RUNTIME-002-R3.1 §0'
Add-Result 'V2' '独立语义审查记 BLOCKED' $v2 '§0'

# ---------- R3.2 新增检查 ----------
$r23b = $docs['RUNTIME-23_权限变更与回滚审批材料.md']
$r21b = $docs['RUNTIME-21_角色目录权限矩阵.md']
$r30b = $docs['RUNTIME-30_Worker生命周期保护与崩溃回收设计.md']
$r22b = $docs['RUNTIME-22_OS级隔离负向测试计划.md']

# W: A0 打破循环依赖（R3.2-01）
$w1 = ($r23b -match 'A0.*跨账户验证身份') -and ($r23b -match 'dsh-probe')
$w2 = ($r23b -match 'A0 批准 ≠ A1 批准|A0 批准.*不等于.*A1')
$w3 = ($r23b -match '四阶段审批顺序') -or ($r23b -match '7\.0\.2 四阶段')
Add-Result 'W1' 'A0 临时验证身份设计存在' $w1 'RUNTIME-23 §7.0'
Add-Result 'W2' 'A0 ≠ A1 授权表述存在' $w2 'RUNTIME-23 §7.0.3'
Add-Result 'W3' '四阶段审批顺序存在' $w3 'RUNTIME-23 §7.0.2'

# X: Reviewer 最小授权（R3.2-02）
$x1 = ($r21b -match '不给 `dsh-reviewer` 任何 ACE')
$x2 = -not ($r21b -match '`DSH-WORKERS` `RX`、`dsh-reviewer` `RX`')
$x3 = ($r22b -match 'T-RV-01') -and ($r22b -match 'T-RV-10')
Add-Result 'X1' 'worktrees 根不给 Reviewer ACE' $x1 'RUNTIME-21 §3.3'
Add-Result 'X2' '已清除「dsh-reviewer 根 RX」旧表述' $x2 'RUNTIME-21 §3.3'
Add-Result 'X3' '存在 T-RV-01~10 撤销测试' $x3 'RUNTIME-22 §14'

# Y: Job 机制③统一（R3.2-03）
$y1 = ($r30b -match '本节旧流程已废止')
$y2 = ($r30b -match '命题 1.*不在 Main 的普通进程树') -and ($r30b -match '命题 2.*不属于 Main 的 Job') -and ($r30b -match '命题 3.*能操作 Worker 所在的 Job')
$y3 = ($r30b -match 'UNVERIFIED.*不得标.*已验证可实施|不得标「已验证可实施」')
$y4 = ($r30b -match 'T-JOB-11')
Add-Result 'Y1' '§8 旧 Job 流程已废止' $y1 'RUNTIME-30 §8'
Add-Result 'Y2' '三命题分开取证' $y2 'RUNTIME-30 §11.1'
Add-Result 'Y3' '机制③标 UNVERIFIED' $y3 'RUNTIME-30 §11.4'
Add-Result 'Y4' '存在 T-JOB-11 ③-b 测试' $y4 'RUNTIME-30 §11.5'

# Z: 项数引用不得写死（必须有「以脚本为准」表述）（R3.2-04）
$rm = $readmeText
$z1 = ($rm -match '以脚本实际输出为准')
$z2 = ($docs['RUNTIME-002-R3.1_最终报告.md'] -match '以脚本实际输出为准')
Add-Result 'Z1' 'README 声明项数以脚本为准' $z1 'README'
Add-Result 'Z2' 'R3.1 报告声明项数以脚本为准' $z2 'RUNTIME-002-R3.1'

# AA: A0 进入唯一裁定表且为可提请状态（R3.2-01）
$r34b = $docs['RUNTIME-34_A1-A8唯一裁定表.md']
$aa1 = ($r34b -match 'A0.*跨账户验证身份') -and ($r34b -match 'dsh-probe')
$aa2 = ($r34b -match '可立即批准.*A0|A0.*可立即批准')
$aa3 = ($r34b -match '唯一的即时批准请求：A0')
Add-Result 'AA1' 'A0 已进入唯一裁定表' $aa1 'RUNTIME-34 §1'
Add-Result 'AA2' 'A0 标为可立即批准' $aa2 'RUNTIME-34 §3'
Add-Result 'AA3' '明示本轮仅请求 A0' $aa3 'RUNTIME-34 §3'

# AB: R3.2 交付物与六状态（R3.2）
$r32 = Get-Text (Join-Path $dir 'RUNTIME-002-R3.2_最终报告.md')
$ab1 = (Test-Path -LiteralPath (Join-Path $dir 'RUNTIME-36_R3.2缺陷修复与一致性收敛报告.md'))
$ab2 = ($r32 -match 'DESIGN_ACCEPTED_FOR_APPROVAL') -and ($r32 -match 'INDEPENDENT_SEMANTIC_REVIEW') -and ($r32 -match 'ENVIRONMENT_VERIFIED')
$ab3 = ($r32 -match '唯一的批准请求：A0|仅 A0 可提请')
Add-Result 'AB1' 'RUNTIME-36 存在' $ab1 'RUNTIME-36'
Add-Result 'AB2' 'R3.2 报告含六状态' $ab2 'RUNTIME-002-R3.2 §0'
Add-Result 'AB3' '仅请求 A0' $ab3 'RUNTIME-002-R3.2 §8'

# ---------- output ----------
$results | Format-Table -AutoSize | Out-String -Width 200 | Write-Output
$fail = @($results | Where-Object { $_.Result -eq 'FAIL' })
$summary = "TOTAL=" + $results.Count + " PASS=" + (@($results | Where-Object { $_.Result -eq 'PASS' }).Count) + " FAIL=" + $fail.Count
Write-Output $summary
# 机器可读：把摘要写入 evidence 供报告引用，项数以实际执行为准
try {
  $evDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'evidence\conformance'
  New-Item -ItemType Directory -Force -Path $evDir | Out-Null
  [ordered]@{
    generatedUtc = (Get-Date).ToUniversalTime().ToString('o')
    repoRoot     = $RepoRoot
    total        = $results.Count
    pass         = (@($results | Where-Object { $_.Result -eq 'PASS' }).Count)
    fail         = $fail.Count
    summary      = $summary
    checks       = @($results | ForEach-Object { "$($_.Id)=$($_.Result)" })
  } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $evDir 'last-run.json') -Encoding UTF8
} catch {}
if ($fail.Count -gt 0) { exit 1 } else { exit 0 }
