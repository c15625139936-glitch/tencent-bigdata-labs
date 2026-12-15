-- Lab 6 / 步骤 6：血缘验证
--
-- 手册观察重点：「血缘是否能追溯到源表、字段和目标表」。
--
-- WeData 会自动生成血缘图。DLC 没有这个功能，
-- 只能靠元数据和执行计划反推。下面每条都在回答「这条数据从哪来」。

-- ============================================================
-- 6.1 表级：目标表落在哪
-- ============================================================
DESCRIBE FORMATTED dp_lab6.dws_region_revenue;

-- 重点看：
--   Provider  = iceberg
--   Location  = cosn://dp-chenjy-lake-2026-<APPID>/warehouse/dp_lab6.db/dws_region_revenue
--
-- 这证明了「表落在哪」，但证明不了「数据从哪来」。
-- 表级血缘要靠执行计划。

-- ------------------------------------------------------------
-- 6.2 用 EXPLAIN 提取真实数据来源
-- ------------------------------------------------------------
EXPLAIN
SELECT region, COUNT(*), SUM(amount)
FROM dp_lab6.stg_orders
WHERE dt = '2026-08-13'
GROUP BY region;

-- 在输出里找：
--   Scan iceberg dp_lab6.stg_orders     <- 数据源
--   HashAggregate / Aggregate           <- 加工动作
--
-- 这是「血缘」在本地最接近的替代：执行计划就是引擎自己记录的数据流。
-- 但它只在执行时存在，不会像 WeData 那样沉淀成可查询的图谱。

-- ------------------------------------------------------------
-- 6.3 字段级血缘
-- ------------------------------------------------------------
DESCRIBE dp_lab6.dws_region_revenue;

-- 人工映射（这就是字段级血缘）：
--   dws_region_revenue.region         <- stg_orders.region
--   dws_region_revenue.order_cnt      <- COUNT(stg_orders.order_id)
--   dws_region_revenue.total_amount   <- SUM(stg_orders.amount)
--   dws_region_revenue.avg_amount     <- AVG(stg_orders.amount)
--   dws_region_revenue.max_event_time <- MAX(stg_orders.event_time)
--   dws_region_revenue.dt             <- stg_orders.dt
--
-- 再往上一层：
--   stg_orders.* <- dp_lab.orders.*   （Lab 1 落地，dt 由 date 转 string）
--
-- 完整链路：
--   COS 原始 CSV
--     -> dp_lab.orders                    (Lab 1, curated Parquet/Iceberg)
--       -> dp_lab6.stg_orders             (Lab 6 prepare, 规范化 + 去重)
--         -> dp_lab6.dws_region_revenue   (Lab 6 transform, 区域聚合)
--           -> dp_lab6.dq_result          (Lab 6 quality, 旁路校验)

-- ------------------------------------------------------------
-- 6.4 影响面分析：改一个字段会波及什么
-- 这是血缘真正的用途
-- ------------------------------------------------------------

-- 假设要把 amount 从 DECIMAL(18,2) 改成 DECIMAL(20,4)。
-- 哪些地方会受影响？
SELECT 'dp_lab6.stg_orders.amount'                AS affected_object, '直接复制' AS how
UNION ALL SELECT 'dp_lab6.dws_region_revenue.total_amount', 'SUM(amount)'
UNION ALL SELECT 'dp_lab6.dws_region_revenue.avg_amount',   'AVG(amount)'
UNION ALL SELECT 'dp_lab6.dq_result.negative_amount',       'WHERE amount < 0'
UNION ALL SELECT 'dp_lab6.dq_result.null_amount',           'WHERE amount IS NULL'
UNION ALL SELECT 'dp_lab6.dq_result.total_conservation',    'SUM(amount) 与 SUM(total_amount) 相减，精度阈值 0.01';

-- 这个查询本身是手写常量，没有技术含量。
-- 但它体现的思考方式是：改字段前先列出所有引用点。
-- WeData 的字段级血缘就是把这个过程自动化。
-- 没有平台时只能靠人维护文档——这就是平台存在的价值。

-- ------------------------------------------------------------
-- 6.5 表级元数据（如果这个版本支持 information_schema）
-- ------------------------------------------------------------
SHOW TABLES IN dp_lab6;

SELECT table_name, table_type
FROM dp_lab6.information_schema.tables
WHERE table_schema = 'dp_lab6';

-- 如果这句报错，说明该版本 DLC 不暴露 information_schema，
-- 用 SHOW TABLES + DESCRIBE 替代。这个差异要在报告里记一笔。