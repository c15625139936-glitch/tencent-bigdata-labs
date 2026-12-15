-- Lab 6 / 步骤 6：血缘验证
--
-- 手册的观察重点：「血缘是否能追溯到源表、字段和目标表」。
--
-- WeData 会自动生成血缘图。DLC 没有这个功能，只能靠元数据和执行计划反推。
-- 下面每一条都是在回答「这条数据从哪来」。

-- ============================================================
-- 6.1 表级血缘：目标表 → 源表
-- ============================================================

-- 查加工层表的物理位置和格式
DESCRIBE FORMATTED dp_lab6.dws_region_revenue;

-- 重点三行：
--   Provider  = iceberg
--   Location  = cosn://dp-chenjy-lake-2026-<APPID>/warehouse/dp_lab6.db/dws_region_revenue
--   Table Properties 里能看到 iceberg 的 table_type / write.format.default
--
-- 这条证明了「表落在哪」，但不能证明「数据从哪来」。
-- 表级血缘要靠执行计划。

-- ------------------------------------------------------------
-- 6.2 用 EXPLAIN 提取真实的数据来源
-- ------------------------------------------------------------
EXPLAIN
SELECT region, COUNT(*), SUM(amount)
FROM dp_lab6.stg_orders
WHERE dt = '2026-08-13'
GROUP BY region;

-- 在输出里找这两类节点：
--   Scan iceberg dp_lab6.stg_orders       ← 数据源
--   HashAggregate / Aggregate             ← 加工动作
--
-- 这是「血缘」在本地的可行替代：执行计划就是引擎自己记录的数据流。
-- 但它只在执行时存在，不会像 WeData 那样沉淀成可查询的图谱。

-- ------------------------------------------------------------
-- 6.3 字段级血缘：谁引用了 amount
-- ------------------------------------------------------------

-- 从表结构看字段定义
DESCRIBE dp_lab6.dws_region_revenue;

-- 人工映射（这就是字段级血缘）：
--   dws_region_revenue.region        <- stg_orders.region
--   dws_region_revenue.order_cnt     <- COUNT(stg_orders.order_id)
--   dws_region_revenue.total_amount  <- SUM(stg_orders.amount)
--   dws_region_revenue.avg_amount    <- AVG(stg_orders.amount)
--   dws_region_revenue.max_event_time<- MAX(stg_orders.event_time)
--   dws_region_revenue.dt            <- stg_orders.dt
--
-- 再往上一层：
--   stg_orders.amount     <- curated_orders.amount   （Lab 1 落地）
--   stg_orders.event_time <- curated_orders.event_time
--
-- 完整链路：
--   COS 原始 CSV
--     -> dp_lab.curated_orders (Lab 1, Iceberg)
--       -> dp_lab6.stg_orders (Lab 6 prepare, 清洗去重)
--         -> dp_lab6.dws_region_revenue (Lab 6 transform, 聚合)
--           -> dp_lab6.dq_result (Lab 6 quality, 旁路校验)

-- ------------------------------------------------------------
-- 6.4 证明「改一个字段会波及哪些下游」
-- 这是血缘真正的用途：影响面分析
-- ------------------------------------------------------------

-- 假设要把 amount 从 DOUBLE 改成 DECIMAL(18,2)。
-- 哪些地方会受影响？找所有引用它的表：
SELECT
  'dws_region_revenue.total_amount' AS affected_column,
  'SUM(amount)' AS expression
UNION ALL SELECT 'dws_region_revenue.avg_amount', 'AVG(amount)'
UNION ALL SELECT 'dq_result.negative_amount', 'WHERE amount < 0'
UNION ALL SELECT 'dq_result.null_amount', 'WHERE amount IS NULL'
UNION ALL SELECT 'dq_result.total_conservation', 'SUM(amount) vs SUM(total_amount)';

-- 这个查询本身没有技术含量（是手写的常量），但它体现的思考方式是：
-- 改字段前先列出所有引用点。WeData 的字段级血缘就是把这个过程自动化。
-- 没有平台时，这一步只能靠人维护文档——这就是平台存在的价值。

-- ------------------------------------------------------------
-- 6.5 用 INFORMATION_SCHEMA 查表级元数据（Spark 3.x 支持）
-- ------------------------------------------------------------
SHOW TABLES IN dp_lab6;

SELECT table_name, table_type, create_time
FROM dp_lab6.information_schema.tables
WHERE table_schema = 'dp_lab6';

-- 如果这句报错，说明这个版本的 DLC 不暴露 information_schema，
-- 用 SHOW TABLES 和 DESCRIBE 替代即可。这个差异要在报告里记一笔。