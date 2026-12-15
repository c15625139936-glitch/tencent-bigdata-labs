# Lab 2 实验报告：Spark SQL 批处理与 Iceberg 表演练

> 状态：**已完成**
> 执行方式：用 DLC 标准 Spark 引擎替代手册原定的 EMR 集群，SQL 与观察点全部打通。替代原因与取舍见第 2 节。

## 一、实验信息

| 项 | 值 |
|---|---|
| 实验 | 第 11 章 Lab 2 · EMR Spark SQL 批处理与 Iceberg 表演练 |
| 执行日期 | 2026-12-15 |
| 地域 | 广州 ap-guangzhou |
| 计算引擎 | DLC 标准 Spark 引擎 `dp-spark-lab1`，16 CU，5.60 元/小时 |
| 元数据 | DataLakeCatalog |
| 存储 | COS 桶 `dp-chenjy-lake-2026-<APPID>` |
| 输入表 | `dp_lab.orders_raw`（Lab 1 建好的 CSV 外部表，12 行） |
| 产出表 | `dp_lab.orders_iceberg`（Iceberg 格式，按 dt 分区） |

## 二、环境替代决策

手册要求开 EMR 集群。本实验改用已有的 DLC Spark 引擎。

| 维度 | 走 EMR（手册） | 走 DLC（本次） |
|---|---|---|
| 计算能力 | Spark 3.x 集群 | Spark 引擎，16 CU |
| 作业观察 | Spark History Server | 结果区「Spark UI」 |
| 元数据 | Hive Metastore | DataLakeCatalog（支持 Iceberg） |
| 成本 | 按量集群在跑即计费，起步数元/小时 | 空闲不计费，仅任务执行期计费 |
| 缺失 | — | EMR 控制台的集群创建、节点角色、弹性伸缩操作 |

**取舍说明**：本实验的教学目标是 Iceberg 的表能力（ACID、快照、时间旅行、schema 演进），这些全部依赖计算引擎与元数据服务，与是否使用 EMR 无关。EMR 特有的集群运维能力不在本章考点内，按文档理解即可，报告中不声称"已操作 EMR"。

## 三、执行记录

| 步 | 动作 | 文件 | 结果 |
|---|---|---|---|
| 1 | 建 Iceberg 表并灌数 | [01-create-iceberg-table.sql](../lab2-spark-iceberg/sql/01-create-iceberg-table.sql) | COUNT = 12，快照 1 条（append） |
| 2 | `ADD COLUMNS coupon_id` | [02-add-column.sql](../lab2-spark-iceberg/sql/02-add-column.sql) | 9 列，快照数仍为 1 |
| 3 | 写入批次 B（3 行） | [03-insert-batch-b.sql](../lab2-spark-iceberg/sql/03-insert-batch-b.sql) | COUNT = 15，快照 2 条 |
| 4 | 时间旅行 | [04-time-travel.sql](../lab2-spark-iceberg/sql/04-time-travel.sql) | 当前 15 行，快照 A 读到 12 行 |
| 5 | 数据回退 | [05-rollback.sql](../lab2-spark-iceberg/sql/05-rollback.sql) | COUNT = 12，快照 3 条（append / append / overwrite） |

快照清单（实测）：

| 序号 | snapshot_id | operation | 对应状态 |
|---|---|---|---|
| 1 | `5126326331166013474` | append | 批次 A，12 行 |
| 2 | `118781288068088168` | append | 批次 B 后，15 行 |
| 3 | `4201678030046933776` | overwrite | 重写式回退后，12 行 |

## 四、关键观察与结论

### 4.1 `days(event_time)` 分区没照抄，换成了 `dt`

手册写的是 `PARTITIONED BY (days(event_time))`。本实验改用 `PARTITIONED BY (dt)`。

三个原因叠加：

1. raw 层 `event_time` 是 STRING（原始值形如 `2026-08-13T09:00:01`，带字母 T），`days()` 要求 TIMESTAMP 入参，得先做一次转换
2. `days()` 是 Iceberg 的分区转换语法，依赖扩展解析器，云上环境不保证开放
3. `dt` 本身就是 DATE 类型，按它分区在语义上完全等价

**概念要分清**：Hive 的分区是物理目录（`dt=2026-08-13`），Iceberg 的分区是元数据里的分区规范，目录只是落地结果。这就是 Iceberg 能改分区策略而不重写数据的原因。

### 4.2 schema 演进不产生快照

执行 `ALTER TABLE ... ADD COLUMNS` 之后，`DESCRIBE` 显示 9 列，但快照列表**仍是 1 条**。

Iceberg 有两层版本，容易混：

| 概念 | 记什么 | 何时产生 |
|---|---|---|
| metadata version | 表结构、分区规范、快照清单 | 每次 DDL 或写入都会 +1 |
| snapshot | 某一时刻的数据文件集合 | 只有数据变化才产生 |

加列只改了 metadata（COS 上新增一个 `vN.metadata.json`），一棵数据文件都没动，自然没有新快照。老数据查新列时补 NULL，不需要重写。

### 4.3 时间旅行会连 schema 一起回退（与通用文档不一致）

执行 `SELECT coupon_id FROM ... VERSION AS OF 快照A` 直接报错：

```
[UNRESOLVED_COLUMN.WITH_SUGGESTION] A column or function parameter with name `coupon_id`
cannot be resolved. Did you mean one of the following? [order_id, user_id, amount, ...]

RelationV2[order_id, user_id, product_id, region, amount, status, event_time, dt]
```

报错里的 `RelationV2` 只有 **8 列**，说明读取器用的是快照 A 提交时的那份 schema，而不是现在的 9 列。

**结论**：在这个环境里，时间旅行是完整的时间机器——数据、schema、分区规范全部回到那一刻。有些资料说"读旧数据用当前 schema、新列补 NULL"，在这个实现上不成立。

**实测优先于文档**，这条差异写进报告比抄定义有用。

### 4.4 真回滚走不通，用重写替代

手册的路径是 Iceberg stored procedure：

```sql
CALL dp_lab.system.rollback_to_snapshot('dp_lab.orders_iceberg', <snapshot_id>);
```

DLC 上执行失败：

```
org.apache.spark.sql.catalyst.analysis.NoSuchProcedureException
  at org.apache.iceberg.spark.BaseCatalog.loadProcedure
  at org.apache.iceberg.spark.SparkSessionCatalog.loadProcedure
  at org.apache.spark.dlc.SuperSessionCatalog.loadProcedure
```

DLC 定制了自己的 catalog（`SuperSessionCatalog`），只挂了表与数据读写能力，没有注册 Iceberg 的 procedure 集。属于平台能力边界。

替代做法是读旧快照 + `INSERT OVERWRITE` 重写。两者效果对比：

| | 真回滚（procedure） | `INSERT OVERWRITE`（本实验） |
|---|---|---|
| 操作对象 | metadata 指针 | 数据文件 |
| 耗时 | 秒级，与数据量无关 | 与数据量成正比 |
| 是否新增快照 | 否 | **是，多一条 overwrite** |
| 旧数据文件 | 全部保留 | 变成孤儿文件，待过期清理 |
| 可逆性 | 随时拨回任意快照 | 旧快照仍在，但表状态被新快照覆盖 |

数据结果一致（都回到 12 行），代价完全不同。**能用改指针解决的，绝不搬数据**——这是数据湖元数据驱动的核心价值，也是 TB 级场景下两种做法成本差距的来源。

## 五、验证结果

| 检查项 | 结果 | 结论 |
|---|---|---|
| 输入行数 | 12 | 与 `orders_raw` 一致 |
| 写入后行数 | 15 | 与预期一致（12 + 3） |
| 快照数量 | 3 | append / append / overwrite，与每一步动作对应 |
| 时间旅行 | 快照 A 读到 12 行 | 版本隔离生效 |
| schema 演进 | 9 列，老数据不重写 | 加列成功 |
| 回退后行数 | 12 | 数据状态回到快照 A |

## 六、成本

| 项 | 数值 |
|---|---|
| 引擎规格 | 16 CU，5.60 元/小时（约 0.093 元/分钟） |
| 本 Lab 任务执行总时长 | 约 10 分钟（含多次 Spark 会话启动） |
| 本 Lab 折算成本 | 约 0.9 元 |
| COS 存储增量 | `curated/orders_iceberg/`，KB 级 |

精确金额以次日费用中心账单为准（账单概览 T+1 出具）。相比开 EMR 集群，省下的是集群创建与闲置期的基础开销。

## 七、知识点映射

| 考纲章节 | 占比 | 本实验对应点 |
|---|---|---|
| EMR | 13% | 未实际操作。仅通过文档理解集群角色、Spark 作业提交、History Server 的作用 |
| 数据湖计算 DLC | 10% | Spark 引擎承载 Iceberg 读写、Spark UI 观察 Stage、catalog 能力边界 |
| 存储与数据接入基础 | 10% | 数据湖分层、Iceberg 表格式与普通 Parquet 的区别 |

**如实说明**：本实验对 EMR 章节的覆盖是 0（只用文档理解，没操作集群）。如果考纲对 EMR 控制台操作有要求，这部分需要在后续单独补一次真实集群实验，或接受这部分只答理论题。

## 八、下一步

Lab 3 是 CKafka → Oceanus → TCHouse-D 实时链路，涉及两个常驻型资源（CKafka 实例、TCHouse-D 集群），成本显著高于前两个 Lab。

开工前必须先算清：CKafka 最低规格每小时多少钱、TCHouse-D 最低规格每小时多少钱、做完能否立即销毁、销毁后数据是否保留。算清楚再动手，不要先开资源后想成本。