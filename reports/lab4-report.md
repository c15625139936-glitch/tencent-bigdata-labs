# Lab 4 实验报告 · TCHouse-D 建模与物化视图查询加速

> 实验时间：2026-12-15 19:14 – 19:54
> 集群：`dp-tchouse-lab4`（`tchd-rsnq43ph-5xe52mre`），存算分离，4 核 16GB，广州六区
> 数据量：90000 行 / 10 个天级分区 / 8 桶
> 成本：约 0.90 元（集群存续 40 分钟，1.34 元/小时）

---

## 一、实验目标

从业务查询反推表模型、分区策略和分桶策略，再用物化视图降低重复聚合的扫描量。手册要求提交「查询优化前后对比」，因此本实验的核心不是「跑通」，而是**用执行计划和物理指标证明改写真的发生了**。

对应手册「架构与概念预热」的四问：

| 设计点 | 要回答的问题 | 本实验的答案 | 验证方式 |
|---|---|---|---|
| 模型 | 追加、更新还是预聚合？ | Unique Key + MoW | `__DORIS_DELETE_SIGN__` 出现在谓词里 |
| 分区 | 主要过滤条件是什么？ | 按 dt 天级 10 分区 | `partitions=2/10` |
| 分桶 | 如何减少数据重分布？ | HASH(order_id) 8 桶 | `tablets=80/80`（10×8） |
| 加速 | 是否真的减少扫描？ | 异步物化视图 | `tablets 80 → 1` |

---

## 二、环境自检

| 检查 | 结果 | 判断 |
|---|---|---|
| `SELECT VERSION()` | `5.7.99` | Doris 对外伪装的 MySQL 协议版本号，**看不出真实内核**。真实版本在集群列表「内核版本」列 |
| `numbers("number"="10")` | 返回 0–9 共 10 行 | 表函数可用，可走 9 万行造数方案 |
| `SHOW DATABASES` | 仅 3 个系统库 | 环境干净 |

**教训**：`VERSION()` 在 Doris 上永远返回 `5.7.99`，想确认内核版本只能查控制台或 `SHOW FRONTENDS`。我第一次误以为会带 `-tchouse` 后缀，判断错了。

---

## 三、执行过程与四处手册差异

手册 p31–38 给出的建表语句**不能直接执行**，本实验踩到四个坑，全部是「手册给意图不给可执行语句」。

### 差异一：分区定义缺失（语法错）

手册：

```sql
UNIQUE KEY(order_id)
PARTITION BY RANGE(dt)
DISTRIBUTED BY HASH(order_id) BUCKETS 8;
```

`PARTITION BY RANGE(dt)` 后面必须跟完整的 `PARTITION pXXX VALUES [...]` 列表，否则 Doris 不知道要建哪些分区。补了 10 个天级分区后才通过。

### 差异二：UNIQUE KEY 必须包含分区列（Error 1105）

```sql
-- 报错
UNIQUE KEY(order_id) + PARTITION BY RANGE(dt)
-- Error 1105: Merge-on-Write table's partition column must be KEY column
```

**根因**：Unique Key 表默认启用 Merge-on-Write。MoW 在写入时就把同 key 的旧行标成删除（delete bitmap），而 bitmap 按分区组织，因此分区列必须出现在 KEY 里，否则引擎无法把「哪一天」和「哪条 key」对应起来。

**修正**：`UNIQUE KEY(order_id, dt)`。

**代价**：唯一性约束从 `order_id` 变为 `(order_id, dt)`，同一订单跨天更新会产生两行。本实验数据一单只落一天，不受影响；真实业务若订单可能跨天变更，需另设计（加版本列，或改用 Duplicate + 应用层去重）。

保留 MoW 而非关掉它（`enable_unique_key_merge_on_write=false`），因为 MoW 是 Doris 查询最快的路径。关闭后退回旧版 Unique 模型，读时要做 merge。

### 差异三：同步物化视图不能带 GROUP BY（Error 1105）

```sql
CREATE MATERIALIZED VIEW mv_dt_region_revenue AS
SELECT dt, region, SUM(amount), COUNT(*) FROM orders GROUP BY dt, region;
-- Error 1105: The materialized view of unique table must not has grouping columns
```

**根因**：同步物化视图本质是「基表的另一个物理索引」，不是独立数据副本。Unique 表要靠 key 定位每行做 MoW 更新，如果 MV 做了聚合，一行基表数据不再对应一行 MV 数据，**delete bitmap 无法映射**，更新语义崩溃。

**结论**：Unique 表上的预聚合物化视图，同步 MV 这条路走不通，必须用异步 MV。

### 差异四：元数据查询命令被裁

| 写法 | 结果 |
|---|---|
| `SHOW MATERIALIZED VIEWS FROM dp_lab4` | `no viable alternative at input 'SHOW MATERIALIZED'` |
| `SELECT * FROM information_schema.materialized_views` | `Table [materialized_views] does not exist` |
| `SHOW CREATE MATERIALIZED VIEW ...` | ✅ 可用 |

---

## 四、建表与导入

### 建表

```sql
UNIQUE KEY(order_id, dt)
PARTITION BY RANGE(dt) (10 个天级分区 p20260801–p20260810)
DISTRIBUTED BY HASH(order_id) BUCKETS 8
PROPERTIES ("replication_allocation" = "tag.location.default: 1")
```

耗时 511ms。`SHOW PARTITIONS` 返回 10 行，全部 `NORMAL`，`PartitionKey = dt`。

### 灌数

不用 Lab 1 的 12 行（样本过小，看不出物化视图收益，手册「受控故障」也提示了这个陷阱），改用 `numbers()` 表函数现场生成：

```sql
INSERT INTO orders
SELECT
    CONCAT('O', LPAD(CAST(a.number * 300 + b.number AS CHAR), 8, '0')),
    DATE_ADD(CAST('2026-08-01' AS DATE), INTERVAL ((a.number * 300 + b.number) % 10) DAY),
    ELT(((a.number * 7 + b.number * 13) % 4) + 1, 'East', 'South', 'North', 'West'),
    CONCAT('P', LPAD(CAST((a.number * 300 + b.number) % 50 AS CHAR), 3, '0')),
    ROUND(10 + ((a.number * 17 + b.number * 31) % 490) + ((a.number + b.number) % 100) / 100, 2),
    ELT(((a.number * 3 + b.number) % 3) + 1, 'PAID', 'CREATED', 'CANCELLED')
FROM numbers("number"="300") a CROSS JOIN numbers("number"="300") b;
```

**90000 行导入耗时 1143ms。** 列存 + 向量化写入，不是逐行插入。

### 导入校验

| 检查 | 结果 |
|---|---|
| 总行数 | 90000 |
| 日期范围 | 2026-08-01 ~ 2026-08-10 |
| 每天分布 | 9000 × 10 天（完全均匀） |
| `COUNT(*)` vs `COUNT(DISTINCT order_id)` | 90000 = 90000，未被去重 |
| `SHOW PARTITIONS` 的 `VisibleVersion` | 全部 2（从初始 1 变为 2，数据落地） |

---

## 五、基线：分区裁剪验证

### 全表范围

```sql
EXPLAIN SELECT dt, region, SUM(amount) FROM orders WHERE dt >= '2026-08-01' GROUP BY dt, region;
```

```
0:VOlapScanNode(232)
TABLE: __internal_schema.orders(orders)
partitions=10/10 (p20260801,...,p20260810)
tablets=80/80
cardinality=90000
pushAggOp=NONE
```

### 只查两天

```sql
EXPLAIN ... WHERE dt >= '2026-08-09' ...
```

```
TABLE: __internal_schema.orders(orders), PREAGGREGATION: ON
PREDICATES: ((dt[#1] >= '2026-08-09') AND ((__DORIS_DELETE_SIGN__[#6]) = 0))
partitions=2/10 (p20260809,p20260810)
tablets=16/16
cardinality=18000
pushAggOp=NONE
```

**分区裁剪有效**：10/10 → 2/10，tablets 80 → 16（2 分区 × 8 桶），cardinality 90000 → 18000，与预期精确吻合。

**两个值得记录的细节：**

1. `__DORIS_DELETE_SIGN__[#6]` 出现在谓词里，是 MoW 的物理证据——每行带一个隐藏删除标记列，扫描时自动过滤被覆盖的旧版本。这也是差异二那个报错的根源。
2. `PREAGGREGATION: ON` 与 `pushAggOp=NONE` 必须一起读。前者表示表类型**支持**扫描层预聚合，后者表示**本次没下推**（`region` 不是 key 列，聚合无法下推存储层）。只看 `ON` 会误判为「已经预聚合、物化视图没意义」。

---

## 六、物化视图改写与复测

### 建异步物化视图

```sql
CREATE MATERIALIZED VIEW mv_dt_region_revenue
BUILD IMMEDIATE REFRESH COMPLETE ON MANUAL
DISTRIBUTED BY HASH(dt) BUCKETS 1
PROPERTIES ("replication_allocation" = "tag.location.default: 1")
AS SELECT dt, region, SUM(amount) AS revenue, COUNT(*) AS order_count
FROM orders GROUP BY dt, region;
```

落地为 **Duplicate Key 表**（`DUPLICATE KEY(dt, region)`），独立存储。

`SHOW CREATE` 暴露了存算分离架构的细节：

```
"storage_vault_id" = "1"
"storage_vault_name" = "s3_vault"
"storage_medium" = "hdd"
```

**数据存在对象存储而非本地盘**——这是「存算分离」形态的直接证据，也解释了为什么计费按「集群创建到销毁」的时间算。

### 改写验证

同一句 SQL 的 EXPLAIN：

```
0:VOlapScanNode(292)
TABLE: __internal_schema.mv_dt_region_revenue(mv_dt_region_revenue), PREAGGREGATION: ON
PREDICATES: (dt[#0] >= '2026-08-01')
partitions=1/1 (mv_dt_region_revenue)
tablets=1/1, tabletList=1797333083223
```

**Scan 的表从 `orders` 换成了 `mv_dt_region_revenue`，tablets 从 80 降到 1。SQL 一个字没改，执行计划自己换的。**

| 指标 | 基线 | 改写后 | 变化 |
|---|---|---|---|
| Scan 对象 | orders | mv_dt_region_revenue | — |
| partitions | 10/10 | 1/1 | 10 → 1 |
| **tablets** | **80/80** | **1/1** | **-98.75%** |
| cardinality | 90000 | ~40 | -99.96% |

`partitions=1/1` 说明物化视图本身没有分区，`dt >= '2026-08-01'` 在 MV 上是扫完 40 行后的运行时过滤，不是分区裁剪。40 行全扫的成本可忽略，这是合理取舍。

### 耗时对比

关掉 SQL 结果缓存（`SET enable_sql_cache = false`），同一 SQL 多次执行取最小值：

| 阶段 | 执行 | 耗时 | 节点 |
|---|---|---|---|
| 基线 | 19:37:43 | 216ms | 10.0.2.12 |
| 基线 | 19:39:38 | **142ms** | 10.0.2.17 |
| 改写后 | 416995 | 173ms | 10.0.2.12 |
| 改写后 | 416996 | 165ms | 10.0.2.12 |
| 改写后 | 416997 | **163ms** | 10.0.2.12 |

**扫描量降了 80 倍，耗时反而升了 15%（142ms → 163ms）。**

### 数据一致性

```
base_total  22948400.00
mv_total    22948400.00
```

9 万行求和与 40 行求和分毫不差。逐行抽查也与基线完全一致（如 `2026-08-02 South = 574742.50`）。

**改写没有丢数、没有算错。这是本实验唯一不能出错的部分。**

---

## 七、核心结论：为什么改写成功却没变快

这是本次实验最有价值的发现。

**原因一：瓶颈不在扫描。**

9 万行只有 2 列参与计算（`dt` DATE 4 字节 + `amount` DECIMAL 8 字节），总读取量约 **1MB**。列存 + 向量化扫 1MB 是毫秒级的事。

142ms 里绝大部分是固定开销：SQL 解析、Nereids 计划生成、元数据查询、结果集序列化、HTTP 往返。**这些与数据量完全无关**，扫 9 万行和扫 40 行都要付。

**原因二：并行度被砍掉了。**

基表 **80 个 tablet**（10 分区 × 8 桶），可多线程并行扫，每 tablet 分摊 1125 行。
物化视图 **1 个 tablet**（`BUCKETS 1`）只能单线程扫。

数据从 9 万行降到 40 行省下的时间，被「80 路并行变成 1 路」抵掉大半，加上改写本身的 MV 可用性检查，净结果是略亏。

**原因三：21ms 的差接近噪声。**

基线两次自己就差 74ms（不同 FE 节点的缓存状态不同）。

### 这个结论的意义

> 物化视图在本数据集上透明改写成功（`tablets 80 → 1`，`cardinality 90000 → 40`），但端到端耗时未改善，反而上升 15%。原因是 9 万行、2 列的扫描量远未构成瓶颈，固定开销主导；且 MV 单桶使并行度从 80 降到 1。

它证明的是**「学会了看物理指标，而不是看耗时数字拍脑袋」**——比编一个「快了 3 倍」的漂亮结论有价值。

**物化视图真正赚钱的场合**：千万行以上、聚合列多、有 `COUNT DISTINCT` 或多层聚合、扫描成为瓶颈时。此时 80 倍扫描量差异才会体现到端到端耗时上。

**如果要让本实验的物化视图真正见效**，需要两件事同时做：把数据量提到千万级（让扫描成为瓶颈），并给 MV 合理分桶（保住并行度）。

---

## 八、知识点映射（考纲 TCHouse 13%）

| 考纲要求 | 本实验覆盖情况 |
|---|---|
| 数据模型选择（Aggregate/Unique/Duplicate） | ✅ 完整覆盖，并实测 MoW 的硬约束 |
| 分区策略与分区裁剪 | ✅ `partitions=10/10 → 2/10`，tablets 80 → 16 |
| 分桶策略与数据倾斜 | ✅ `tablets=80/80` 与 10×8 精确吻合 |
| 物化视图与查询加速 | ✅ 同步/异步两类都试了，改写验证完整 |
| 查询计划与性能分析 | ✅ EXPLAIN 逐节点读，Profile 因界面无入口未取到 |
| 存算分离架构 | ✅ `storage_vault_name = s3_vault` 实测证据 |

覆盖度评估：**约 80%**。缺口是 Query Profile 的完整火焰图——控制台勾了「打开查询分析Profile」，但执行后没有找到 Profile 入口，只能用 EXPLAIN + 执行记录耗时替代。

---

## 九、证据清单

| 编号 | 内容 | 序号 / 值 |
|---|---|---|
| 输入 | 90000 行，10 分区，每天 9000 | 416977 / 416978 / 416980 |
| 建表 | 6 列，10 分区，`UNIQUE KEY(order_id, dt)` | 416960 |
| 导入 | 90000 行耗时 1143ms | 416976 |
| 基线扫描 | `partitions=10/10, tablets=80/80, cardinality=90000` | 416984 |
| 分区裁剪 | `partitions=2/10, tablets=16/16, cardinality=18000` | 416986 |
| MV 定义 | 异步 MV，Duplicate Key，s3_vault | 416991 + `mv-definition.csv` |
| 改写生效 | `TABLE: mv_dt_region_revenue, tablets=1/1` | 416992 |
| 复测耗时 | 173 / 165 / 163 ms | 416995–416997 |
| 数据一致 | `base_total = mv_total = 22948400.00` | 417001 |
| 清理 | 集群列表 0 条 | 截图 |

---

## 十、复盘

**1. 手册为什么会给不能执行的 SQL？**

四处分歧全部指向同一个模式：手册描述的是**设计意图**（「按天分区、按订单 ID 分桶、建物化视图」），不是可直接粘贴的代码。真实环境有版本约束（MoW 要求分区列在 key 里、同步 MV 不允许聚合），手册无法覆盖所有内核版本。

**读手册的正确方式**：把它当需求文档，不当代码库。

**2. 为什么「优化成功」反而要写进报告？**

因为它是真实结果。如果只记录「改写生效」，会误导读者以为物化视图一定能提速。把这个反例写清楚，反而证明了实验方法是对的——**先定义指标（tablets/cardinality），再看结论，而不是反过来**。

**3. 这次最该记住的一条经验是什么？**

**测量之前先消除噪声源。** 关 SQL 缓存、注意到 FE 节点差异、多次取最小值，这三件事如果不做，142ms 和 163ms 的差异完全可能被解读成「物化视图有效」。

**4. 如果重做一次，会改什么？**

- 数据量提到 500 万行以上，让扫描真正成为瓶颈
- MV 分 8 桶而不是 1 桶，保住并行度
- 提前确认 Profile 入口位置，把扫描行数这个最精确的指标拿到

---

## 十一、清理

| 资源 | 状态 |
|---|---|
| `dp-tchouse-lab4` 集群 | 已销毁，列表 0 条 |
| `vpc-dp-lab3` / `subnet-lab3-gz6` | **保留**，Lab 5、Lab 6 复用 |

## 十二、成本

| 项目 | 时长 | 单价 | 金额 |
|---|---|---|---|
| TCHouse-D 存算分离 4 核 16GB | 40 分钟 | 1.34 元/小时 | ≈ 0.90 元 |

对比 Lab 3（16 核 32GB + CKafka，4.5 元），本实验降到 **0.9 元**，因为规格减到 4 核且不需要消息队列。选型一刻的决策省了 62%。