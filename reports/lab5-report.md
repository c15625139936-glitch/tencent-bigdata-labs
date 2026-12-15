# Lab 5 实验报告 · ES Service 日志写入、Kibana 检索与生命周期

**实验时间**：2026-12-15 20:20 – 20:50（约 30 分钟）
**集群**：`dp-es-lab5`（`es-fyngz0i`）
**结果**：全部通过，含 4 处与手册预期的偏差修正

---

## 一、实验目标与考纲映射

手册 p39 的完成标志是「至少提交一条输入证据、一条过程证据、一条输出证据和一条清理证据」。但真正的考点在 p40 那张字段类型表：

| 字段 | 类型 | 用途 |
|---|---|---|
| `service` / `level` | keyword | 精确过滤、聚合 |
| `message` | text | 全文检索 |
| `trace_id` | keyword | 链路定位 |
| `timestamp` | date | 时间范围、生命周期 |

考纲第 7 章 ES 占 7%。本实验的实际考核点是**能不能解释 keyword 与 text 的分工**，而不是能不能点完界面。

---

## 二、环境与成本

| 项 | 值 |
|---|---|
| 集群 ID | `es-fyngz0i` |
| 版本 | **9.4.2 企业版**（购买页显示「标准 - 企业版」） |
| 节点 | 标准型 ES.S1 2 核 4G × **2** |
| 存储 | 增强型 SSD 云硬盘 20GB × 1 |
| 可用区 | 广州六区 |
| 网络 | `vpc-9uk6rd2j`（`vpc-dp-lab3`），内网 `10.0.2.6` |
| 计费 | 按量 **1.55 元/小时** |
| 实测消耗 | 约 30 分钟，**约 0.78 元** |

**计划与实际的偏差**：购买时建议把节点数从 2 减到 1，实际提交仍是 2 个。原因未排查（可能是页面刷新回填）。2 节点 × 单副本刚好让集群达到 `green`，这一点意外带来好处——如果只有 1 节点 + 1 副本，健康状态会长期 `yellow`。

**ES 没有「暂停」，只有「销毁」。** 这是它与 DLC 最大的差别：DLC 空闲不计费，ES 从开通那一刻持续计费。

---

## 三、集群健康与分片

```
GET _cluster/health
```

```json
{
  "cluster_name": "es-fyngz0i",
  "status": "green",
  "number_of_nodes": 2,
  "number_of_data_nodes": 2,
  "active_primary_shards": 68,
  "active_shards": 136,
  "unassigned_shards": 0
}
```

`green` 的前提是 `unassigned_shards: 0`。136 = 68 × 2，即每个主分片都有 1 个副本，且副本都分配到了第二个节点上。

**68 个主分片里绝大多数是系统索引**（`.security-*`、`.kibana*`、`.fleet*` 等），不是我的数据。真实业务索引只有 1 个：

```
GET dp-lab-app-log/_settings?filter_path=**.number_of_shards,**.number_of_replicas
```

```json
{ "dp-lab-app-log": { "settings": { "index": {
  "number_of_replicas": "1",
  "number_of_shards": "1"
}}}}
```

**这个 1 不是我指定的，是腾讯云预置模板给的。**

---

## 四、第一处偏差：腾讯云预置了两个 legacy 索引模板

建索引时返回一条 `#!` 开头的警告：

```
#! index [dp-lab-app-log] matches multiple legacy templates
   [default@template, scene@template],
   composable templates will only match a single template
```

**含义**：腾讯云 ES 预装了 `default@template` 和 `scene@template` 两个旧版（legacy）索引模板，新建索引时同时匹配到两个。composable template 只允许匹配一个，ES 提示「我只采用了其中一个」。

**实际影响**：索引的分片数、副本数由模板决定，不是由建索引语句决定。这解释了为什么 `number_of_shards` 是 1 而不是 ES 传统的默认值 1（7.x 之后默认也是 1，但副本数 1 是腾讯云模板给的）。

**这不是错误**，`#!` 是 warning 前缀（`#` 开头均为提示），可以忽略。但需要知道：**在这套环境里想控制分片数，得改模板，不是改建索引语句。**

---

## 五、建索引与 mapping 决策

```
PUT dp-lab-app-log
{
  "mappings": {
    "properties": {
      "timestamp": { "type": "date" },
      "service":   { "type": "keyword" },
      "level":     { "type": "keyword" },
      "trace_id":  { "type": "keyword" },
      "message":   { "type": "text" }
    }
  }
}
```

返回 `"acknowledged": true`。

**每个类型选择的理由**：

- `timestamp → date`：Kibana 的时间轴过滤依赖 date 类型。如果建成 keyword，时间选择器会完全失效，表现为「选什么范围都是空」。
- `service / level → keyword`：取值是有限枚举，查询方式是「等不等于」。keyword 不分词，`term` 能精确命中，且可直接用于 `terms` 聚合。
- `message → text`：自由文本，查询方式是「包不包含」，必须分词。
- `trace_id → keyword`：标识符不是自然语言。虽然 `t005` 不含分隔符，建成 text 也能查出，但一旦形如 `trace-005-abc` 就会被切碎。**标识符一律 keyword，这是纪律。**

---

## 六、bulk 写入与 dynamic mapping

原始 `app.log` 是 logfmt（`key=value`），不是 JSON，必须先转换。8 条写入后：

```
GET dp-lab-app-log/_count
```
```json
{ "count": 8, "_shards": { "total": 1, "successful": 1, "failed": 0 } }
```

bulk 返回 `"errors": false`，8 条全部 `status: 201`。

```
GET dp-lab-app-log/_mapping
```

**返回 6 个字段**，比建索引时多一个：

```json
"order_id": {
  "type": "text",
  "fields": {
    "keyword": { "type": "keyword", "ignore_above": 256 }
  }
}
```

`order_id` 不在 mapping 里，是 **dynamic mapping 自动加的**。默认行为是给 `text` 字段配一个 `keyword` 子字段，`ignore_above: 256` 表示超过 256 字符不写入该子字段。

**这是考点**：你声明的 mapping 只约束已知字段，不阻止新字段进来。生产环境用 `"dynamic": "strict"` 或 `"dynamic": false` 关掉，防止日志格式变更时索引被脏字段撑大。

**用法差异**：`message` 用 `match` 查，`order_id.keyword` 用 `term` 查。同一个值，两个入口。

---

## 七、第二、三处偏差：Kibana 的 Data View 和时区

### 7.1 Data View 默认不是你的索引

首次进入 Discover，顶部 Data view 显示 **`Security solution default`**，左侧字段栏 `Empty fields 1773`。

1773 个字段看着吓人，但一条数据都没有——因为这个 Data View 匹配的是腾讯云预置的安全告警索引（`.alerts-security*` 一类），和 `dp-lab-app-log` 毫无关系。

**必须新建 Data View** 才能查到自己的数据：

| 输入框 | 值 |
|---|---|
| Name | `dp-lab-app-log` |
| Index pattern | `dp-lab-app-log` |
| Time field | `timestamp` |

`Time field` 如果留成 `@timestamp`，Kibana 会找一个不存在的字段，同样一片空白。

### 7.2 时区：09:00Z 显示成 17:00

数据写入的是 `2026-08-13T09:00:01Z`（UTC），Kibana 在 UTC+8 浏览器里渲染成 **17:00:01**。

**两边都对**，只是口径不同：

- **存储层**用 UTC，`Z` 后缀就是标记
- **展示层**按浏览器时区本地化

这意味着：如果按「日志文件里写的 09:00」去 Kibana 找，会误判数据不存在。手册 p45 把「时区错配」列为空结果的常见原因，这就是实证。

### 7.3 时间范围默认是最近 15 分钟

日志是 2026-08-13 的，当前是 2026-12-15。**Kibana 默认 `Last 15 minutes`，打开必然空白。** 必须手动改成：

```
From: 2026-08-13 00:00:00.000
To:   2026-08-13 23:59:59.999
```

---

## 八、核心结论：手册的第一条查询注定返回 0 条

手册 `kibana_queries.ndjson` 第一条：

```json
{"query":{"bool":{
  "filter":[
    {"term":{"service":"checkout"}},
    {"term":{"level":"ERROR"}}],
  "must":[{"match":{"message":"timeout"}}]}}}
```

**实测返回 0 条**，`hits.total.value: 0`、`hits: []`。

原因不是配置错，是**数据本身没有交集**：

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

`service=checkout` 的 5 条**全部是 INFO**，一条 ERROR 都没有。两个 ERROR 分属 `inventory` 和 `payment`。三条件交集为空。

**这是手册 p45「受控故障：Kibana 无结果」的故意设计**，用来练排查顺序：

```
索引模式 → 时间范围 → 字段类型 → 时区 → 权限
```

### 拆开验证：区分「查不到」和「数据不在」

| 查询 | 结果 |
|---|---|
| `service : "checkout"` | **5 条**（t001/t002/t004/t006/t008，全 INFO） |
| `level : "ERROR"` | **2 条**（t005 inventory、t007 payment） |
| `message : "timeout"` | **2 条**（同样两条） |
| `trace_id : "t005"` | **1 条** |

**5 / 2 / 2 拆开都有，合起来是 0**——数据完好，是业务条件互斥。

这个「拆开验证」动作是排查的核心方法论：**不要对着空页面猜，把复合条件拆成单条件逐个试，看是哪一层把数据过滤掉了。**

---

## 九、keyword 与 text 的实证

```
GET dp-lab-app-log/_search
{ "query": { "term": { "message": "inventory timeout" } } }
```
→ **0 条**

```
GET dp-lab-app-log/_search
{ "query": { "match": { "message": "inventory timeout" } } }
```
→ **1 条**

同一个查询串，`term` 空、`match` 命中。原因：`message` 是 `text`，被分词成 `inventory` 和 `timeout` 两个独立的词。`term` 不做分词，要求整体精确等于 `"inventory timeout"`；`match` 会先把查询词也分词，再逐个匹配。

### 聚合验证 keyword 能力

```
GET dp-lab-app-log/_search
{
  "size": 0,
  "aggs": {
    "by_level":   { "terms": { "field": "level" } },
    "by_service": { "terms": { "field": "service" } }
  }
}
```

```json
"by_level":   INFO 5, ERROR 2, WARN 1
"by_service": checkout 5, payment 2, inventory 1
"took": 3
```

全部对上。**如果 `level` 建成 text，`terms` 聚合会报 fielddata 错误**——这是判断类型建错的可靠方法。

---

## 十、生命周期（ILM）

手册标题含「生命周期」，但 p40–46 正文没有给出可执行步骤，只提到 `timestamp` 用于「时间范围与生命周期」。补做最小完整链路：

**建策略**（30 天后删除）：

```
PUT _ilm/policy/dp-lab-log-30d-delete
{
  "policy": {
    "phases": {
      "hot":    { "min_age": "0ms", "actions": {} },
      "delete": { "min_age": "30d", "actions": { "delete": {} } }
    }
  }
}
```
→ `"acknowledged": true`

**绑定索引**：

```
PUT dp-lab-app-log/_settings
{ "index.lifecycle.name": "dp-lab-log-30d-delete" }
```
→ `"acknowledged": true`

**查看状态**：

```
GET dp-lab-app-log/_ilm/explain
```

```json
{
  "managed": true,
  "policy": "dp-lab-log-30d-delete",
  "phase": "hot",
  "action": "complete",
  "step": "complete",
  "age": "28.29m"
}
```

`managed: true` 表示已被纳管，`phase: hot` 是当前阶段，`age` 是索引年龄（28.29 分钟，与集群创建时间吻合）。

**为什么日志索引必须配 ILM**：日志是无限增长的数据，手工删除不可持续。生产环境的做法是「按天建索引 + ILM 按大小或时长 rollover + 过期自动删除」。本实验用的策略是纯时间删除（无 rollover），所以可以直接绑到已有索引上——带 rollover 的策略会要求索引有可写的别名。

---

## 十一、证据清单

| 类别 | 内容 | 关键数字 |
|---|---|---|
| 输入 | `app.log` 原始 8 行 logfmt | 8 行 |
| 过程 | 建索引返回 | `acknowledged: true` |
| 过程 | bulk 响应 | `errors: false`，8 × `status: 201` |
| 输入 | `_count` | `count: 8`，1 shard |
| 过程 | `_mapping` | **6 字段**（含 dynamic 加的 order_id） |
| **输出** | 手册查询 1 | **0 条** |
| 输出 | 拆开：checkout | 5 条 |
| 输出 | 拆开：ERROR | 2 条 |
| 输出 | 拆开：timeout | 2 条 |
| 输出 | trace_id=t005 | 1 条 |
| 输出 | 聚合 | INFO 5 / ERROR 2 / WARN 1，took 3ms |
| 输出 | Discover 8 条 | 时间显示 17:00（UTC+8） |
| 过程 | ILM explain | `managed: true`、`phase: hot` |
| 清理 | 集群列表 | 已销毁 |

---

## 十二、复盘四问

**1. 实验目标是什么，如何验证达成？**

目标不是「把数据写进 ES」，而是能解释 keyword 与 text 的分工。验证方式是三组对照：`term` 查词组的 0 条 vs `match` 的 1 条、聚合能跑通、Kibana 时间轴能筛选。三者同时成立，才说明类型建对了。

**2. 关键设计决策是什么，为什么？**

三个字段选 keyword、两个选 text/date。判断标准是「查询方式是等值还是包含」「是否需要聚合」。`trace_id` 建成 keyword 而非 text，虽然本实验数据下两者结果一样，但这是标识符类型的纪律——避免将来出现带分隔符的 ID 时静默失效。

**3. 遇到什么问题，如何定位和解决？**

四处，全部是「界面默认值误导」这一类：

| 现象 | 真因 | 定位方式 |
|---|---|---|
| Discover 一片空白，1773 个空字段 | Data View 是 `Security solution default` | 看顶部 Data View 名字，不是看数据 |
| 改完 Data View 仍空白 | 时间范围是 `Last 15 minutes` | 看右上角时间选择器 |
| 看到的时间是 17:00 不是 09:00 | UTC 存储、本地时区渲染 | 比对原始日志的 `Z` 后缀 |
| 手册查询返回 0 条 | 业务条件互斥，非配置问题 | 拆成单条件逐个试，5/2/2 都有即为设计如此 |

**共同点：这四种「空」看起来完全一样，但处理路径完全不同。** 上一次 Lab 4 的教训是「手册给意图不给可执行语句」，这一次是「界面默认值会让正确配置看起来像错误」。

**4. 如果重做，会怎么改？**

- 购买时把节点数改成 1，省一半（但会失去 green）
- 建集群前就规划好 Kibana 公网白名单，避免创建后才改
- 建索引时显式加 `"dynamic": "strict"`，把 `order_id` 写进 mapping，体会一次 mapping 报错的排查
- ILM 策略改成带 `rollover` 的完整形态，配合别名使用，更贴近生产

---

## 十三、清理与成本

| 资源 | 处理 |
|---|---|
| ES 集群 `es-fyngz0i` | **已销毁** |
| Kibana | 随集群销毁 |
| VPC `vpc-dp-lab3` / 子网 `subnet-lab3-gz6` | **保留**，Lab 6 复用 |
| 索引 `dp-lab-app-log` | 随集群销毁 |

**成本**：1.55 元/小时 × 约 0.5 小时 ≈ **0.78 元**。

**注意**：ES 从点「购买」那一刻就在计费，包括 20 分钟的初始化时间（约 0.5 元）。初始化慢是正常现象，不要反复销毁重建——重建会让计时重来。