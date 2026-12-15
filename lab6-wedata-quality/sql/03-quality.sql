-- Lab 6 / 步骤 3：quality_orders（DAG 第三个节点，也是核心）
--
-- 重点不是「跑几条 SQL 看结果」，而是「把结果写进表，让下游读判定」。
-- 前者靠人眼判断，后者是机器门禁。WeData 的数据质量做的就是后者。

-- ------------------------------------------------------------
-- 3.1 建质量结果表
--
-- 为什么要有这张表：质量结果必须可追溯、可比历史。
-- 如果只是肉眼看一眼「是 0，没问题」，三个月后没人能回答
-- 「8 月 13 号质量到底跑过没有、结果是多少」。
-- ------------------------------------------------------------
DROP TABLE IF EXISTS dp_lab6.dq_result;

CREATE TABLE dp_lab6.dq_result (
  check_time   TIMESTAMP COMMENT '检查执行时刻',
  biz_date     STRING    COMMENT '被检查的业务日期',
  table_name   STRING    COMMENT '被检查的表',
  rule_name    STRING    COMMENT '规则名',
  rule_value   DOUBLE    COMMENT '实测值',
  threshold    DOUBLE    COMMENT '阈值',
  passed       BOOLEAN   COMMENT '是否通过'
)
USING iceberg
COMMENT 'Lab 6 质量检查结果，每次运行追加一批';

-- ------------------------------------------------------------
-- 3.2 跑五条规则并写入
--
-- 手册给了三条：row_count > 0、duplicate = 0、amount >= 0
-- 补两条：null_amount（来自 quality_sample.csv 的期望列）、
--         total_conservation（加工前后总额守恒）
-- ------------------------------------------------------------
INSERT INTO dp_lab6.dq_result
SELECT current_timestamp(), '2026-08-13', 'stg_orders', 'row_count',
       CAST(COUNT(*) AS DOUBLE), 1.0, COUNT(*) > 0
FROM dp_lab6.stg_orders WHERE dt = '2026-08-13'

UNION ALL

SELECT current_timestamp(), '2026-08-13', 'stg_orders', 'duplicate_order_id',
       CAST(COUNT(*) AS DOUBLE), 0.0, COUNT(*) = 0
FROM (
  SELECT order_id FROM dp_lab6.stg_orders
  WHERE dt = '2026-08-13'
  GROUP BY order_id HAVING COUNT(*) > 1
) t

UNION ALL

SELECT current_timestamp(), '2026-08-13', 'stg_orders', 'negative_amount',
       CAST(COUNT(*) AS DOUBLE), 0.0, COUNT(*) = 0
FROM dp_lab6.stg_orders
WHERE dt = '2026-08-13' AND amount < 0

UNION ALL

SELECT current_timestamp(), '2026-08-13', 'stg_orders', 'null_amount',
       CAST(COUNT(*) AS DOUBLE), 0.0, COUNT(*) = 0
FROM dp_lab6.stg_orders
WHERE dt = '2026-08-13' AND amount IS NULL

UNION ALL

SELECT current_timestamp(), '2026-08-13', 'dws_region_revenue', 'total_conservation',
       CAST(ABS(
         (SELECT COALESCE(SUM(amount),0) FROM dp_lab6.stg_orders WHERE dt='2026-08-13')
       - (SELECT COALESCE(SUM(total_amount),0) FROM dp_lab6.dws_region_revenue WHERE dt='2026-08-13')
       ) AS DOUBLE),
       0.01,
       ABS(
         (SELECT COALESCE(SUM(amount),0) FROM dp_lab6.stg_orders WHERE dt='2026-08-13')
       - (SELECT COALESCE(SUM(total_amount),0) FROM dp_lab6.dws_region_revenue WHERE dt='2026-08-13')
       ) <= 0.01;

-- 第五条 total_conservation 是手册没给、但真实场景必须有的规则：
-- 「加工前后总额必须守恒」。它防的是聚合逻辑写错导致静默丢数据。

-- ------------------------------------------------------------
-- 3.3 查看本次结果
-- ------------------------------------------------------------
SELECT rule_name, rule_value, threshold, passed
FROM dp_lab6.dq_result
WHERE biz_date = '2026-08-13'
ORDER BY check_time DESC, rule_name
LIMIT 10;

-- 预期五条全部 passed = true：
--   row_count            12      阈值 1
--   duplicate_order_id    0      阈值 0
--   negative_amount       0      阈值 0
--   null_amount           0      阈值 0
--   total_conservation    0.00   阈值 0.01

-- ------------------------------------------------------------
-- 3.4 门禁判定：这就是「质量失败阻断下游」的实现
-- ------------------------------------------------------------
SELECT
  COUNT(*)                                    AS total_rules,
  SUM(CASE WHEN passed THEN 1 ELSE 0 END)     AS passed_rules,
  SUM(CASE WHEN NOT passed THEN 1 ELSE 0 END) AS failed_rules
FROM (
  SELECT rule_name, passed
  FROM dp_lab6.dq_result
  WHERE biz_date = '2026-08-13'
    AND check_time = (
      SELECT MAX(check_time) FROM dp_lab6.dq_result WHERE biz_date='2026-08-13'
    )
) t;

-- failed_rules > 0 时，下游刷新任务不应启动。
-- WeData 里这是平台配置的「质量规则失败则阻断下游」；
-- DLC 里只能由调用方（脚本或人）判断 failed_rules 是否为 0。
-- 这就是没有调度平台的具体代价——门禁逻辑存在，但没人替你执行。

-- ------------------------------------------------------------
-- 3.5 和官方期望值对账
-- 物料 quality_sample.csv 给了 2026-08-13 的标准结果
-- ------------------------------------------------------------
SELECT
  (SELECT COUNT(*) FROM dp_lab6.stg_orders WHERE dt='2026-08-13') AS row_count,
  (SELECT COUNT(*) FROM (
     SELECT order_id FROM dp_lab6.stg_orders WHERE dt='2026-08-13'
     GROUP BY order_id HAVING COUNT(*)>1
   ) t)                                                            AS duplicate_order_id,
  (SELECT COUNT(*) FROM dp_lab6.stg_orders WHERE dt='2026-08-13' AND amount IS NULL) AS null_amount,
  (SELECT COUNT(*) FROM dp_lab6.stg_orders WHERE dt='2026-08-13' AND amount < 0)     AS negative_amount,
  (SELECT MAX(event_time) FROM dp_lab6.stg_orders WHERE dt='2026-08-13')             AS latest_event_time;

-- 手册期望：12 | 0 | 0 | 0 | 2026-08-13T09:10:36Z
-- 逐列对照，五个值完全一致才算通过。