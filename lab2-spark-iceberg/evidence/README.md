# Lab 2 证据目录

课程要求留四类证据（输入 / 过程 / 输出 / 清理），不是"跑成功了"就算交付。

## 命名规范

| 序号 | 文件名 | 内容 | 来源 |
|---|---|---|---|
| 01 | `01-input-count.png` | `dp_lab.orders_raw` 的 COUNT 结果 | 数据探索结果区 |
| 02 | `02-snapshot-a.txt` | 快照 A 的 id / 时间 / operation | `snapshots` 表查询结果 |
| 03 | `03-describe.png` | `DESCRIBE` 输出，证明 9 列 | 加列后 |
| 04 | `04-snapshot-b.txt` | 快照 B 的 id，以及 COUNT = 15 | 批次 B 写入后 |
| 05 | `05-time-travel.png` | 当前 15 行 vs 快照 A 12 行的对照 | 时间旅行查询 |
| 06 | `06-rollback.png` | 回退后 COUNT = 12，快照 3 条含 overwrite | 回退查询 |
| 07 | `07-cos-metadata.png` | COS 上 `metadata/` 目录，含 vN.metadata.json 与 snap-*.avro | COS 控制台 |
| 08 | `08-cleanup.md` | 资源处置决定：保留 / 删除 / 原因 | 手工记录 |

## 为什么这些是证据

| 证据 | 证明什么 |
|---|---|
| COUNT 对照 | 数据确实变了，且变的量说得清 |
| 快照列表 | 每次写入都被记录，可以点名回溯 |
| DESCRIBE | schema 演进真的生效，不是记忆中的样子 |
| metadata 目录 | Iceberg 的能力来自元数据，不是玄学 |
| 清理记录 | 实验结束不留欠账，成本可控 |

截图里如果包含桶名，只保留目录层级，**不要带上 APPID 完整串**。