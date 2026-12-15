# Lab 4 · TCHouse-D 建模与物化视图查询加速

> 已执行完毕（2026-12-15 19:14–19:54），集群已销毁，成本约 0.90 元。
> 完整分析见 [`../reports/lab4-report.md`](../reports/lab4-report.md)。

## 实验目标

从业务查询反推模型、分区和分桶，再用物化视图减少重复聚合。核心不是「跑通」，而是**用执行计划和物理指标证明改写真的发生了**。

手册「架构与概念预热」四问，本实验逐一回答：

| 设计点 | 要回答的问题 | 本实验的选择 | 实测验证 |
|---|---|---|---|
| 模型 | 追加、更新还是预聚合？ | Unique Key + MoW | `__DORIS_DELETE_SIGN__` 出现在谓词 |
| 分区 | 主要过滤条件是什么？ | 按 dt 天级 10 分区 | `partitions=2/10`，tablets 80→16 |
| 分桶 | 如何减少数据重分布？ | HASH(order_id) 8 桶 | `tablets=80/80`（10×8 精确吻合） |
| 加速 | 是否真的减少扫描？ | 异步物化视图 | `tablets 80 → 1` |

## 四处手册差异（全部会直接报错）

手册 p31–38 的 SQL 不能直接执行。四处分歧是同一个模式：**手册描述的是设计意图，不是可粘贴的代码**。

| # | 手册写的 | 实际结果 | 修正 |
|---|---|---|---|
| 1 | `PARTITION BY RANGE(dt)` 后直接接 `DISTRIBUTED BY` | 语法错，缺分区定义 | 补 10 个 `PARTITION pXXX VALUES [...]` |
| 2 | `UNIQUE KEY(order_id)` + 按 dt 分区 | `Error 1105: Merge-on-Write table's partition column must be KEY column` | 改 `UNIQUE KEY(order_id, dt)` |
| 3 | 「创建物化视图」（同步） | `Error 1105: The materialized view of unique table must not has grouping columns` | 改用**异步**物化视图 |
| 4 | — | `SHOW MATERIALIZED VIEWS` / `information_schema.materialized_views` 均不存在 | 只用 `SHOW CREATE MATERIALIZED VIEW` |

**差异二的原理**：MoW 写入时就把同 key 的旧行标成删除（delete bitmap），bitmap 按分区组织，所以分区列必须在 KEY 里，否则引擎无法把「哪一天」和「哪条 key」对应起来。代价是唯一性约束从 `order_id` 变成 `(order_id, dt)`——同一订单跨天更新会变成两行。

**差异三的原理**：同步物化视图是「基表的另一个物理索引」，不是独立副本。Unique 表靠 key 定位每行做 MoW 更新，MV 一旦聚合，一行基表数据不再对应一行 MV 数据，delete bitmap 无法映射。所以 Unique 表上的同步 MV 严禁 GROUP BY。

## 为什么不用 Lab 1 的 12 行数据

样本太小时物化视图的收益完全看不出来，耗时差异会被噪声淹没。手册「受控故障」一节专门写了「样本是否过小」这个陷阱。

本实验用 `numbers()` 表函数生成 **9 万行**：10 天 × 4 区域 × 50 商品。生成规则纯 SQL 内联，不依赖外部文件。

**9 万行导入耗时 1143ms**（序号 416976），列存 + 向量化写入，不是逐行插入。

## 执行顺序（实测序号）

| 步 | 文件 | 关键检查 | 实测结果 |
|---|---|---|---|
| 0 | `sql/00-preflight.sql` | `numbers()` 可用 | 返回 0–9，可用 |
| 1 | `sql/01-create-database.sql` | 库 `dp_lab4` | 416956 |
| 2 | `sql/02-create-table.sql` | 6 列、10 分区 | 416960，511ms |
| 3 | `sql/03-load-data.sql` | 90000 行、无重复 | 416976，1143ms |
| 4 | `sql/04-baseline-query.sql` | 勾 Profile，记录耗时 | 416977–416986 |
| 5 | `sql/05-create-mv.sql` | EXPLAIN 是否命中 MV | 416988 → 416992 命中 |

**第 4 步一定要先勾「打开查询分析Profile」**，否则拿不到 Profile。但本内核的 Profile 界面入口没找到，最终用 EXPLAIN + 执行记录耗时替代。

## 关键实测数据

### 分区裁剪

| 查询 | partitions | tablets | cardinality |
|---|---|---|---|
| `dt >= '2026-08-01'` | 10/10 | 80/80 | 90000 |
| `dt >= '2026-08-09'` | 2/10 | 16/16 | 18000 |

### 物化视图改写

同一句 SQL，SQL 一个字没改：

```
基线：  TABLE: __internal_schema.orders(orders)
        partitions=10/10, tablets=80/80, cardinality=90000

改写后：TABLE: __internal_schema.mv_dt_region_revenue(...)
        partitions=1/1, tablets=1/1
```

### 耗时（关缓存，多次取最小值）

| 阶段 | 耗时 |
|---|---|
| 基线 | 216ms / **142ms**（不同 FE 节点） |
| 改写后 | 173 / 165 / **163ms** |

### 数据一致性

```
base_total  22948400.00
mv_total    22948400.00
```

9 万行求和与 40 行求和分毫不差。**改写没丢数。**

## 为什么改写成功却没变快

**扫描量降了 80 倍，耗时反而升了 15%（142ms → 163ms）。** 这是本实验最有价值的发现。

**一、瓶颈不在扫描。** 9 万行只有 2 列参与计算（`dt` + `amount`），读取量约 1MB。列存扫 1MB 是毫秒级的事。142ms 里绝大部分是固定开销：SQL 解析、计划生成、元数据查询、序列化、HTTP 往返——**与数据量无关**。

**二、并行度被砍掉。** 基表 80 个 tablet 可多线程并行（每 tablet 1125 行），MV 只有 1 个 tablet（`BUCKETS 1`）单线程扫。扫 40 行省下的时间，被「80 路并行 → 1 路」抵掉大半。

**三、21ms 的差接近噪声。** 基线两次自己就差 74ms。

**物化视图真正赚钱的场合**：千万行以上、聚合列多、有 `COUNT DISTINCT` 或多层聚合、扫描成为瓶颈时。要让本实验的 MV 真正见效，需同时做两件事：数据量提到千万级，并给 MV 合理分桶保住并行度。

## 两个值得记住的细节

**`__DORIS_DELETE_SIGN__[#6]`** 出现在 `PREDICATES` 里，是 MoW 的物理证据——每行带一个隐藏删除标记列，扫描时自动过滤被覆盖的旧版本。这个隐藏列也是差异二报错的根源。

**`PREAGGREGATION: ON` 与 `pushAggOp=NONE` 必须一起读。** 前者表示表类型**支持**扫描层预聚合，后者表示**本次没下推**（`region` 不是 key 列）。只看 `ON` 会误判为「已经预聚合、物化视图没意义」。

## 存算分离的实测证据

`SHOW CREATE MATERIALIZED VIEW` 暴露了存储细节：

```
"storage_vault_id" = "1"
"storage_vault_name" = "s3_vault"
"storage_medium" = "hdd"
```

数据落在**对象存储**而非本地盘，这就是「存算分离」的字面含义，也解释了计费口径：按集群创建到销毁的时间算，创建中的等待也在烧钱。

## 排错对照

| 现象 | 原因 |
|---|---|
| 建表报分区语法错 | `PARTITION BY RANGE(dt)` 后必须跟完整的 VALUES 区间列表 |
| `partition column must be KEY column` | MoW 硬约束，分区列必须在 KEY 里 |
| `materialized view of unique table must not has grouping columns` | Unique 表不许建带 GROUP BY 的同步 MV，改用异步 |
| MV 建了但 EXPLAIN 不命中 | 聚合函数不匹配 / 多选列 / WHERE 超范围 / 改写开关关闭 / 数据未就绪 |
| 耗时没变化甚至变慢 | 先确认 EXPLAIN 是否命中；再判断扫描量是否本来就是瓶颈 |

## 成本与清理

| 资源 | 规格 | 时长 | 金额 |
|---|---|---|---|
| TCHouse-D 存算分离 | 4 核 16GB，广州六区，1.34 元/小时 | 40 分钟 | ≈ 0.90 元 |

比 Lab 3（16 核 32GB + CKafka，4.5 元）省 80%，因为规格减到 4 核且不需要消息队列。

清理顺序：

1. `SHOW CREATE MATERIALIZED VIEW mv_dt_region_revenue;` 导出存证
2. 控制台 → 集群列表 → 销毁
3. **保留 VPC `vpc-dp-lab3` 与子网 `subnet-lab3-gz6`**，Lab 5、Lab 6 复用
4. 截图存 `11_cleanup.png`