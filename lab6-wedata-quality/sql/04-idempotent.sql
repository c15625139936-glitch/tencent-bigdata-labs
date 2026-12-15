-- Lab 6 / 步骤 4：幂等重跑验证
--
-- 手册观察重点之一：「同一分区重跑是否幂等」。
-- 调度器每天自动跑三次以上时，这是唯一能保证不重复计数的机制。

-- ------------------------------------------------------------
-- 4.1 重跑前基线
-- ------------------------------------------------------------
SELECT
  (SELECT COUNT(*)           FROM dp_lab6.stg_orders          WHERE dt='2026-08-13') AS stg_cnt_before,
  (SELECT COUNT(*)           FROM dp_lab6.dws_region_revenue  WHERE dt='2026-08-13') AS dws_cnt_before,
  (SELECT SUM(total_amount)  FROM dp_lab6.dws_region_revenue  WHERE dt='2026-08-13') AS total_before;

-- 记下三个数。stg 应该是 12，dws 是区域数，total 是一个具体金额。

-- ------------------------------------------------------------
-- 4.2 原样重跑 prepare 和 transform
-- 不改任何参数，模拟「调度器失败后重试」
-- ------------------------------------------------------------

INSERT OVERWRITE dp_lab6.stg_orders
WITH deduped AS (
  SELECT
    order_id, user_id, product_id, region, amount, status, event_time,
    CAST(dt AS STRING) AS dt,
    ROW_NUMBER() OVER (PARTITION BY order_id ORDER BY event_time DESC) AS rn
  FROM dp_lab.orders
  WHERE dt = DATE '2026-08-13'
)
SELECT order_id, user_id, product_id, region, amount, status, event_time, dt
FROM deduped WHERE rn = 1;

INSERT OVERWRITE dp_lab6.dws_region_revenue
SELECT region, COUNT(*), SUM(amount), ROUND(AVG(amount),2), MAX(event_time), dt
FROM dp_lab6.stg_orders WHERE dt='2026-08-13' GROUP BY region, dt;

-- ------------------------------------------------------------
-- 4.3 重跑后对比
-- ------------------------------------------------------------
SELECT
  (SELECT COUNT(*)           FROM dp_lab6.stg_orders          WHERE dt='2026-08-13') AS stg_cnt_after,
  (SELECT COUNT(*)           FROM dp_lab6.dws_region_revenue  WHERE dt='2026-08-13') AS dws_cnt_after,
  (SELECT SUM(total_amount)  FROM dp_lab6.dws_region_revenue  WHERE dt='2026-08-13') AS total_after;

-- 三个数必须和 4.1 完全一致。
--
-- 为什么一致：INSERT OVERWRITE 是「覆盖」不是「追加」。
-- Iceberg 的动态分区覆盖只重写涉及 dt='2026-08-13' 的分区。
--
-- 反例：如果换成 INSERT INTO（追加），重跑三次得到 36 行、
-- 金额翻三倍，而且【没有任何报错】。
-- 这是「任务显示成功但报表数字错了」最经典的成因。

-- ------------------------------------------------------------
-- 4.4 多日分区互不影响
-- ------------------------------------------------------------
SELECT dt, COUNT(*) AS cnt
FROM dp_lab6.stg_orders
GROUP BY dt
ORDER BY dt;

-- 现在应该只有一个分区 2026-08-13。
-- 如果后面补跑了别的日期，再执行 4.2 时只有目标分区被重写，
-- 其它日期的行数和金额都不变——这就是分区覆盖的价值。

-- ------------------------------------------------------------
-- 4.5 反例演示（可选，自己看一次翻倍效果）
-- ------------------------------------------------------------
-- INSERT INTO dp_lab6.stg_orders
-- SELECT order_id, user_id, product_id, region, amount, status, event_time, dt
-- FROM dp_lab6.stg_orders WHERE dt = '2026-08-13';
--
-- SELECT COUNT(*) FROM dp_lab6.stg_orders WHERE dt='2026-08-13';   -- 会变成 24
--
-- 修回来：重跑 4.2 的第一段（INSERT OVERWRITE 会把整分区重置成 12 行）。