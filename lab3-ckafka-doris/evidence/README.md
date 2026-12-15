# Lab 3 证据清单

手册要求「至少提交一条输入证据、一条过程证据、一条输出证据和一条清理证据」。

| 文件 | 对应检查项 | 截图位置 |
|---|---|---|
| `01_input.png` | 输入行数 | CKafka → Topic 管理 → `order-events` 详情：分区数、消息条数、最后写入时间 |
| `02_resource-config.txt` | 资源可追溯 | CKafka 实例 ID / TCHouse-D 集群 ID / 内网接入点 / 规格 / 单价 |
| `03_task-or-query-id.txt` | 任务可定位 | `SHOW ROUTINE LOAD` 的 Id、`property.group.id`、创建时间 |
| `04_first-result.csv` | 输出行数 | `04-window-query.sql` 查询 2 的结果导出（4 行） |
| `05_lag-zero.png` | 消费进度 | CKafka → 消费组 → `dp-lab3-order-events`：堆积数归零 |
| `06_routine-load.png` | 任务状态 | `SHOW ROUTINE LOAD` 的 `State = RUNNING` |
| `07_cleanup.png` | 清理结论 | 集群列表为空 / 或保留说明 |

## 命名理由

沿用 Lab 1、Lab 2 的 `NN_描述.扩展名` 编号规则，保证三个 Lab 的证据目录结构一致，便于讲师按同一顺序核对。

## 手册对照

手册建议的四个文件名是 `01_input.png`、`02_resource-config.txt`、`03_task-or-query-id.txt`、`04_first-result.csv`，前四项已完全对齐；`05` 至 `07` 为本实验补充，用于覆盖「关键指标」和「清理结论」两项检查。