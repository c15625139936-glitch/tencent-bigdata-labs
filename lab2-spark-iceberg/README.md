# Lab 2 · Spark SQL 批处理与 Iceberg 表演练

对应课程第 11 章实验 2，75 分钟，手册原定产品组合是 EMR + Spark + Iceberg。

## 本仓库的执行方式：用 DLC Spark 替代 EMR

**官方路线**：开通 EMR 按量集群 → 在 EMR 的 Spark SQL 里建 Iceberg 表 → 用 Spark History Server 看作业。

**本仓库路线**：直接用 Lab 1 已就绪的 DLC 标准 Spark 引擎（`dp-spark-lab1`）执行同一套 Iceberg 操作。

| 层 | 手册（EMR） | 本仓库（DLC） | 是否等价 |
|---|---|---|---|
| 计算 | EMR 集群（Master/Core/Task 角色） | DLC 标准 Spark 引擎 16 CU | 计算能力等价，少了集群管理面 |
| 任务视图 | Spark History Server | 数据探索结果区的「Spark UI」链接 | 等价，Stage / DAG / Shuffle 都可查 |
| 元数据 | Hive Metastore | DataLakeCatalog | 等价，且额外支持 Iceberg 表格式 |
| 存储 | COS | COS | 完全相同 |

**代价**：少摸一遍 EMR 控制台（集群创建、节点角色、弹性伸缩），这部分只能靠文档理解，不适合写进"我已操作过"的结论。

**收益**：EMR 按量集群在跑就计费，起步每小时数元；DLC 标准引擎空闲不计费，整个 Lab 2 的开销与 Lab 1 同量级。

## 场景

DataPulse Analytics 的订单原始数据已入湖。现在要把原始 Parquet 加工成一张具备 ACID、支持版本回溯的 Iceberg 表，供下游分析师做可靠查询。

业务方的问题不是"任务成功了吗"，而是"这批数据能不能退回去、改表结构要不要重跑、出错了怎么定位到具体哪一批"。

## 与 Lab 1 的衔接

Lab 2 的输入不是重新上传文件，而是直接读 Lab 1 建好的 `dp_lab.orders_raw`（COS 上的 CSV 外部表）。这也验证了数据湖分层的一个好处：**上层加工不关心底层是 CSV 还是 Parquet，只认表名。**

## 执行顺序

| 步 | 动作 | 文件 | 验证标准 |
|---|---|---|---|
| 1 | 建 Iceberg 表 | [sql/01-create-iceberg-table.sql](sql/01-create-iceberg-table.sql) | COUNT = 12，快照 1 条（append） |
| 2 | 加列（schema 演进） | [sql/02-add-column.sql](sql/02-add-column.sql) | 9 列，快照数不变 |
| 3 | 写入批次 B | [sql/03-insert-batch-b.sql](sql/03-insert-batch-b.sql) | COUNT = 15，快照 2 条 |
| 4 | 时间旅行 | [sql/04-time-travel.sql](sql/04-time-travel.sql) | 当前 15 行，快照 A 读到 12 行 |
| 5 | 数据回退 | [sql/05-rollback.sql](sql/05-rollback.sql) | COUNT = 12，快照 3 条（含 overwrite） |

## 前置条件

- Lab 1 已完成，`dp_lab.orders_raw` 可查且 COUNT = 12
- DLC 引擎 `dp-spark-lab1` 处于「就绪」
- 数据探索页面的计算资源指向该引擎

## 排错对照

| 现象 | 原因 | 处置 |
|---|---|---|
| `Unsupported table format: iceberg` | 引擎或 catalog 未启用 Iceberg | 先用 `CREATE TABLE (id INT) USING iceberg` 单条探测 |
| `UNRESOLVED_COLUMN ... coupon_id` | 时间旅行按快照 schema 读取，旧快照没这列 | 只查该快照当时存在的列 |
| `NoSuchProcedureException` | DLC 未注册 Iceberg procedure | 改用 `INSERT OVERWRITE` 重写回退 |
| `Cannot write into v1 table` | 表建成了 format-version 1 | 追加写入本身支持 v1；行级 update/delete 才需要 v2 |
| 快照 ID 与文档不符 | 快照 ID 与实例相关 | 每次重跑后重新查 `snapshots` 表 |

## 证据要求

四类证据，缺一不可：

1. **输入证据**：`dp_lab.orders_raw` 的 COUNT 结果截图（12）
2. **过程证据**：五组 SQL 原文 + 每次的 Task ID
3. **输出证据**：快照列表（3 条）、时间旅行前后行数对比（15 vs 12）
4. **清理证据**：引擎状态、COS 目录截图、是否保留的决定与理由

文件命名规范见 [evidence/README.md](evidence/README.md)。