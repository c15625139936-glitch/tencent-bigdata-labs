# Lab 3 · CKafka → TCHouse-D 实时订单流

## 为什么不是手册原方案

手册的链路是 `CKafka → Oceanus(Flink) → TCHouse-D`。实测时 Oceanus 在广州地域**无法自助购买按量集群**，购买页返回「该产品暂不支持在本区域售卖」（流水号 `1gz_c#TXwsr@z`），官方文档也确认「如果控制台不可以直接购买按量计费集群，可以通过在线客服寻求帮助」。

按量买不到，包月 12 CU 套餐 2352 元/月，远超本实验预算。

因此改用 **CKafka → TCHouse-D Routine Load** 方案。Routine Load 是 Doris 内置的常驻 Kafka 导入作业，能在一定程度上承担「持续消费 + 写入」的职责。

### 能力对照

| 手册要求 | 原方案（Flink） | 本方案（Routine Load） | 结论 |
|---|---|---|---|
| 从 Kafka 持续消费 | Source Connector | Routine Load 常驻作业 | 等价 |
| 分区并行消费 | 并行度 = 分区数 | `desired_concurrent_number` | 等价 |
| offset 断点续传 | Checkpoint 提交 offset | 自动提交 + `kafka_default_offsets` | 近似，可指定起点重放 |
| 消息可重放 | 支持 | 支持（`OFFSET_BEGINNING`） | 等价 |
| 1 分钟滚动窗口聚合 | `TUMBLE` + 窗口算子 | `GROUP BY DATE_TRUNC(ts,'minute')` | **仅形式等价**，语义不同 |
| 事件时间处理 | `event_time` + `WATERMARK` | 无 | **缺失** |
| 乱序与迟到事件容忍 | Watermark 5 秒 | 无（迟到数据直接参与聚合） | **缺失** |
| Checkpoint 故障恢复 | 支持，精确一次 | 无（至多一次，可能重复） | **缺失** |
| 精确一次语义 | 支持 | 不保证 | **缺失** |
| 运行状态与延迟观测 | Flink UI | `SHOW ROUTINE LOAD` + 消费组 Lag | 近似，粒度更粗 |

**丢失的部分对应考纲 Oceanus 章节 12% 的考点**（窗口、Watermark、Checkpoint、状态管理）。本 Lab 在 Oceanus 维度的覆盖率为 0，报告需如实标注。

## 保留的可验证能力

1. **Topic 与分区设计**：3 分区，消费并发与分区数的关系
2. **消息生产与消费**：消息条数、消费进度、堆积（Lag）归零
3. **持续导入作业**：状态机（RUNNING / PAUSED / CANCELLED）
4. **断点续传**：删作业重建时用 `OFFSET_BEGINNING` 重放全部消息
5. **端到端延迟**：`ingest_time - event_time`
6. **重复检测**：DUPLICATE 模型下 `COUNT(*) - COUNT(DISTINCT order_id)`

## 资源与成本

| 资源 | 规格 | 单价 |
|---|---|---|
| CKafka | 专业版 20MB/s + 200GB 高性能云硬盘，广州 | 1.84 元/小时 |
| TCHouse-D | 存算分离，广州六区，单副本 | 3.52 元/小时 |
| **合计** | | **5.36 元/小时** |

两个都是常驻计费资源，创建即开始计时，**实验结束必须销毁**。

## 执行顺序

| 步 | 文件 | 执行位置 | 预期 |
|---|---|---|---|
| 1 | `sql/01-create-database.sql` | TCHouse-D SQL 工作区 | 库 `dp_lab3` 出现 |
| 2 | `sql/02-create-raw-table.sql` | 同上 | 表 7 列，DUPLICATE 模型 |
| 3 | CKafka 控制台建 Topic | CKafka → Topic 管理 | Topic `order-events`，3 分区 |
| 4 | `sql/03-routine-load.sql` | TCHouse-D（先替换 broker 地址） | `State = RUNNING` |
| 5 | CKafka 控制台发消息 | CKafka → Topic 管理 → 消息生产 | 5 条成功 |
| 6 | `sql/04-window-query.sql` | TCHouse-D | 5 行 / 4 窗口 |
| 7 | `sql/05-verify.sql` | TCHouse-D | 6 项证据齐备 |

## 前置条件

- CKafka 与 TCHouse-D 在**同一 VPC**（`vpc-dp-lab3`），不同可用区可以，同地域内网互通
- CKafka 公网访问关闭
- TCHouse-D 存算分离建表副本数必须为 1
- TCHouse-D 表名大小写设置：不区分（全部转小写）

## 数据说明

`data/order-events.json` 共 5 条，来自手册 `seed-data/events.json`，未改动：

```
O1001  U001  128.50  South  PAID       2026-08-13T09:00:01Z
O1002  U002   88.00  East   PAID       2026-08-13T09:00:07Z
O1003  U001   36.50  South  CANCELLED  2026-08-13T09:01:12Z
O1004  U003  259.90  North  PAID       2026-08-13T09:02:20Z
O1005  U004   49.00  West   CREATED    2026-08-13T09:03:03Z
```

时间跨度 09:00:01 至 09:03:03，落在 4 个 1 分钟窗口内。

## 预期结果

按窗口 + 区域（5 行）：

| window_start | region | order_count | revenue | paid_revenue |
|---|---|---|---|---|
| 09:00:00 | East | 1 | 88.00 | 88.00 |
| 09:00:00 | South | 1 | 128.50 | 128.50 |
| 09:01:00 | South | 1 | 36.50 | 0.00 |
| 09:02:00 | North | 1 | 259.90 | 259.90 |
| 09:03:00 | West | 1 | 49.00 | 0.00 |

按窗口（4 行）：`216.50 / 36.50 / 259.90 / 49.00`，合计 **561.90**。

## 排错对照

| 现象 | 定位路径 |
|---|---|
| 表里 0 行，作业 RUNNING | 看 CKafka 消费组 Lag：Lag 不降说明没消费到；Lag 为 0 说明消息没发出去 |
| 作业 PAUSED | `SHOW ROUTINE LOAD` 看 `ErrorLogUrls`，多为 JSON 字段类型不符 |
| 作业 CANCELLED | 不可恢复，先 `SHOW CREATE ROUTINE LOAD` 留档再重建 |
| 连接超时 | broker 地址用了公网；或 CKafka 与 TCHouse-D 不在同 VPC |
| `window_rows = 0` 但表有数据 | `event_time` 解析失败，跑 `05-verify.sql` 第 3 段看 `parse_ok` |
| 行数大于 5 | 消息被重放，属预期内（至多一次语义），记录 `duplicated_rows` |

## 设计决策（对应手册「设计决策表」）

| 决策项 | 本实验选择 | 理由与风险 |
|---|---|---|
| 数据入口 | CKafka Topic `order-events`，3 分区 | 消息可重放，支持从指定 offset 恢复 |
| 数据格式 | JSON 消息，Sink 为 TCHouse-D 明细表 | `jsonpaths` 显式声明，新增字段需同步改作业 |
| 时间口径 | `event_time` 事件时间，ISO8601 原值存 VARCHAR | 转换放查询层，raw 层不做隐式解析 |
| 权限边界 | 作业只读 Topic，只写 `order_events_raw` | 不给作业删除权限 |
| 失败策略 | 无 Checkpoint，靠 offset 重放 | **重启后可能重复写入**，用 DUPLICATE 模型使重复可观测 |

## 清理顺序

1. 先停作业：`PAUSE ROUTINE LOAD FOR dp_lab3.order_events_load;` 再 `STOP ROUTINE LOAD FOR ...`
2. 删 TCHouse-D 集群（3.52 元/小时）
3. 删 CKafka 实例（1.84 元/小时）
4. 保留 VPC 与子网（免费），供后续 Lab 复用
5. 在报告里写明「已销毁 / 由讲师统一清理 / 需保留至课程结束」