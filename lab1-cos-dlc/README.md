# Lab 1 · 创建 COS 数据湖并使用 DLC 查询 Parquet

对应课程第 11 章实验 1，60 分钟，核心产品 COS + DLC。

## 场景

DataPulse Analytics 的订单数据落在对象存储上，分析师要用 SQL 直接查 Parquet，不搬数据。业务方关心的不是"任务成功"，而是"数据可不可回溯、结果及不及时、为什么扫描量这么高"。

## 分层设计

| 层 | 目录 | 职责 | 本实验动作 |
|---|---|---|---|
| raw | `raw/orders/` | 保留原始文件，支持回放和审计 | 上传 orders.csv 原件 |
| stage | `stage/` | 类型转换、去重、质量检查 | 本实验跳过，留位置 |
| curated | `curated/orders/` | 确定字段和分区，面向下游 | CTAS 转 Parquet，按 dt 分区 |

跳过的 stage 层是刻意的：Lab 1 只要求最小可用路径，质量检查在 Lab 6 用 WeData 做。

## 执行顺序

| 步 | 动作 | 文件 | 验证标准 |
|---|---|---|---|
| 1 | 建库 | [sql/01-create-database.sql](sql/01-create-database.sql) | `SHOW DATABASES` 能看到 dp_lab |
| 2 | 建 CSV 外部表 | [sql/02-create-raw-table.sql](sql/02-create-raw-table.sql) | COUNT = 12，event_time 非 NULL |
| 3 | CTAS 转 Parquet 分区表 | [sql/03-ctas-parquet.sql](sql/03-ctas-parquet.sql) | COUNT = 12，出现 dt=2026-08-13 分区 |
| 4 | 业务查询 + 扫描量对比 | [sql/04-business-query.sql](sql/04-business-query.sql) | 8 行结果，扫描量有记录 |

## 前置条件

- COS 桶已建，地域与 DLC 引擎一致（广州）
- `raw/orders/orders.csv` 已上传，大小 700 多字节
- DLC 标准引擎已就绪
- DLC 已被授权访问 COS（首次访问会弹授权，或在 CAM 给 `DLC_QCSRole` 加 COS 读权限）

## 排错对照

| 现象 | 原因 | 处置 |
|---|---|---|
| COUNT 返回 0 | LOCATION 路径错 / 文件未上传 / 桶名少后缀 | 回 COS 核对完整路径，桶名要带 `-<APPID>` |
| COUNT 返回 13 | 表头未跳过 | 确认 `TBLPROPERTIES` 生效 |
| `AccessDenied` | DLC 未被授权读 COS | CAM 给服务角色加读权限 |
| `event_time` 全为 NULL | CSV 中 ISO 时间带 T，引擎解析失败 | 改读法指定 `timestampFormat` |
| CTAS 报分区列重复 | SELECT 里 dt 与 PARTITIONED BY 冲突 | 确认 dt 只出现一次 |

## 证据要求

每个实验按课程要求留四类证据，不只是"跑成功了"：

1. **输入证据**：COS 对象路径与大小截图
2. **过程证据**：SQL 原文、query_id
3. **输出证据**：查询结果表、扫描数据量
4. **清理证据**：资源释放状态

放进 `evidence/` 目录，文件名用 `01-input.png`、`02-query-id.txt` 这种前缀编号。