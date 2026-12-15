-- Lab 6 / 步骤 2：transform_orders（DAG 的第二个节点）
--
-- 依赖：prepare_orders 成功才跑。
-- WeData 里这条依赖是 DAG 画布上的一条线；DLC 里靠「你记得按顺序跑」。

-- ------------------------------------------------------------
-- 2.1 建加工层表
--
-- 金额字段用 DECIMAL(18,2) 而不是 DOUBLE：
-- 源表 amount 就是 decimal(18,2)，聚合结果保持一致，
-- 避免 decimal -> double 的隐式转换带来末位误差。
-- 金额类字段一律不用浮点，这是财务口径的基本要求。
-- ------------------------------------------------------------
DROP TABLE IF EXISTS dp_lab6.dws_region_revenue;

CREATE TABLE dp_lab6.dws_region_revenue (
  region         STRING         COMMENT '销售区域',
  order_cnt      BIGINT         COMMENT '订单数',
  total_amount   DECIMAL(18,2)  COMMENT '订单金额合计',
  avg_amount     DECIMAL(18,2)  COMMENT '客单价',
  max_event_time STRING         COMMENT '该区域最新事件时间',
  dt             STRING         COMMENT '业务日期分区'
)
USING iceberg
PARTITIONED BY (dt)
COMMENT 'Lab 6 加工层：区域营收汇总';

-- ------------------------------------------------------------
-- 2.2 写入
-- ------------------------------------------------------------
INSERT OVERWRITE dp_lab6.dws_region_revenue
SELECT
  region,
  COUNT(*)                    AS order_cnt,
  SUM(amount)                 AS total_amount,
  ROUND(AVG(amount), 2)       AS avg_amount,
  MAX(event_time)             AS max_event_time,
  dt
FROM dp_lab6.stg_orders
WHERE dt = '2026-08-13'
GROUP BY region, dt;

-- ------------------------------------------------------------
-- 2.3 节点产出验证
-- ------------------------------------------------------------
SELECT * FROM dp_lab6.dws_region_revenue
WHERE dt = '2026-08-13'
ORDER BY total_amount DESC;

-- 对账：加工层合计必须等于准备层合计
SELECT
  (SELECT SUM(amount)       FROM dp_lab6.stg_orders        WHERE dt='2026-08-13') AS stg_total,
  (SELECT SUM(total_amount) FROM dp_lab6.dws_region_revenue WHERE dt='2026-08-13') AS dws_total;

-- 两个数必须完全相等。不等就是聚合丢行。
--
-- 最常见的成因：region 为 NULL 时被 GROUP BY 归成一组，
-- SUM 照样算进去，看起来没问题——但如果 SQL 里写了
-- WHERE region IS NOT NULL 这类条件，那部分金额就静默消失了。
--
-- 这正是「加工结果看起来对、但总额对不上」的典型现场，
-- 也是 03-quality.sql 里 total_conservation 规则要防的东西。

-- ------------------------------------------------------------
-- 2.4 空 region 检查（提前排掉 2.3 对不上的可能）
-- ------------------------------------------------------------
SELECT COUNT(*) AS null_region_cnt
FROM dp_lab6.stg_orders
WHERE dt = '2026-08-13'
  AND (region IS NULL OR TRIM(region) = '');

-- 预期 0。如果大于 0，dws 里会多出一个 region=NULL 的分组。这不是错误，
-- 但报表层要决定怎么展示——归到「未知区域」还是过滤掉，必须明确，
-- 不能靠 GROUP BY 隐式决定。