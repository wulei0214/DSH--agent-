# R54 事件流与证据归档接口约定（Worker-3）

实现路径：`runtime-001/rounds/RUNTIME-54/impl/evidence/R54.Evidence.psm1`

## 必需导出函数

### `New-R54EventStream`
参数：`Path`、`RunId`、`DerivedFrom`（可空）。

返回流对象；创建目录；**不得重写已有非空权威流**。

### `Add-R54AuthoritativeEvent`
参数：`Stream`、`EventType`、`Status`、`TaskId`、`AgentId`、`EvidencePath`、`Sha256`、`Fields`、`NowUtc`。

每事件唯一 `eventId`、单调 `sequence`、UTC 时间、`prevHash`、`eventHash`；追加写。事件字段为 `timestampUtc`，禁止把文件 mtime 当事件时间。路径必须可解析，或写入路径映射。

### `Add-R54PathMapping`
参数：`Stream`、`OldPath`、`NewPath`、`Reason`、`NowUtc`。

写 `PATH_MAPPING` 事件；目录改名后所有旧路径可通过映射解析。

### `Complete-R54EventStream`
参数：`Stream`、`NowUtc`。

追加明确 `EVENT_STREAM_FINALIZED` 最终写入记录，含事件数、最后 eventId/hash；此后拒绝追加。

### `Copy-R54DerivedEvents`
参数：`SourceStream`、`DestinationPath`、`Reason`。

只生成派生文件，保留原 eventId/hash，并写 `DERIVED-MANIFEST.json`（源流路径/SHA256、复制区间、派生性质）；**不得把复制切片当独立事件**。

### `Resolve-R54EventEvidencePath`
参数：`Event`、`PathMappings`、`PackageRoot`。

优先原路径；失效则按映射解析；包根相对路径按包根解析；外部权威根必须显式标记。

### `Write-R54PackageManifest`
参数：`PackageRoot`、`ManifestPath`、`ExternalDependencies`、`AnchorPath`、`Exclude`。

生成包根相对路径清单（path + sha256 + bytes）；外部依赖提供 path/sha256/获取方式；`PACKAGE-MANIFEST.txt` 自身不写入自身，而是把自身 SHA256 写入**包外/独立锚** `AnchorPath`；清单路径以包根为基准。不能独立运行的脚本必须登记 `STATIC_REVIEW_ONLY`。

### `Test-R54PackageConsistency`
参数：`PackageRoot`、`ManifestPath`、`AnchorPath`、`ExternalRootMap`、`RequiredFiles`。

逐项返回 PASS/FAIL/INSUFFICIENT_EVIDENCE；至少检查：清单条目存在、无漏列（除声明排除）、哈希一致、事件路径可解析、事件 ID 唯一、最终写入记录存在、锚定清单自身、报告引用哈希与实际一致、外部依赖可解析。

## 测试要求

纯 PowerShell 确定性测试；先 RED 后 GREEN，证据保存到 `evidence/rc-evidence/`。

覆盖 RC-10：唯一 ID、哈希链、路径映射、最终写入记录、权威/派生分离、mtime 不冒充事件时间、包根路径、外部依赖哈希、清单自锚定、缺失文件/错误哈希必失败。