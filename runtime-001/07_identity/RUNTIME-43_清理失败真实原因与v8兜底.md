# RUNTIME-43 清理失败真实原因（UsrClass.dat 锁定）与 v8 兜底

**任务编号**：`DSH-RUNTIME-002`
**触发**：负责人提权执行 `-CleanupOnly`（v7），首次拿到真实失败原因
**基线**：`main@9d8fa81`
**执行时间**：2026-12-04 12:44–12:50（Asia/Shanghai）
**执行身份**：`DESKTOP-V42JQB9\wu'lei`（非提权）
**性质**：根因确认 + 兜底策略。**未执行 A0**、未创建账户、未改既有项目 ACL。

---

## 1. 拿到真实错误了

负责人提权运行 v7，输出：

```text
A0_CLEANUP_ONLY=1 account_before=False profiles_before=2 elevated=True
A0_CLEANUP_ONLY_DONE=1 account_after=False profiles_after=2 removed=0 failed=2
  why : cim    | C:\Users\dsh-probe.DESKTOP-V42JQB9 | Loaded=True ; 另一个程序正在使用此文件，进程无法访问。
  why : cim    | C:\Users\dsh-probe | Loaded=True ; 另一个程序正在使用此文件，进程无法访问。
  why : folder | C:\Users\dsh-probe | rd: folder still present ; rd after takeown+icacls: folder still present ; Remove-Item: 文件"UsrClass.dat"正由另一进程使用，因此该进程无法访问此文件。
  why : folder | C:\Users\dsh-probe.DESKTOP-V42JQB9 | ... 文件"UsrClass.dat"正由另一进程使用 ...
A0_CLEANUP_ONLY_RESULT=INCOMPLETE
reason=some profile folders could not be removed even when elevated (see failed list above)
```

### 1.1 结论

| 判读 | 说明 |
|---|---|
| **不是权限问题** | `takeown` + `icacls` 都执行了，ACL 侧已无阻碍 |
| **不是 junction 问题** | junction 已在 v5 由 `rd /s /q` 解决 |
| **不是 hive 未卸载** | `HKU\<SID>` 已不存在 |
| **是 `UsrClass.dat` 被占用** | `HKU\<SID>_Classes` 对应的文件仍被系统进程持有 |

`UsrClass.dat` 是每用户的 **class 注册表 hive**（`HKU\<SID>_Classes`）。账户被删除后，Windows 仍把它保持在占用状态直到**下次启动**——`Win32_UserProfile.Delete()` 也返回 `另一个程序正在使用此文件`。

> 这与「权限不足」是两件完全不同的事。
> v4~v6 的所有"清理失败"其实是同一个 OS 行为，只是错误被吞掉，导致一直在权限方向上找原因。

---

## 2. 已确认的事实链

| 证据 | 结论 |
|---|---|
| `Administrators:FullControl`、无 Deny、`owner=wu'lei` | ACL 无阻碍 |
| `Win32_UserProfile.Loaded=True`，但 `HKU\<SID>` 不存在 | 主 hive 已卸，`_Classes` 未释放 |
| `Remove-Item` 明确报 `UsrClass.dat 正由另一进程使用` | 文件级占用，非 ACL |
| v5 曾用 `rd` 成功删除 3 个 `Loaded=False` 的目录 | 只要不被占用就能删 |

---

## 3. v8 兜底：改名出命名空间 + 显式 DEFERRED

既然本次启动内无法删除，v8 做两件正确的事：

| # | 处理 | 目的 |
|---|---|---|
| **I1** | 删除全部策略失败后，**把目录改名**为 `a0-stale-<UTC戳>-<原名>` | ① 不再与 `dsh-probe*` 冲突，后续运行不会再生出 `.000/.001` ② 重启后一眼可见、可直接删 ③ 仍不改动目录内容 |
| **I2** | 新增 `Get-StaleProfileDirs`，识别 `a0-stale-*` | 与"活 profile"区分 |
| **I3** | `-CleanupOnly` 新增结果 `DEFERRED_TO_REBOOT`（exit 7） | 语义准确：不是 CLEANED，也不是 INCOMPLETE |
| **I4** | 正常模式新增 `A0_PARTIAL=profile_cleanup_deferred_to_reboot`（exit 7） | **不打印 `A0_DONE`**，避免把"延迟清理"伪装成成功 |
| **I5** | 输出 `deferred:` 行，指明需重启后删除 | 可操作 |

### 3.1 语义边界（重要）

| 状态 | 含义 |
|---|---|
| `CLEANED` / `A0_DONE=1` | 账户与所有 `dsh-probe*` 目录都已不存在 |
| `DEFERRED_TO_REBOOT` / `A0_PARTIAL` | 账户已删、`dsh-probe*` 命名空间已清空，但目录被改名为 `a0-stale-*` 留待重启删除 |
| `INCOMPLETE` / `A0_FAIL` | 目录仍在 `dsh-probe*` 下，或账户仍存在 |

三者互不冒充。

---

## 4. 脚本 v8 身份

| 项 | 值 |
|---|---|
| 路径 | `runtime-001/impl/a0-probe-run.ps1` |
| 字节 | **43,433** |
| SHA256 | **`0F6678A2701E9059FBC531710982F30E38F46F5968A9034B36EDFC8C8EA7F2FA`** |
| Parser | **PARSE OK** |
| 清理契约验证 | `CLEANUP-UNIT-IDEMPOTENT` / `CLEANUP-SCOPE-ONLY-PROBE` / `CONTROLFLOW-GUARANTEED-CLEANUP` 均 **PASS** |

---

## 5. 下一步（两条路，任选）

### 路线 A（推荐，最省事）

1. **重启一次**（释放 `UsrClass.dat`）
2. 管理员 PowerShell 5.1：

```powershell
cd F:\DSH\test_demo\runtime-001\impl
powershell -NoProfile -ExecutionPolicy Bypass -File .\a0-probe-run.ps1 -CleanupOnly
```

预期 `profiles_before=2`（`dsh-probe` + `.DESKTOP-V42JQB9`）→ `removed=2` → `RESULT=CLEANED`（登录后它们不再被占用）。
3. 再跑一次 A0 正常模式，拿「10 项全 PASS + `A0-CLEANUP` PASS」闭环证据。

> 注意：重启后目录名仍是 `dsh-probe*`（v8 只在"删不掉"时才改名），所以能被 `-CleanupOnly` 正常处理。

### 路线 B（不重启）

管理员运行 v8 的 `-CleanupOnly`：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\a0-probe-run.ps1 -CleanupOnly
```

预期 `RESULT=DEFERRED_TO_REBOOT`、`deferred: C:\Users\dsh-probe (renamed a0-stale-*, delete after reboot)`。
此时 `dsh-probe*` 命名空间已干净，**可以再跑 A0**（不会再产生 `.001`），只是要记得重启后删掉 `a0-stale-*`。

---

## 6. 对 A1 设计的影响（必须记录）

这条 OS 行为不是"脚本没写好"，而是一个**真实的设计约束**：

> **「每次任务建一个临时账户、用完即删」在 Windows 上会留下难以即时清理的 profile。**

因此 A1 的账户模型应当：

| 建议 | 理由 |
|---|---|
| **账户池常驻**，而不是每任务建删 | 避免反复产生被占用 profile |
| 只删"任务目录"，不删"账户与 profile" | profile 只在回收站式清理时移除 |
| 若要删除账户，安排在**重启前/维护窗口** | 否则必然留下 `UsrClass.dat` 锁定的目录 |
| 槽位账户数固定（首期 2 Worker + 1 Reviewer） | 与 `RUNTIME-34` 的 3 账户裁定一致 |

> 这一点写进 A1 审批材料，比事后解释更有价值。

---

## 7. 边界自证

| 项 | 值 |
|---|---|
| `dsh-probe` 账户 | 不存在 |
| `dsh-probe*` profile 目录 | 2（`UsrClass.dat` 锁定，本启动内不可删） |
| `a0-stale-*` 目录 | 0（尚未执行 v8 提权运行） |
| `DSH*` 组 / `DSH-DATA` | 0 / 未创建 |
| `F:\DSH` / `F:\` / `Harness` Deny | 0 / 0 / 0 |
| 本轮是否执行 A0 | **否** |
| 是否改既有项目文件 | 否 |

---

## 8. 停止点

修复推送后停止。等负责人选择路线 A 或 B。
A0 的功能结论已经**两轮独立复现（10/10 PASS）**，清理闭环是唯一待办，且不阻塞 A1 的机制判断。
