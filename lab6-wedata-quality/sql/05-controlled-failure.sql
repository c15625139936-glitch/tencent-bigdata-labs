-- Lab 6 / 步骤 5：受控故障演练（手册 69 条）
--
-- 「制造一个可控失败，验证告警、重试、人工处理和补数路径」
--
-- 关键：故障必须可逆。所以不动真表，而是造一张临时表来承载坏数据，
-- 让质量规则在它上面失败。这样既验证了规则能抓到问题，
-- 又不会污染已经对账通过的结果。

-- ------------------------------------------------------------
-- 5.1 造一张带三种缺陷的表
--   缺陷 1：order_id 重复（O1001 出现两次）
--   缺陷 2：amount 为负数
--   缺陷 3：amount 为 NULL
-- ------------------------------------------------------------
DROP TABLE IF EXISTS dp_lab6.stg_orders_faulty;

CREATE TABLE dp_lab6.stg_orders_faulty
USING iceberg
AS
SELECT * FROM dp_lab6.stg_orders WHERE dt='2026-08-13'
UNION ALL
SELECT 'O1001', 'South', 880.00, '2026-08-13T09:20:00Z', '2026-08-13'   -- 重复主键
UNION ALL
SELECT 'O9001', 'North', -150.00, '2026-08-13T09:25:00Z', '2026-08-13'  -- 负金额
UNION ALL
SELECT 'O9002', 'West',  NULL,   '2026-08-13T09:30:00Z', '2026-08-13'; -- 空金额

-- 现在表里有 12 + 3 = 15 行，但只有 14 个不同 order_id。

-- ------------------------------------------------------------
-- 5.2 在坏表上跑同一套规则，看能不能抓到
-- 注意：规则 SQL 一个字都没改，只是换了目标表
-- ------------------------------------------------------------
SELECT 'row_count' AS rule_name,
       CAST(COUNT(*) AS DOUBLE) AS rule_value, 1.0 AS threshold, COUNT(*) > 0 AS passed
FROM dp_lab6.stg_orders_faulty

UNION ALL
SELECT 'duplicate_order_id',
       CAST(COUNT(*) AS DOUBLE), 0.0, COUNT(*) = 0
FROM (SELECT order_id FROM dp_lab6.stg_orders_faulty GROUP BY order_id HAVING COUNT(*) > 1) t

UNION ALL
SELECT 'negative_amount',
       CAST(COUNT(*) AS DOUBLE), 0.0, COUNT(*) = 0
FROM dp_lab6.stg_orders_faulty WHERE amount < 0

UNION ALL
SELECT 'null_amount',
       CAST(COUNT(*) AS DOUBLE), 0.0, COUNT(*) = 0
FROM dp_lab6.stg_orders_faulty WHERE amount IS NULL;

-- 预期：
--   row_count            15      通过（15 > 0）
--   duplicate_order_id    1      失败（应该是 0）
--   negative_amount       1      失败（O9001）
--   null_amount           1      失败（O9002）
--
-- 关键观察：row_count 通过了，但整体必须失败。
-- 只看行数是最常见的质量监控漏洞——数据翻倍时行数照样"大于 0"。

-- ------------------------------------------------------------
-- 5.3 定位异常样本（值班工程师第一步）
-- 不要只看计数，要拿出具体记录
-- ------------------------------------------------------------
SELECT order_id, COUNT(*) AS n
FROM dp_lab6.stg_orders_faulty
GROUP BY order_id HAVING COUNT(*) > 1;

SELECT order_id, region, amount
FROM dp_lab6.stg_orders_faulty
WHERE amount < 0 OR amount IS NULL
ORDER BY order_id;

-- 这三条 SQL 就是手册说的「异常样本」证据。
-- 计数值只能说明有问题，样本才能说明是什么问题。

-- ------------------------------------------------------------
-- 5.4 验证阻断：坏数据不应进入下游
-- ------------------------------------------------------------
-- 如果质量门禁生效，这一步"不应执行"。执行了会发生什么：
INSERT OVERWRITE dp_lab6.dws_region_revenue_faulty
SELECT region, COUNT(*), SUM(amount), ROUND(AVG(amount),2), MAX(event_time), dt
FROM dp_lab6.stg_orders_faulty GROUP BY region, dt;

-- 看一下毒数据怎么污染指标
SELECT * FROM dp_lab6.dws_region_revenue_faulty ORDER BY total_amount;

-- 对比干净版本：
SELECT * FROM dp_lab6.dws_region_revenue WHERE dt='2026-08-13' ORDER BY total_amount;

-- 重要：这张表是故意被污染的，后面必须删掉，否则会被误当成真实产出。

-- ------------------------------------------------------------
-- 5.5 修复与补数
-- 真实流程：修源数据 → 重跑 prepare → 重跑 transform → 重跑 quality
-- ------------------------------------------------------------

-- 修复动作：从坏表里剔除三类脏数据，模拟"源端修正后重跑"
INSERT OVERWRITE dp_lab6.stg_orders_faulty
SELECT order_id, region, amount, event_time, dt
FROM (
  SELECT *, ROW_NUMBER() OVER (PARTITION BY order_id ORDER BY event_time DESC) AS rn
  FROM dp_lab6.stg_orders_faulty
  WHERE amount IS NOT NULL AND amount >= 0
) t
WHERE rn = 1;

-- 修复后重跑规则
SELECT 'row_count' AS rule_name, CAST(COUNT(*) AS DOUBLE) AS rule_value, 1.0 AS threshold, COUNT(*) > 0 AS passed
FROM dp_lab6.stg_orders_faulty
UNION ALL
SELECT 'duplicate_order_id', CAST(COUNT(*) AS DOUBLE), 0.0, COUNT(*) = 0
FROM (SELECT order_id FROM dp_lab6.stg_orders_faulty GROUP BY order_id HAVING COUNT(*) > 1) t
UNION ALL
SELECT 'negative_amount', CAST(COUNT(*) AS DOUBLE), 0.0, COUNT(*) = 0
FROM dp_lab6.stg_orders_faulty WHERE amount < 0
UNION ALL
SELECT 'null_amount', CAST(COUNT(*) AS DOUBLE), 0.0, COUNT(*) = 0
FROM dp_lab6.stg_orders_faulty WHERE amount IS NULL;

-- 预期四条全部通过，行数回到 12。

-- ------------------------------------------------------------
-- 5.6 清理故障演练的残留
-- ------------------------------------------------------------
DROP TABLE IF EXISTS dp_lab6.dws_region_revenue_faulty;
DROP TABLE IF EXISTS dp_lab6.stg_orders_faulty;

-- 演练结束必须删掉，否则会被误当成真实产出，
-- 这是「临时表一定要有清理责任人」的具体例子。