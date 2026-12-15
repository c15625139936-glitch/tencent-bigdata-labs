# Lab 5 证据清单

手册要求「至少提交一条输入证据、一条过程证据、一条输出证据和一条清理证据」。本实验的核心证据是 **mapping 类型 + 三条查询的命中的差异**。

| 文件 | 对应检查项 | 内容 |
|---|---|---|
| `01_input.png` | 输入行数 | `data/app.log` 原始 8 行，logfmt 格式 |
| `02_resource-config.txt` | 资源可追溯 | 集群 ID `es-fyngz0i`、规格、可用区、单价、创建时间 |
| `03_task-or-query-id.txt` | 任务可定位 | 建索引 / bulk / 每次查询的响应时间与请求体 |
| `04_create-index.txt` | 过程证据 | 建索引返回 `acknowledged: true` |
| `05_bulk-result.txt` | 输入行数 | bulk 返回 `errors: false`，8 条 `status: 201` |
| `06_count.txt` | 输入行数 | `GET _count` → `count: 8` |
| `07_mapping.md` | 字段类型 | `GET _mapping` 返回 **6 个字段**（5 个显式 + 1 个 dynamic） |
| `08_query1-zero.txt` | **关键差异** | 手册查询 1 → **0 条**，并附拆开的三个单条件结果（5 / 2 / 2） |
| `09_query2-hit.txt` | 输出行数 | 手册查询 2 → **1 条**（t005） |
| `10_agg.txt` | 聚合验证 | 按 level 聚合：INFO 5 / ERROR 2 / WARN 1 |
| `11_term-vs-text.txt` | 概念验证 | `term` 查 `"inventory timeout"` → 0 条；`match` 查 → 1 条 |
| `12_kibana-discover.png` | 输出证据 | Discover 设时间范围 2026-08-13 后看到 8 条 |
| `13_kibana-saved.png` | 可复用性 | 保存的查询模板 |
| `14_cleanup.png` | 清理结论 | 集群列表为空 |

## 为什么证据要成对出现

单独一张「查到 1 条」的截图证明不了什么。**必须同时有「查 0 条」和它拆开后的 5 / 2 / 2**——这三组数字放在一起，才能说明空结果是业务条件互斥造成的，不是数据没写进去。

同理，`term` 查 0 条和 `match` 查 1 条要成对，才能证明 `text` 确实被分词了。

## 时间范围要单独存证

Kibana Discover 的默认范围是「最近 15 分钟」，而数据是 2026-08-13。**第一次打开必然是空的。** 调整时间范围这一步要截图，因为它就是手册说的「时区错配是空结果最常见原因」的实证。