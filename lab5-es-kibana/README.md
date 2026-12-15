# Lab 5 · ES Service 日志写入、Kibana 检索与生命周期

> 集群：`dp-es-lab5`（`es-fyngz0i`），标准型 ES.S1 2 核 4G × 2 节点，增强型 SSD 20GB，广州六区
> 单价：1.55 元/小时
> 手册页：p39–46

## 实验目标

把 8 条应用日志写进 ES，用正确的 mapping 区分精确匹配和全文检索，在 Kibana 里查出来，并复现「空结果」这个最常见的故障。

**核心不是跑通，是能解释为什么查得到、为什么查不到。**

手册「架构与概念预热」给的字段类型表，是本实验的判断依据：

| 日志字段 | 建议类型 | 原因 |
|---|---|---|
| `service` / `level` | keyword | 精确过滤和聚合 |
| `message` | text | 全文检索 |
| `trace_id` | keyword | 链路定位 |
| `timestamp` | date | 时间范围、生命周期 |

**keyword 和 text 的区别是本实验的主线**：`service` 用 `term` 查（精确），`message` 用 `match` 查（分词），两者不能互换。

## 原始数据

`data/app.log` 用的是 `key=value` 的 logfmt 格式，**不是 JSON**：

```
2026-08-13T09:00:01Z service=checkout level=INFO trace_id=t001 message="order accepted" order_id=O1001
```

ES 的 bulk 接口只吃 JSON，所以必须先转换。转换后的 8 条在 `dsl/02-bulk-index.json`。

| trace_id | service | level | message |
|---|---|---|---|
| t001 | checkout | INFO | order accepted |
| t002 | checkout | INFO | payment confirmed |
| t003 | payment | WARN | payment cancelled |
| t004 | checkout | INFO | order accepted |
| **t005** | **inventory** | **ERROR** | **inventory timeout** |
| t006 | checkout | INFO | order accepted |
| **t007** | **payment** | **ERROR** | **refund timeout** |
| t008 | checkout | INFO | order accepted |

## 关键预期：手册的第一条查询注定是 0 条

手册 `kibana_queries.ndjson` 第一条：

```json
{"query":{"bool":{"filter":[
  {"term":{"service":"checkout"}},
  {"term":{"level":"ERROR"}}],
  "must":[{"match":{"message":"timeout"}}]}}}
```

**`service=checkout` 的 5 条日志全部是 INFO，一条 ERROR 都没有。** 两个 ERROR 分别属于 `inventory`（t005）和 `payment`（t007）。

三个条件交集为空，**必然返回 0 条**。

这不是配置错了，是手册 p45「受控故障：Kibana 无结果」专门设计的场景，用来练这条排查顺序：

```
索引模式 → 时间范围 → 字段类型 → 时区 → 权限
```

第二条 `{"query":{"term":{"trace_id":"t005"}}}` 会命中 **1 条**。

## 执行顺序

全部在 **Kibana → Dev Tools → Console** 里执行，不用 curl、不用开公网。

| 步 | 文件 | 动作 | 预期 |
|---|---|---|---|
| 1 | `dsl/01-create-index.json` | 建索引 + mapping | `acknowledged: true` |
| 2 | `dsl/02-bulk-index.json` | 写入 8 条日志 | `errors: false`，8 条成功 |
| 3 | — | `GET dp-lab-app-log/_count` | `count: 8` |
| 4 | `dsl/03-queries.json` | 三条查询 | 0 条 / 1 条 / 2 条 |
| 5 | — | `GET dp-lab-app-log/_mapping` | **6 个字段**（多一个 `order_id`） |
| 6 | Kibana Discover | 设时间范围 `2026-08-13` | 能看到 8 条 |
| 7 | 保存查询模板 | Saved Search | 可复用 |

## 第 5 步的细节：mapping 会多一个字段

建索引时只定义了 5 个字段，但原始日志有第 6 个 `order_id`。ES 遇到 mapping 里没有的字段会自动加（dynamic mapping），默认给 `text` + `keyword` 子字段。

所以 `GET _mapping` 应该看到 6 个字段。**这个自动行为是考点**：生产环境通常关掉 dynamic mapping（`"dynamic": "strict"`），防止脏字段污染索引。

## 第 6 步的坑：时间范围

8 条日志全在 **2026-08-13 09:00–09:06**。Kibana Discover 的默认时间范围是「最近 15 分钟」，而日志是三个月前的。

**打开 Discover 大概率一片空白**，不是没写进去，是时间范围不对。点右上角时间选择器，选 `Absolute`，设成 `2026-08-13 00:00:00` 到 `2026-08-13 23:59:59`。

这是手册说的「时区错配是空结果最常见原因」的同类问题——空结果的十几个原因里，时间范围排第二，仅次于索引模式。

## 排错对照

| 现象 | 定位路径 |
|---|---|
| 建索引报 `resource_already_exists_exception` | 索引已存在，先 `DELETE dp-lab-app-log` 或直接跳过 |
| bulk 返回 `errors: true` | 逐条看 `items[].index.error`，常见是字段类型冲突 |
| `_count` 不是 8 | 看 bulk 响应的 `items`，有 `status: 400` 的说明某条被拒 |
| 写入后 `_mapping` 只有 5 个字段 | `order_id` 的 dynamic mapping 可能被关，检查 `index.mapping.dynamic` |
| Kibana 无结果 | 按顺序：索引模式是否 `dp-lab-app-log` → 时间范围是否 2026-08-13 → `service` 是 keyword 还是 text → 时区 → 权限 |
| Mapping 冲突 | 字段已存在为某类型，不能改。**新建索引 + reindex，不要原地改** |
| Kibana 打不开 | 集群是否「运行中」；创建时是否勾了 Kibana 节点 |

## 两个查询的写法为什么不同

```json
// 对 keyword 字段，用 term —— 精确匹配整个值
{"term": {"service": "checkout"}}

// 对 text 字段，用 match —— 分词后匹配
{"match": {"message": "timeout"}}
```

如果对 `message` 用 `term` 查 `"timeout"`，能查到（因为它恰好是一个完整的词）。但查 `"inventory timeout"` 就查不到——`text` 字段被切成了 `inventory` 和 `timeout` 两个词，`term` 要求整体精确匹配。

反过来，如果对 `service` 用 `match`，虽然能查到，但失去了精确性，且无法用 `keyword` 的聚合能力。这就是手册为什么要强调「keyword 与 text 的用法是否区分」。

## 成本

| 项 | 单价 | 说明 |
|---|---|---|
| ES 节点 2 核 4G × 2 | 1.55 元/小时（含存储） | 广州六区，基础版 |

**初始化期间就在计费。** ES 初始化通常 15–25 分钟，这 20 分钟约 0.5 元。

**ES 没有暂停，只能销毁。** 做完立刻销毁，留一晚 12 小时就是 18.6 元。

## 清理

1. 导出 Kibana 截图、`_mapping` 结果、查询结果
2. 控制台 → ES 集群管理 → `dp-es-lab5` → 销毁
3. **保留 VPC `vpc-dp-lab3` 与子网 `subnet-lab3-gz6`**，Lab 6 还要用
4. 截图存 `evidence/05_cleanup.png`