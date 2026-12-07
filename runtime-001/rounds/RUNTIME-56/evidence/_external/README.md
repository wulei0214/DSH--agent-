# 外部证据迁入说明（`evidence/_external/`）

本目录是 R56 执行期间落在 Worktree **之外**的证据根 `F:\DSH\tmp\r56-evidence` 的完整迁入副本，
目的是让交付物**自包含**：负责人无需访问 `F:\DSH\tmp` 也能复核每个结论。

## 为什么当初放在仓库外

派发器用「作用域快照 + `git status` 差集」检测 Worker 越界写入。
若把证据目录放正在被检测的 Worktree 内，派发器会把**自己写的证据**误判成 Worker 的越界变更
（R56 实测踩到过：`outOfScope=107`）。所以执行期证据根固定在 Worktree 外。

## 迁入后的目录含义

| 子目录 | 内容 |
|---|---|
| `main-runs/` | 各次 `r56-e2e-*` 运行的 `main-run-summary.json` / `main-events.jsonl` / `attempt-ledger.json` / 每 attempt 的 worker 证据 |
| `final-workspace/` `final-retry/` | 四套测试的最终 `test-output.json` |
| `final-integration/` | **错误用法**的集成运行（未设 `R56_SCENARIO_DIR`，failures=3），保留以对照 |
| `final-ws/` | 早期一次工作区测试输出（与 final-workspace 内容一致，历史留存） |
| `direct-retest/` `sp-probe/` `ab-c1-nocwd/` `ab-c2-cwd/` `selftest5..7/` | 派发器可用性与沙箱边界探针的真实运行证据 |

## 字节一致性

迁入是**逐字节复制**，未做换行/编码转换；`deliverables/RUNTIME-56-EVIDENCE-INDEX.json`
中每条 `sha256` 均对迁入后的文件重新计算，497 条全部一致（0 不符）。

> `final-integration/work/.git` 是测试夹具自建的临时仓库，属于嵌套 git 仓库，
> 已被 `.gitignore` 排除、不纳入版本库。