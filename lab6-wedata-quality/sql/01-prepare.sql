-- Lab 6 / 步骤 1：prepare_orders（DAG 的第一个节点）
--
-- 在 WeData 里这对应一个「SQL 开发任务」节点，配置了 biz_date 参数。
-- 在 DLC 里没有参数机制，${biz_date} 必须手工替换成具体日期。
--
-- >>> 这个替换动作本身就是「缺少调度平台」最具体的代价：
-- >>> WeData 里改日期不用动代码，这里每天要改 SQL。

-- ------------------------------------------------------------
-- 1.0 建库（只跑一次）
-- ------------------------------------------------------------
CREATE DATABASE IF NOT EXISTS dp_lab6;

-- ------------------------------------------------------------
-- 1.1 建准备层表：清洗后的订单明细
--
-- 和源表的区别：这里做的是「加工前的规范化」，不是业务聚合。
-- 为什么要多这一层：
--   源表是 Lab 1 的产物，谁都可以直接查。如果下游直接查源表，
--   清洗逻辑就散落在每个查询里，改一次要改十处。
--   准备层把清洗固定成一个节点，下游只认它。
-- ------------------------------------------------------------
DROP TABLE IF EXISTS dp_lab6.stg_orders;

CREATE TABLE dp_lab6.stg_orders (
  order_id    STRING  COMMENT '订单号，业务主键',
  region      STRING  COMMENT '销售区域',
  amount      DOUBLE  COMMENT '订单金额，单位元',
  event_time  STRING  COMMENT '事件时间，原始 ISO8601 字符串',
  dt          STRING  COMMENT '业务日期分区，格式 yyyy-MM-dd'
)
USING iceberg
PARTITIONED BY (dt)
COMMENT 'Lab 6 准备层：清洗后的订单明细';

-- ------------------------------------------------------------
-- 1.2 写入：清洗逻辑三条
--   a) 过滤 dt 不匹配的脏分区
--   b) 去掉 amount 为 NULL 的记录（质量规则要求 amount >= 0，NULL 不满足）
--   c) 按 order_id 去重，保留 event_time 最大的一条（同一订单多次写入时取最新）
-- ------------------------------------------------------------
INSERT OVERWRITE dp_lab6.stg_orders

WITH deduped AS (
  SELECT
    order_id,
    region,
    amount,
    event_time,
    '2026-08-13' AS dt,                    -- <<< 这里就是 ${biz_date} 的落地位置
    ROW_NUMBER() OVER (
      PARTITION BY order_id
      ORDER BY event_time DESC
    ) AS rn
  FROM dp_lab.curated_orders
  WHERE dt = '2026-08-13'                  -- <<< 同上，要跟着改
    AND amount IS NOT NULL
)
SELECT order_id, region, amount, event_time, dt
FROM deduped
WHERE rn = 1;

-- 预期写入 12 行（源表 12 行、无重复、无 NULL amount，清洗不改行数）

-- ------------------------------------------------------------
-- 1.3 节点产出验证
-- ------------------------------------------------------------
SELECT COUNT(*) AS row_count,
       COUNT(DISTINCT order_id) AS distinct_order_id
FROM dp_lab6.stg_orders
WHERE dt = '2026-08-13';

-- 两个数字必须相等。不等说明去重逻辑没生效。