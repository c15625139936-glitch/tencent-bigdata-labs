# Lab 6 实验报告：批处理编排、质量规则与血缘追踪

> 对应手册 p47–56，考纲第 8 章，官方时长 75 分钟。
> 实际执行日期：2026-12-15，地域 ap-guangzhou。

---

## 一、目标与考纲映射

Lab 6 在考纲里叫「数据开发治理平台 WeData」，占 **15%**，是六个产品模块里分值最高的一块。手册给的三类角色诉求很明确：

| 角色 | 需要什么证据 |
|---|---|
| 业务分析师 | 昨天的区域营收对不对、什么时候能看 |
| 平台工程师 | 任务能不能按时跑、失败了重试几次、血缘能不能追 |
| 值班工程师 | 数据不对时，先看哪张表、哪个分区、哪条规则 |

这三条对应四类治理对象：**任务、质量、资产、血缘**。

---

## 二、成本决策：为什么没用 WeData

WeData 是**纯包年包月**产品，没有任何按量计费入口：

| 项目 | 价格 |
|---|---|
| 专业版 | 4,800 元/月 |
| 调度资源（测试规格） | 600 元/月 |
| **合计起售价** | **5,400 元/月** |

官方文档明确写「产品版本为必选付费项目」。另外两条低成本路径也走不通：

- **新客户免费体验 1 个月**：仅限企业用户、每月限量 200 个，点进去是**销售线索问卷**（要填公司名称、行业、规模），不是自助开通。
- **99 元活动包**：需确认当期有效性，且即便有效也超出本实验预算。

**决策：用 DLC Spark 模拟三段 DAG。**

引擎配置：`dp-spark-lab6`，Standard-S 1.1，**16 CU**，按量 **5.60 元/小时**（0.35 元/CU/小时），仅执行时计费，空闲可挂起不产生费用。

> 注意：DLC 购买页默认是 **128 CU / 44.80 元/小时**，必须手动点选带「测试环境」标签的 16 CU。这是本实验最大的成本陷阱，点错一次一小时就是 44 块。

---

## 三、能力覆盖对照

既然产品换成了 DLC，"实验 6" 的六个能力点覆盖度必须诚实标出来：

| 手册能力点 | 模拟情况 | 覆盖度 |
|---|---|---|
| 参数化 `biz_date` | 手工替换日期常量 | 部分覆盖 |
| 三段 DAG 依赖 | 顺序执行，无依赖编排 | 部分覆盖 |
| 质量规则 + 门禁 | 完整实现，含五条规则与阻断判定 | 完整覆盖 |
| 幂等重跑 | 完整验证，含不幂等反例 | 完整覆盖 |
| 血缘追踪 | `EXPLAIN` + `DESCRIBE FORMATTED` 反推 | 部分覆盖 |
| 调度器 / 任务发布流程 / 告警通道 | 无法模拟 | 无 |

**整体考纲覆盖约 60%。** 缺的主要是 WeData 作为"平台"的部分（调度、发布、告警配置），SQL 层的治理逻辑全部落到了。

---

## 四、四类实测与假设不符

写 SQL 之前先做了 preflight，结果官方脚本里的字段假设有四处不成立：

| 官方假设 | 实测情况 |
|---|---|
| 表名 `dp_lab.curated_orders` | `dp_lab` 下只有 `orders`、`orders_iceberg`、`orders_raw`，无 `curated_orders` |
| `amount` 是 DOUBLE | 实际 `decimal(18,2)` |
| `dt` 是 STRING | 实际 `date`，写入时需 `CAST(dt AS STRING)` |
| `orders_iceberg` 含 `coupon_id` | 不含——印证 Lab 2 的 `VERSION AS OF` 回退把 schema 一起退了 |

这四处如果不查，第一条 SQL 就会全部报错。

---

## 五、执行记录

### 5.1 Prepare（12 行）

| 操作 | 耗时 |
|---|---|
| `CREATE DATABASE dp_lab6` | 123 ms |
| `DROP TABLE IF EXISTS dp_lab6.stg_orders` | 321 ms |
| `CREATE TABLE dp_lab6.stg_orders`（8 列，Iceberg） | 1 s |
| `INSERT OVERWRITE`（去重写入） | 6 s |
| 验证 `COUNT(*)` / `COUNT(DISTINCT order_id)` | **12 / 12** |

设计要点：prepare **只做类型转换和去重，不过滤任何业务数据**。原稿里写过 `WHERE amount IS NOT NULL`，会把脏数据提前洗掉，导致后面的质量规则永远通过——那就失去了实验意义。脏数据要留给质量层去发现。

### 5.2 Transform（4 行）

| 操作 | 耗时 |
|---|---|
| `DROP TABLE dws_region_revenue` | 293 ms |
| `CREATE TABLE`（6 列） | 1 s |
| `INSERT OVERWRITE`（按 region 聚合） | 2 s |

聚合结果：

| region | order_cnt | total_amount | avg_amount |
|---|---|---|---|
| East | 4 | 905.90 | 226.48 |
| North | 2 | 519.80 | 259.90 |
| South | 4 | 302.00 | 75.50 |
| West | 2 | 114.00 | 57.00 |

**对账：`stg_total = dws_total = 1841.70`**，两条独立计算路径完全一致。

### 5.3 质量规则与门禁

在官方三条规则之外补了两条，共五条：

| 规则 | 阈值 | 结果 |
|---|---|---|
| `row_count > 0` | > 0 | true（值 4） |
| `duplicate_order_id = 0` | = 0 | true（值 0） |
| `null_amount = 0` | = 0 | true（值 0） |
| `negative_amount = 0` | = 0 | true（值 0） |
| `total_conservation` | ≤ 0.01 | true（值 0.00） |

门禁判定：`failed_rules = 0`，`gate_result = PASS - 放行下游`。

**为什么补两条：**

- `null_amount = 0` 来自官方 `quality_sample.csv` 的期望列，手册 SQL 漏了。
- `total_conservation` 是核心补强。前四条规则有一个共同盲区：如果上游把 `region` 写成空，`GROUP BY region` 会把它归成一组，行数照常、重复照常为 0、金额也不为负——**四条全过，但钱少了**。守恒规则不检查任何单表，只问加工前后总额是否一致，专门防这类静默丢数。

### 5.4 幂等验证

`INSERT OVERWRITE` 重跑 prepare + transform 各一次，基线从 `12 / 4 / 1841.70` 重查仍是 `12 / 4 / 1841.70`——**加工链路幂等成立**。

但质量结果表用了 `INSERT INTO`，同一段 SQL 连续执行三次，`dq_result` 从 5 条涨到 **10 条、15 条**。

这是生产里最容易被忽略的不幂等：质量结果表本身没做幂等设计，攒一个月就变成重复数据垃圾场，所有"取当天结果"的看板都会飘。

修复方式：`DELETE FROM ... WHERE biz_date=...` 后重插，或直接改 `INSERT OVERWRITE`。Iceberg 原生支持 `DELETE`，不需要像 Hive 那样重写整个分区。

### 5.5 受控故障

造了一张 15 行的脏表 `stg_orders_faulty`：12 行正常 + 1 条重复主键 + 1 条负金额 -150 + 1 条 region 为空但金额 200。

四条规则的反应：

| 指标 | 值 |
|---|---|
| `row_count` | 15 |
| `dup_cnt` | 1 |
| `neg_cnt` | 1 |
| `null_region_cnt` | 1 |

**关键判断：`row_count = 15 > 0`，通过。** 如果门禁只有这一条规则，这批脏数据会直接放行。

污染下游演示——加工时加了 `AND region IS NOT NULL`（现实里最常见的"顺手过滤脏数据"写法）：

| 指标 | 值 |
|---|---|
| `faulty_total` | 2020.20 |
| `dws_total` | 1820.20 |
| **`diff`** | **200.00** |

那 200 块随 region 为空一起消失了，**没有任何一层报错**。行数正常、报表照常生成、只有金额少了。

这就是"静默丢数"的完整定义，也是只有 `total_conservation` 能抓住的场景。

---

## 六、血缘反推

WeData 的血缘靠元数据服务自动抓取，DLC 只能人工反推，但底层依据是一样的。

### 6.1 物理存储位置

`DESCRIBE FORMATTED dp_lab6.dws_region_revenue` 返回：

```
Name      DataLakeCatalog.dp_lab6.dws_region_revenue
Type      MANAGED
Location  cosn://dlcf0cd-.../1312833792/warehouse/dp_lab6.db/dws_region_revenue.1797344891125
Provider  iceberg
Table Properties  [current-snapshot-id=4373532569153622822, format=iceberg/parquet, format-version=2, ...]
```

同时可见 Iceberg 特有的元数据列：`_spec_id`、`_partition`、`_file`、`_pos`、`_deleted`。这些是 Iceberg v2 的行级元数据，`_file` 和 `_pos` 是行级更新/删除的定位依据。

### 6.2 执行计划里的扫描源

```
EXPLAIN SELECT region, SUM(amount) FROM dp_lab6.stg_orders WHERE dt='2026-08-13' GROUP BY region;
```

物理计划末尾：

```
+- BatchScan DataLakeCatalog.dp_lab6.stg_orders[region#2820, amount#2821, dt#2824]
   DataLakeCatalog.dp_lab6.stg_orders (branch=null) [filters=dt IS NOT NULL]
```

**执行计划里写明了上游表全名和实际读取的三个字段**，这是引擎层能给出的最强血缘证据。WeData 把这件事自动化成可视图，但依据就是这张计划。

### 6.3 字段级血缘

```
dp_lab.orders（源表，12 行）
  ↓ prepare：按 order_id 去重、dt 转 STRING、不过滤业务数据
dp_lab6.stg_orders（12 行）
  ↓ transform：按 region + dt 聚合
dp_lab6.dws_region_revenue（4 行）
```

| 目标字段 | 来源 | 类型 |
|---|---|---|
| `region` | `stg_orders.region` | 直接映射 |
| `order_cnt` | `COUNT(*)` | 聚合派生 |
| `total_amount` | `SUM(stg_orders.amount)` | 聚合派生 |
| `avg_amount` | `AVG(stg_orders.amount)` | 聚合派生 |
| `max_event_time` | `MAX(stg_orders.event_time)` | 聚合派生 |
| `dt` | `stg_orders.dt` | 分区键透传 |

**直接映射和聚合派生的区别很重要**：直接映射字段上游改类型下游必崩，聚合派生字段上游多一行就变数。下游出问题时，这两类要查的地方完全不同。

---

## 七、实测偏差清单

| 编号 | 手册/预期 | 实测 | 处理 |
|---|---|---|---|
| 1 | 表名 `curated_orders` | `dp_lab.orders` | 全部 SQL 重写 |
| 2 | `amount` DOUBLE | `decimal(18,2)` | 目标表同步用 DECIMAL |
| 3 | `dt` STRING | `date` | 写入时 `CAST(dt AS STRING)` |
| 4 | `orders_iceberg` 有 `coupon_id` | 没有 | 印证 Lab 2 回退含 schema |
| 5 | WeData 可按需开通 | 5,400 元/月起，无按量 | 改 DLC 模拟 |
| 6 | 首次查询可用 | `Data engine not found` | 硬刷新 + 新查询标签 |
| 7 | 质量表用 `INSERT INTO` | 重跑翻倍，5→10→15 | `DELETE` + 重插 |

---

## 八、复盘四问

**1. 这个实验真正教的是什么？**

不是写 SQL，是**在数据出错之前拦住它**。SQL 写对只保证这一次跑通，规则设计才保证以后N次都不出错。手册故意让 `quality_sample.csv` 比 `wedata_quality.sql` 多两列，就是要你自己发现"官方规则不完整"。

**2. 为什么用 DLC 模拟还算做了实验？**

因为实验的核心是治理逻辑，不是控制台点击。质量规则怎么写、门禁怎么判、幂等怎么保、血缘怎么追——这四件事在任何引擎上都一样。丢掉的只有调度器、发布流程、告警通道，这三块是产品功能，不是方法论。

**3. 成本控制的关键在哪？**

在打开购买页的第一秒。DLC 默认 128 CU 是 44.80 元/小时，手动改 16 CU 就是 5.60 元/小时，差 8 倍。整个实验 30 分钟左右，总共 **2.5–3.0 元**。如果忘了改，同样时间就是 20 元以上。

**4. 如果真上 WeData，这套 SQL 能直接用吗？**

大部分能。质量规则要改写成 WeData 的规则配置界面（`row_count > 0`、`duplicate(order_id) = 0` 这些表达式它认识），DAG 依赖要配成 `prepare_orders >> transform_orders >> quality_orders`，`biz_date` 改成 `${yyyy-MM-dd}` 参数。SQL 主体不用动。

---

## 九、清理

| 资源 | 操作 | 状态 |
|---|---|---|
| DLC 引擎 `dp-spark-lab6` | 控制台删除 | 待执行 |
| `dp_lab6` 库与 5 张表 | 保留（存储极小，不单独计费） | 保留 |
| `vpc-dp-lab3` / 两个子网 | 保留供后续复用 | 保留 |

注：DLC 标准 Spark 空闲不计费，但引擎会占配额，实验结束后应删除。

---

## 十、成本核算

| 项目 | 单价 | 用量 | 金额 |
|---|---|---|---|
| DLC 标准 Spark 16 CU | 5.60 元/小时 | 约 30 分钟 | **约 2.80 元** |

对比方案：WeData 专业版 + 调度资源 = **5,400 元/月起**，是本次成本的 **1,900 倍以上**。

> 腾讯云账单 T+1 出具，精确金额需次日到费用中心核对。