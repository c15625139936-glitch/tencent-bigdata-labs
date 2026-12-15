# Lab 6 · WeData 批处理编排、质量规则与血缘追踪

> 手册 p47–56，预计 75 分钟
> **WeData 用不了，本实验用 DLC Spark 模拟三段 DAG**
> 成本：0.2–0.5 元（DLC 仅执行时计费）

## 为什么不用 WeData

WeData 是**纯包年包月**产品，没有按量计费：

| 项 | 价格 | 是否必选 |
|---|---|---|
| 专业版 | 4,800 元/月 | 必选 |
| 测试规格调度资源 | 600 元/月 | 必选 |
| **合计** | **5,400 元/月起** | — |

官方文档明确「产品版本为必选付费项目，使用 WeData 服务前需购买开通对应版本」。不能只买 600 元的调度资源。

低成本入口只有两个，都走不通：

- **新客户免费体验 1 个月**：官方写明「仅限企业用户参与，每月限量 200 个」，点进去是销售线索问卷（要填公司名称、行业、规模），不是自助开通。
- **99 元活动包**：需确认当期活动是否还在，且远超本实验预算。

**结论：Lab 6 改造成 DLC Spark 三段 DAG 模拟。**

## 能力覆盖对照

| 考点 | WeData 做法 | 本实验做法 | 覆盖 |
|---|---|---|---|
| 参数化 `${biz_date}` | 平台参数，改日期不动代码 | SQL 里手工替换日期 | 部分 |
| 三段 DAG 依赖 | 画布连线 | 按顺序执行，靠表依赖体现 | 部分 |
| 质量规则 | 规则配置 + 自动阻断 | 5 条 SQL + 结果表 + 门禁判定 | 完整 |
| 幂等重跑 | 平台保证 | `INSERT OVERWRITE` 保证 | 完整 |
| 血缘 | 自动生成图谱 | `EXPLAIN` + `DESCRIBE` 反推 | 部分 |
| 任务发布流程 | 开发/生产隔离、版本管理 | **无法模拟** | 无 |
| 调度器 | 定时、依赖触发、补数 | **无法模拟** | 无 |
| 告警通道 | 邮件/短信/企微 | **无法模拟** | 无 |

**考纲覆盖估计约 60%。** 调度器、发布流程、告警通道是平台本体功能，不买就碰不到。这和三处前序实验的缺口性质相同：Lab 3 的 Oceanus 12%、Lab 2 的 EMR 都这样处理过。

## 架构：三条链路的血缘

```
COS 原始 CSV（Lab 1 上传）
  └─> dp_lab.orders        curated 结果，12 行，dt=2026-08-13（date 类型）
        └─> dp_lab6.stg_orders     prepare：清洗 + 去重
              └─> dp_lab6.dws_region_revenue   transform：按区域聚合
                    └─> dp_lab6.dq_result      quality：旁路校验，不阻断写入
```

注意 `dq_result` 是**旁路**：它读 `stg_orders` 和 `dws_region_revenue`，但不产出业务数据。质量检查的正确位置是「加工完成后、下游刷新前」，而不是链路上的一环。

## 执行顺序

在 DLC「数据探索」的 SQL 编辑器里，**逐条执行**（DLC 一次只稳定支持单语句，多句一起跑容易 `AnalysisException`）。

| 步 | 文件 | 做什么 | 关键预期 |
|---|---|---|---|
| 0 | `sql/00-preflight.sql` | 环境自检 | 表在、12 行、Provider=iceberg |
| 1 | `sql/01-prepare.sql` | 建库 + 准备层写入 | `row_count = distinct = 12` |
| 2 | `sql/02-transform.sql` | 加工层聚合 | `stg_total = dws_total` |
| 3 | `sql/03-quality.sql` | 5 条规则 + 门禁 | 全部 `passed = true` |
| 4 | `sql/04-idempotent.sql` | 重跑两次对比 | 行数、金额都不变 |
| 5 | `sql/05-controlled-failure.sql` | 造 3 种脏数据 | 规则抓到，修复后恢复 |
| 6 | `sql/06-lineage.sql` | 血缘反推 | 能看到 Scan 表名 |

## 实测发现的四处与假设不符

跑之前按官方 SQL 的示例名写了 `dp_lab.curated_orders`，实际落地名不是它：

| 项 | 假设 | 实测 | 后果 |
|---|---|---|---|
| 源表名 | `curated_orders` | **`dp_lab.orders`** | 全部 SQL 报 `TABLE_OR_VIEW_NOT_FOUND` |
| `amount` 类型 | DOUBLE | **`decimal(18,2)`** | 聚合结果类型要跟着改，否则精度口径不一致 |
| `dt` 类型 | STRING | **`date`** | 字面量要写 `DATE '2026-08-13'` |
| `orders_iceberg` 的 `coupon_id` | 应该有（Lab 2 加的） | **没有** | 印证 Lab 2 那次回退把 schema 一起退了 |

第三点值得单独记：`WHERE dt = '2026-08-13'` 在 Spark 里对 date 列也能跑（隐式 cast），**但它能跑不等于它规范**。换个引擎或换个日期格式就可能静默返回空结果——这是「空结果排查」的第一类原因。

## 三个设计要点

### 1. 准备层为什么不能省

源表 `orders` 谁都能查。如果下游直接查它，规范化逻辑（date 转 string、按主键去重）就散落在每个查询里，改一次要改十处。准备层把清洗固定成一个节点，下游只认它。

这是**分层数仓最根本的理由**：不是为了好看，是为了让变更只发生在一处。

### 2. 质量结果必须落表

手册要求「保存查询模板，并记录空结果时的排查顺序」。但更关键的是：**质量结果要可追溯**。

如果只是肉眼看一眼「是 0，没问题」，三个月后没人能回答「8 月 13 号那天质量到底跑过没有、结果是多少」。所以有 `dq_result` 表，每次运行追加一批，带时间戳。

### 3. 门禁不是「看一眼」而是「读判定」

```sql
SELECT SUM(CASE WHEN NOT passed THEN 1 ELSE 0 END) AS failed_rules
FROM dp_lab6.dq_result
WHERE biz_date = '2026-08-13'
  AND check_time = (SELECT MAX(check_time) FROM dp_lab6.dq_result WHERE biz_date='2026-08-13')
```

`failed_rules > 0` 时下游不启动。在 WeData 里这是平台配置项；在 DLC 里只能由调用方判断——**这就是没有调度平台的具体代价**。

## 手册没给、但必须加的两条规则

官方 `wedata_quality.sql` 只给了三条（`row_count > 0`、`duplicate = 0`、`amount >= 0`）。补两条：

**`null_amount = 0`**：来自物料 `quality_sample.csv` 的期望列（`row_count,duplicate_order_id,null_amount,negative_amount,latest_event_time`），手册 SQL 里漏了。

**`total_conservation`（总额守恒）**：加工前后 `SUM(amount)` 必须相等。这条防的是聚合逻辑写错导致静默丢数据——比如 `region` 为 NULL 被 `GROUP BY` 吃掉，`row_count` 照样大于 0，`duplicate` 照样是 0，前三条规则全部通过，但总额已经少了。

**这是 Lab 6 最值得记的一条**：质量规则不能只查「数据脏不脏」，还要查「数据全不全」。

## 官方期望值

`assets-CN/seed-data/quality_sample.csv` 给了 2026-08-13 的标准结果：

```
dt,row_count,duplicate_order_id,null_amount,negative_amount,latest_event_time
2026-08-13,12,0,0,0,2026-08-13T09:10:36Z
```

`sql/03-quality.sql` 最后一节会输出同样的五列，逐列对照即可。

## 成本

| 项 | 说明 |
|---|---|
| DLC 标准 Spark 16 CU | 5.60 元/小时，**仅执行时计费** |
| 本次预计执行时长 | 3–5 分钟（约 15 条语句） |
| 预计成本 | **0.3–0.5 元** |
| 建表/元数据操作 | 不计费 |

DLC 空闲不收费，这是它和 ES、TCHouse-D 最大的区别。跑完把引擎删掉即可，不删也不产生费用（但会占配额）。

## 排错

| 现象 | 原因 | 处理 |
|---|---|---|
| `TABLE_OR_VIEW_NOT_FOUND` | 表名写错（实际是 `dp_lab.orders`，不是 `curated_orders`） | `SHOW TABLES IN dp_lab` 确认真名 |
| `cannot resolve amount` / 类型不匹配 | 字段名或类型不对（`amount` 是 `decimal(18,2)`、`dt` 是 `date`） | `DESCRIBE dp_lab.orders` |
| `data engine not found` | 数据探索没绑上 Spark 引擎 | 硬刷新页面，或在资源管理→标准引擎确认地域是广州 |
| `INSERT OVERWRITE` 后行数翻倍 | 用了 `INSERT INTO` | 改成 `INSERT OVERWRITE` |
| `dws_total != stg_total` | `region` 为 NULL 被 GROUP BY 吃掉 | 查 `null_region_cnt`，NULL 要单独归组 |
| 质量全部通过但报表数字错 | 只查了 row_count，没查守恒 | 加 `total_conservation` 规则 |
| `information_schema.tables` 报错 | 该版本 DLC 不暴露 | 用 `SHOW TABLES` + `DESCRIBE` 替代 |

## 复盘四问（手册 p54）

1. **如果把本实验交给下一位工程师，最容易缺哪一条信息？**
   `${biz_date}` 在 DLC 里的手工替换规则。没有调度平台，日期是硬编码在 SQL 里的，换人接手最容易漏改，导致「跑到昨天的数据上」而且不报错。

2. **结果正确但运行成本/延迟不理想时，下一步先看什么？**
   先看扫描量（DLC 按扫描计费）。`SELECT *` 不带分区过滤是最常见的浪费。本实验每条 SQL 都带 `WHERE dt = ...`，正是为此。

3. **哪些操作可以自动化，哪些必须由平台管理员审批？**
   可自动化：每日重跑、质量规则执行、失败重试 2 次。
   必须审批：改表结构（`ALTER TABLE`）、删除分区、修改质量阈值。阈值放宽等于放弃门禁，不能由写 SQL 的人自己决定。

4. **本实验中哪些结论只适用于样例数据，不能直接推广到生产？**
   12 行数据下，`GROUP BY` 的性能和分片策略毫无参考价值。真实数据量下，`stg_orders` 需要按日期分区 + 分桶，质量规则也要改成抽样或增量校验，不能每次全表扫。