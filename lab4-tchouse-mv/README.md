# Lab 4 · TCHouse-D 建模与物化视图查询加速

## 实验目标

从业务查询反推模型、分区和分桶，再用物化视图减少重复聚合。核心不是「跑通」，而是**用 Query Profile 证明扫描量真的下降了**。

手册「架构与概念预热」给了四问，本实验逐一回答：

| 设计点 | 要回答的问题 | 本实验的选择 | 证据 |
|---|---|---|---|
| 模型 | 追加、更新还是预聚合？ | Unique Key 按 order_id 更新 | 业务主键与更新语义 |
| 分区 | 主要过滤条件是什么？ | 按 dt 天级分区 | 查询 SQL 与分区字段 |
| 分桶 | 如何减少数据重分布？ | HASH(order_id) 8 桶 | 聚合字段基数 |
| 加速 | 是否真的减少扫描？ | 同步物化视图预聚合 | Profile 与耗时对比 |

## 与手册原文的差异

**手册的建表语句缺分区定义，直接执行会报错：**

```sql
-- 手册原文
CREATE TABLE orders (...) UNIQUE KEY(order_id)
PARTITION BY RANGE(dt)
DISTRIBUTED BY HASH(order_id) BUCKETS 8;
```

`PARTITION BY RANGE(dt)` 后面必须跟具体的 `PARTITION pXXX VALUES [...]` 列表，否则 Doris 不知道要建哪些分区。本仓库的 `02-create-table.sql` 补了 10 个天级分区。

这和 Lab 2 的 `PARTITIONED BY (days(event_time))` 是同一类问题：**手册给的是意图示意，不是可执行语句。**

## 为什么不用 Lab 1 的 12 行数据

样本太小时物化视图的收益完全看不出来，耗时差异会被噪声淹没。手册在「受控故障」一节专门写了「样本是否过小」这个陷阱。

本实验用 `numbers()` 表函数生成 **9 万行**：10 天 × 4 区域 × 50 商品 × 450 单/组合。生成规则纯 SQL 内联，不依赖外部文件。

## 执行顺序

| 步 | 文件 | 关键检查 | 预期 |
|---|---|---|---|
| 0 | `sql/00-preflight.sql` | `numbers()` 是否可用 | 返回 10 行；报错则用方案 B |
| 1 | `sql/01-create-database.sql` | 库 `dp_lab4` | 出现 |
| 2 | `sql/02-create-table.sql` | 6 列、10 个分区 | `SHOW PARTITIONS` 10 行 |
| 3 | `sql/03-load-data.sql` | 行数、唯一性 | 90000 行，无重复主键 |
| 4 | `sql/04-baseline-query.sql` | **勾上「查询分析 Profile」** | 40 行，记录耗时 |
| 5 | `sql/05-create-mv.sql` | EXPLAIN 是否命中 MV | 出现 `mv_dt_region_revenue` |
| 6 | 复测同一 SQL | 结果与基线逐行一致 | 40 行，耗时下降 |

**第 4 步一定要先勾「打开查询分析 Profile」**，SQL 工作区工具栏右侧有这个复选框。不勾的话拿不到 Profile，就无法证明扫描量变化。

## 预期结果

| 查询 | 返回行数 | 说明 |
|---|---|---|
| `WHERE dt >= '2026-08-01' GROUP BY dt, region` | **40** | 10 天 × 4 区域 |
| 同上，无 WHERE | **40** | 同样 40 行，但扫描全部 10 分区 |
| `WHERE dt >= '2026-08-09' GROUP BY dt, region` | **8** | 2 天 × 4 区域，只扫 2 分区 |
| 物化视图复测 | **40** | 与基线逐行一致 |

金额是伪随机生成的，不预设具体合计值。**行数才是可验证的预期**，金额用来做一致性比对。

## 排错对照

| 现象 | 定位路径 |
|---|---|
| 建表报分区语法错 | `PARTITION BY RANGE(dt) (...)` 后面的括号和 VALUES 区间必须完整 |
| `numbers()` 报未知表函数 | 换 `03-load-data.sql` 的方案 B（UNION ALL 构造，27000 行） |
| 灌数后行数不是 90000 | Unique Key 模型去重了，说明 order_id 生成有重复，检查 LPAD 补零 |
| 物化视图建了但 EXPLAIN 不命中 | 四条原因见 `05-create-mv.sql` 末尾：聚合函数不匹配、多选列、WHERE 超范围、改写开关被关 |
| 耗时没变化 | 先看 EXPLAIN 是否命中 MV，再看是否被查询缓存干扰 |
| 查询变慢 | 手册提示：检查分区裁剪、数据倾斜、是否需要重分布 |

## 关键概念

**同步物化视图 vs 异步物化视图**

| | 同步 | 异步 |
|---|---|---|
| 基表数量 | 单表 | 多表 join |
| 刷新 | 写入时自动同步 | 手动或定时 |
| 透明改写 | 支持，SQL 不用改 | Doris 2.1+ 支持部分场景 |
| 适用 | 单表聚合加速 | 宽表 join 预计算 |

本实验用同步，因为查询是单表 SUM 聚合，正好落在适用范围。

**Unique Key 的代价**

按 order_id 去重意味着同一订单写多次只留最新一行。这符合订单状态流转的语义，但代价是不保留变更历史。如果要追溯「订单何时从 CREATED 变成 PAID」，Unique Key 做不到，得用 Duplicate 模型或另建变更日志表。

## 成本

| 资源 | 规格 | 单价 |
|---|---|---|
| TCHouse-D | 存算分离 4 核 16GB，广州六区 | 约 1.34 元/小时 |

只有这一个资源，预计 45 到 60 分钟，成本约 **1.0 到 1.4 元**。比 Lab 3 便宜，因为规格降到了 4 核，且不需要 CKafka。

**注意**：TCHouse-D 创建中就开始计费，且没有暂停选项，必须在实验结束后销毁。

## 清理

1. 删物化视图：`DROP MATERIALIZED VIEW mv_dt_region_revenue;`（可选，随集群一起销毁）
2. 销毁集群：集群列表 → 操作 → 销毁
3. 保留 VPC `vpc-dp-lab3` 与子网 `subnet-lab3-gz6`，后续 Lab 还要用
4. 截图存为 `11_cleanup.png`