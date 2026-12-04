# A0 重启后执行卡（一次性，照做即可）

> 重启前状态已存档：`evidence/a0-verify/pre-reboot-20261204T045137Z.md`
> 脚本版本：v8（43,433 B / `0F6678A2…F2FA`），仓库 `86f9f29`

---

## 第 1 步：重启 Windows

重启会释放 `UsrClass.dat`，这是唯一能让两个残留 profile 变成可删除的条件。

**重启前不需要做任何事**——账户已删除，没有正在运行的探针进程。

---

## 第 2 步：打开管理员 PowerShell

开始菜单搜索 `PowerShell` → 右键 → **以管理员身份运行**。
标题栏应显示「管理员: Windows PowerShell」。

---

## 第 3 步：清理残留（预期 CLEANED）

```powershell
cd F:\DSH\test_demo\runtime-001\impl
powershell -NoProfile -ExecutionPolicy Bypass -File .\a0-probe-run.ps1 -CleanupOnly
```

### 期望输出

```text
A0_CLEANUP_ONLY=1 account_before=False profiles_before=2 elevated=True
A0_CLEANUP_ONLY_DONE=1 account_after=False profiles_after=0 removed=2 failed=0
  removed: C:\Users\dsh-probe [rd]            （或 [Win32_UserProfile]）
  removed: C:\Users\dsh-probe.DESKTOP-V42JQB9 [rd]
A0_CLEANUP_ONLY_RESULT=CLEANED
A0_CLEANUP_ONLY_FS_WRITES=none
```

### 若仍 INCOMPLETE

把 `why :` 开头的行发我。此时若出现 `deferred:` 行，说明 v8 已把它改名成 `a0-stale-*`，可继续第 4 步（命名空间已干净），重启后再删 `a0-stale-*`。

---

## 第 4 步：跑最终闭环 A0（预期 10/10 + CLEANUP PASS）

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\a0-probe-run.ps1
```

### 期望输出

```text
[A0-SETUP] PASS
[T-CROSS-01] PASS
[T-CROSS-02] PASS
[T-CROSS-04] PASS
[T-STDIO-01] PASS
[T-STDIO-02] PASS
[T-JOB-01] PASS
[T-JOB-02] PASS
[T-REC-01] PASS
[A0-CLEANUP] PASS

evidence=F:\DSH\test_demo\runtime-001\evidence\a0-probe\20261204T<...>Z
A0_DONE=1 evidence=F:\DSH\test_demo\runtime-001\evidence\a0-probe\20261204T<...>Z
```

### 三种可能的末行

| 末行 | 含义 | 处置 |
|---|---|---|
| `A0_DONE=1 evidence=...` | **完整闭环**，账户与 profile 都已清 | 发我这一行，我据此提交 A1 审批 |
| `A0_PARTIAL=profile_cleanup_deferred_to_reboot` | 10 项全 PASS，但 profile 又变成 `a0-stale-*` | 发我，A0 仍算通过（功能层面），清理按 §5 收尾 |
| `A0_FAIL=cleanup_incomplete` | profile 仍在 `dsh-probe*` 下 | 发我 `why:` 行 |

> 注意：第 4 步会**新建再删除**一个 profile。若 Windows 又锁住 `UsrClass.dat`，会出现 `A0_PARTIAL`。
> 这不是功能失败——A0 的机制结论由 10 项测试决定，清理是运维问题。

---

## 第 5 步（若出现 a0-stale-*）

```powershell
Get-ChildItem C:\Users -Directory -Force | Where-Object { $_.Name -like 'a0-stale-*' } |
  ForEach-Object { cmd /c "rd /s /q ""$($_.FullName)""" }
Test-Path C:\Users\a0-stale-*      # 期望 False
```

重启后这些目录不再被占用，可直接删。

---

## 回传清单

| 需要回传 | 用于 |
|---|---|
| 第 3 步的 `A0_CLEANUP_ONLY_RESULT=` 行 | 确认清理闭环 |
| 第 4 步的最后 3 行（含 `A0_DONE` / `A0_PARTIAL` / `A0_FAIL`） | 确认 A0 最终结论 |
| 第 4 步证据目录名（`20261204T…Z`） | 我读取并出具 A0 正式结项 |

---

## 我已准备好的东西

- `RUNTIME-38_A1审批材料.md` 已补充 **§7 A0 结项** 与 **§7.3 五条账户池常驻约束**（C-A1-1 ~ C-A1-5）
- 只要第 4 步给出 `A0_DONE` 或 `A0_PARTIAL`，我就把 A0 结项写进正式报告，并把 A1 提交审阅
