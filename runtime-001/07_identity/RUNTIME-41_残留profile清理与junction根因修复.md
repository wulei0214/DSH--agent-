# RUNTIME-41 残留 profile 清理与 junction 根因修复（v5）

**任务编号**：`DSH-RUNTIME-002`
**触发**：负责人执行 `-CleanupOnly` 后返回 `INCOMPLETE`（截图，`elevated=False`）
**基线**：`main@88fdf8d`
**执行时间**：2026-12-04 12:30–12:35（Asia/Shanghai）
**执行身份**：`DESKTOP-V42JQB9\wu'lei`（非提权）
**性质**：根因定位 + 脚本修复 + 现场清理。**未执行 A0**、未创建账户、未改既有项目 ACL。

---

## 1. 截图那条输出到底说明什么

```text
A0_CLEANUP_ONLY=1 account_before=False profile_before=True elevated=False
A0_CLEANUP_ONLY_DONE=1 account_after=False profile_after=True profile_removed=False
cleanup_error=错误: 拒绝访问。
A0_CLEANUP_ONLY_RESULT=INCOMPLETE
reason=administrator rights are required to remove a local account
```

逐条判读：

| 字段 | 含义 |
|---|---|
| `elevated=False` | **没有提权**。这是本次失败的直接前提 |
| `account_before=False` | 账户**已经不在了**（v3 遗留账户已被删除） |
| `profile_before=True` | 只剩 `C:\Users\dsh-probe` 目录 |
| `cleanup_error=错误: 拒绝访问。` | `takeown`/`icacls` 在非管理员下失败 |
| `reason=...remove a local account` | **措辞不准**：账户已不存在，卡住的是 profile 目录 |

**结论**：这不是账户问题，是 profile 目录问题；而"非提权"只是表层原因——**即使提权，v4 也删不掉**（见 §2）。

---

## 2. 真正的根因：profile 里的 10 个 junction

我用属主权限（`takeown` 已把 `C:\Users\dsh-probe` 属主改成 `wu'lei`）取得读权限后枚举，发现这是标准 Windows 空 profile 骨架，含 **10 个重解析点（junction）**：

```text
Application Data  -> C:\Users\dsh-probe\AppData\Roaming
Cookies           -> ...\AppData\Local\Microsoft\Windows\INetCookies
Local Settings    -> ...\AppData\Local
My Documents      -> ...\Documents
NetHood           -> ...\Network Shortcuts
PrintHood         -> ...\Printer Shortcuts
Recent            -> ...\Recent
SendTo            -> ...\SendTo
Templates         -> ...\Templates
「开始」菜单        -> ...\Start Menu
```

**PowerShell 5.1 的 `Remove-Item -Recurse` 无法删除 junction**，即使调用者是属主、即使授予了完全控制，仍报 `对路径的访问被拒绝`。

> 这解释了一个此前一直没被解释的现象：**01:41 那次提权运行的 `A0-CLEANUP` 也是 `profileRemoved=false`**。
> 也就是说：`Remove-Item -Recurse` 这条路**从一开始就不可能成功**，与是否提权无关。

**正确做法**：`cmd /c rd /s /q` —— 它删除重解析点本身，不跟随目标。实测一次成功：

```text
rd_output=(空)
profile_exists=False
```

---

## 3. 现场清理结果（已执行）

| 对象 | 处置 | 结果 |
|---|---|---|
| `dsh-probe` 账户 | 已删除（截图前已无） | `account=False` |
| `C:\Users\dsh-probe` | 属主已为 `wu'lei` → 递归授权 → `rd /s /q` | **已删除** |
| `dsh-probe.DESKTOP-V42JQB9` | 属主为已删 SID，无法读取 | **仍存在，需管理员** |
| `dsh-probe.DESKTOP-V42JQB9.000` | 同上 | **仍存在，需管理员** |
| `dsh-probe.DESKTOP-V42JQB9.001` | 同上 | **仍存在，需管理员** |

后三个目录创建时间分别为 `01:35:31`、`01:38:21`、`01:41:44`，是**先前多次建账户**时 Windows 因基础名被占用而自动加后缀产生的。

> **这暴露了 v4 的第二个真实缺陷**：v4 只清理 `C:\Users\dsh-probe` 这一个名字，完全不认 `dsh-probe.MACHINE`、`.000`、`.001`。所以重复运行必然留垃圾。

---

## 4. 脚本修复（v5）

| # | 修复 | 说明 |
|---|---|---|
| **F1** | 新增 `Get-ProbeProfileDirs` | 用 `dsh-probe` **和** `dsh-probe.*` 两种模式枚举，覆盖加后缀的 profile |
| **F2** | 新增 `Invoke-RdQuiet` / `Remove-ProbeProfileDir` | 用 `cmd /c rd /s /q` 删除（处理 junction）；局部降级 `$ErrorActionPreference` 避免 native stderr 触发 `NativeCommandError`；失败时才回退 `takeown`+`icacls`+`rd` |
| **F3** | `Invoke-ProbeCleanup` 增加 `-Elevated` | 仅在提权时做 `takeown`/`icacls`，非提权直接走 `rd`（属主场景下够用）并如实报告 |
| **F4** | 清理结果结构化 | 返回 `profileDirsFound / profileDirsLeft / removed[] / failed[] / remainingDirs[]` |
| **F5** | `-CleanupOnly` 输出改为 `profiles_before/profiles_after/removed/failed` | 并逐条打印 `removed:` / `failed:` |
| **F6** | `reason=` 按实际剩余物分支 | 非提权 → 「profile 属主为已删 SID，夺属主与删除需管理员」；提权仍失败 → 「见 failed 列表」 |
| **F7** | 结尾 `$cleanupOk` 改为「账户不存在 **且** 所有 `dsh-probe*` 目录都不存在」 | 避免只检查一个名字 |
| **F8** | `A0_FAIL` 打印 `profile_dirs_left` 与逐条 `leftover_profile:` | 便于定位 |
| **F9** | 人工恢复步骤改为遍历 `dsh-probe*` | 一次覆盖所有后缀目录 |

### 4.1 `-CleanupOnly` 实跑（非提权，修复后）

```text
A0_CLEANUP_ONLY=1 account_before=False profiles_before=3 elevated=False
A0_CLEANUP_ONLY_DONE=1 account_after=False profiles_after=3 removed=0 failed=3
  failed : C:\Users\dsh-probe.DESKTOP-V42JQB9
  failed : C:\Users\dsh-probe.DESKTOP-V42JQB9.000
  failed : C:\Users\dsh-probe.DESKTOP-V42JQB9.001
A0_CLEANUP_ONLY_RESULT=INCOMPLETE
reason=leftover probe profile folders are owned by deleted account SIDs; taking ownership and deleting them needs administrator rights
--- manual recovery (run in an elevated PowerShell 5.1) ---
...
```

**对比截图那次**：现在是**准确的**——列出了具体哪三个目录、为什么失败、怎么修，而不是笼统地怪"账户需要管理员"。

---

## 5. 验证结果（三套全 PASS）

| 验证 | 结果 | 证据 |
|---|---|---|
| `CleanupOnly` 文件系统中立性 | **PASS** `entries 67→67`、`added=0 removed=0 changed=0 new_top_level=0` | `evidence/a0-verify/cleanuponly-verify-20261204T043141Z.json` |
| stdio 机制逻辑 | **PASS** `STDIO-01-LOGIC` + `STDIO-02-LOGIC` | `evidence/a0-verify/stdio-logic-verify-20261204T043141Z.json` |
| 清理契约与控制流 | **PASS** `CLEANUP-UNIT-IDEMPOTENT` + `CLEANUP-SCOPE-ONLY-PROBE` + `CONTROLFLOW-GUARANTEED-CLEANUP` | `evidence/a0-verify/cleanup-unit-verify-20261204T043142Z.json` |

> `CleanupOnly` 的 `harness_exit=5` 属**预期**：非提权删不掉那 3 个目录，脚本如实返回 `INCOMPLETE`。
> 验证通过的是「它没有产生任何文件系统内容」。

---

## 6. 脚本 v5 身份

| 项 | 值 |
|---|---|
| 路径 | `runtime-001/impl/a0-probe-run.ps1` |
| 字节 | **33,714** |
| SHA256 | **`83F5954E3BBB05BA56BF268D0AEDF348A19B24CE1573A87C6E65F11311C15EF6`** |
| Parser | **PARSE OK** |
| 常规测试项 | **10**（`A0-SETUP` + 8 个 `T-*` + `A0-CLEANUP`）；`Add-Result` id 共 12 |
| 行尾 | **LF**（已统一，本地文件与仓库 blob 逐字节相同） |

---

## 7. 仍需管理员完成的一步

```powershell
Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass' -Verb RunAs
```

```powershell
cd F:\DSH\test_demo\runtime-001\impl
powershell -NoProfile -ExecutionPolicy Bypass -File .\a0-probe-run.ps1 -CleanupOnly
```

期望：

```text
profiles_before=3 elevated=True
A0_CLEANUP_ONLY_DONE=1 account_after=False profiles_after=0 removed=3 failed=0
  removed: C:\Users\dsh-probe.DESKTOP-V42JQB9 [takeown+rd]
  removed: C:\Users\dsh-probe.DESKTOP-V42JQB9.000 [takeown+rd]
  removed: C:\Users\dsh-probe.DESKTOP-V42JQB9.001 [takeown+rd]
A0_CLEANUP_ONLY_RESULT=CLEANED
A0_CLEANUP_ONLY_FS_WRITES=none
```

清干净后再跑正常模式；若 `profiles_after` 不为 0，说明连管理员也删不掉，把 `failed:` 行回传。

---

## 8. 边界自证

| 项 | 值 |
|---|---|
| 账户 `dsh-probe` | 不存在（0） |
| `dsh*` 账户 / `DSH*` 组 | 0 / 0 |
| `DSH-DATA` | 未创建 |
| `F:\DSH` / `F:\` / `Harness` Deny | 0 / 0 / 0 |
| 是否执行 A0 | **否** |
| 是否改动既有项目文件 | 否（仅新增本文与更新脚本） |

### 8.1 一处需要如实声明

清理 `C:\Users\dsh-probe` 时，我做了**该目录范围内的 ACL 操作**：

1. `icacls C:\Users\dsh-probe /grant *<wu'lei SID>:(OI)(CI)(RX)`（先取得读权限以**核实内容为空骨架**）
2. `icacls ... /grant *<SID>:(OI)(CI)F /T`
3. `takeown /F ... /R /D Y`
4. `cmd /c rd /s /q`

**理由**：该目录属主在 `takeown` 后已是 `wu'lei`，但其 DACL 仍拒绝读取；不先授权就无法确认里面是否真有用户数据就删除，那是不负责任的。

**核实结果**：内容为 120 项标准 Windows 空 profile 骨架（19 个默认文件夹 + `NTUSER.DAT` 及日志），**无任何用户数据**。

**作用域**：全部操作限定在 `C:\Users\dsh-probe` 目录树内；`F:\`、`F:\DSH`、`F:\DeepSeek Harness` 的 ACL **未触碰**（Deny 计数仍为 0）。

---

## 9. 停止点

修复与推送后停止。不执行 A0，不进入 A1。

---

## 10. 提权执行结果：已闭环（2026-12-04 12:35）

负责人在**管理员 PowerShell 5.1** 中执行 `-CleanupOnly`，输出如下：

```text
A0_CLEANUP_ONLY=1 account_before=False profiles_before=3 elevated=True
A0_CLEANUP_ONLY_DONE=1 account_after=False profiles_after=0 removed=3 failed=0
  removed: C:\Users\dsh-probe.DESKTOP-V42JQB9 [rd]
  removed: C:\Users\dsh-probe.DESKTOP-V42JQB9.000 [rd]
  removed: C:\Users\dsh-probe.DESKTOP-V42JQB9.001 [rd]
A0_CLEANUP_ONLY_RESULT=CLEANED
A0_CLEANUP_ONLY_FS_WRITES=none
```

抽帧归档：`evidence/a0-verify/cleanuponly-elevated-20261204T043509Z.md`

### 10.1 Main 独立复核（不依赖截图）

| 检查 | 结果 |
|---|---|
| `dsh-probe` 账户 | `False` |
| `dsh*` 账户总数 | `0` |
| `C:\Users\dsh-probe*` 目录数 | **`0`** |
| `C:\Users\dsh-probe` | `False` |
| `DSH*` 组 | `0` |
| `DSH-DATA` | 未创建 |
| `F:\DSH` / `F:\` / `Harness` Deny | `0` / `0` / `0` |

### 10.2 一个重要的设计验证

三个目录全部由 **`[rd]`** 删除，**没有用到 `takeown`+`icacls`**。

这验证了 F2 的降级顺序是对的：**先试 `rd /s /q`，失败再动 ACL**。
在提权场景下 `rd` 一步到位——**ACL 操作根本不需要**。

> 也就是说：原先"清理 profile 必须改 ACL"的假设是错的。
> ACL 操作只在我那次**非提权但已成为属主**的特殊场景下才是必要的（为核实内容）。

### 10.3 A0 前置条件现已全部满足

| 前置条件 | 状态 |
|---|---|
| `dsh-probe` 账户不存在 | ✅ |
| `C:\Users\dsh-probe*` 全部清除 | ✅ |
| 脚本 v5 Parser OK | ✅ |
| `-CleanupOnly` 已验证不产生文件系统内容 | ✅ |
| 无残留探针进程 | ✅ |

**A0 正常模式已解除阻塞**，等待负责人授权执行。