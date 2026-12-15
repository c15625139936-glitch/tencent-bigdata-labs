-- Lab 6 / 步骤 2：transform_orders（DAG 的第二个节点）
--
-- 依赖：prepare_orders 成功才跑。
-- 在 WeData 里这条依赖是在 DAG 画布上连一条线；在 DLC 里靠「你记得按顺序跑」。

-- ------------------------------------------------------------
-- 2.1 建加工层表：按区域汇总
-- ------------------------------------------------------------
DROP TABLE IF EXISTS dp_lab6.dws_region_revenue;

CREATE TABLE dp_lab6.dws_region_revenue (
  region        STRING  COMMENT '销售区域',
  order_cnt     BIGINT  COMMENT '订单数',
  total_amount  DOUBLE  COMMENT '订单金额合计',
  avg_amount    DOUBLE  COMMENT '客单价',
  max_event_time STRING COMMENT '该区域最新事件时间',
  dt            STRING  COMMENT '业务日期分区'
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
  COUNT(*)                     AS order_cnt,
  SUM(amount)                  AS total_amount,
  ROUND(AVG(amount), 2)        AS avg_amount,
  MAX(event_time)              AS max_event_time,
  dt
FROM dp_lab6.stg_orders
WHERE dt = '2026-08-13'
GROUP BY region, dt;

-- ------------------------------------------------------------
-- 2.3 节点产出验证
-- ------------------------------------------------------------

-- 明细
SELECT * FROM dp_lab6.dws_region_revenue WHERE dt = '2026-08-13' ORDER BY total_amount DESC;

-- 对账：加工层合计必须等于准备层合计（这是质量门禁的"总额守恒"规则）
SELECT
  (SELECT SUM(amount) FROM dp_lab6.stg_orders        WHERE dt = '2026-08-13') AS stg_total,
  (SELECT SUM(total_amount) FROM dp_lab6.dws_region_revenue WHERE dt = '2026-08-13') AS dws_total;

-- 两个数必须完全相等。不等就是聚合丢行——最常见的原因是 region 为 NULL
-- 被 GROUP BY 吃掉了，而 SUM 在 NULL 分组里照样计入。
-- 这是「加工结果看起来对、但总额对不上」的典型现场。

-- ------------------------------------------------------------
-- 2.4 空 region 检查（提前排掉 2.3 对不上的可能）
-- ------------------------------------------------------------
SELECT COUNT(*) AS null_region_cnt
FROM dp_lab6.stg_orders
WHERE dt = '2026-08-13' AND (region IS NULL OR TRIM(region) = '');