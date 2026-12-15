-- Lab 6 / 步骤 4：幂等重跑验证
--
-- 手册的观察重点之一：「同一分区重跑是否幂等」。
-- 这是调度系统每天自动跑三次以上时，唯一能保证不重复计数的机制。

-- ------------------------------------------------------------
-- 4.1 重跑前记录基线
-- ------------------------------------------------------------
SELECT
  (SELECT COUNT(*) FROM dp_lab6.stg_orders WHERE dt='2026-08-13')             AS stg_cnt_before,
  (SELECT COUNT(*) FROM dp_lab6.dws_region_revenue WHERE dt='2026-08-13')     AS dws_cnt_before,
  (SELECT SUM(total_amount) FROM dp_lab6.dws_region_revenue WHERE dt='2026-08-13') AS total_before;

-- 记下这三个数。stg 应该是 12，dws 是区域数（预计 4），total 是一个具体金额。

-- ------------------------------------------------------------
-- 4.2 原样重跑 01 和 02 两个节点的写入语句
--
-- 这里故意不改任何参数，模拟「调度器重试」：
-- 任务失败后重跑一次，数据不能翻倍。
-- ------------------------------------------------------------

-- 重跑 prepare（对应 01-prepare.sql 的 1.2 段）
INSERT OVERWRITE dp_lab6.stg_orders
WITH deduped AS (
  SELECT order_id, region, amount, event_time, '2026-08-13' AS dt,
         ROW_NUMBER() OVER (PARTITION BY order_id ORDER BY event_time DESC) AS rn
  FROM dp_lab.curated_orders
  WHERE dt = '2026-08-13' AND amount IS NOT NULL
)
SELECT order_id, region, amount, event_time, dt FROM deduped WHERE rn = 1;

-- 重跑 transform（对应 02-transform.sql 的 2.2 段）
INSERT OVERWRITE dp_lab6.dws_region_revenue
SELECT region, COUNT(*), SUM(amount), ROUND(AVG(amount),2), MAX(event_time), dt
FROM dp_lab6.stg_orders WHERE dt='2026-08-13' GROUP BY region, dt;

-- ------------------------------------------------------------
-- 4.3 重跑后对比
-- ------------------------------------------------------------
SELECT
  (SELECT COUNT(*) FROM dp_lab6.stg_orders WHERE dt='2026-08-13')             AS stg_cnt_after,
  (SELECT COUNT(*) FROM dp_lab6.dws_region_revenue WHERE dt='2026-08-13')     AS dws_cnt_after,
  (SELECT SUM(total_amount) FROM dp_lab6.dws_region_revenue WHERE dt='2026-08-13') AS total_after;

-- 三个数必须和 4.1 完全一致。
--
-- 为什么会一致：INSERT OVERWRITE 是「覆盖」不是「追加」。
-- Iceberg 的动态分区覆盖只会重写涉及 dt='2026-08-13' 的分区，
-- 其它日期的数据不受影响。
--
-- 对比一下反例——如果用 INSERT INTO（追加），
-- 重跑三次就会得到 36 行、金额翻三倍，而且没有任何报错。
-- 这是「任务显示成功但报表数字错了」最经典的成因。

-- ------------------------------------------------------------
-- 4.4 反例演示（可选，跑完记得清掉）
-- 如果想亲自看一次翻倍效果，取消注释执行，然后对比行数
-- ------------------------------------------------------------
-- INSERT INTO dp_lab6.stg_orders
-- SELECT order_id, region, amount, event_time, dt
-- FROM dp_lab6.stg_orders WHERE dt = '2026-08-13';
--
-- SELECT COUNT(*) FROM dp_lab6.stg_orders WHERE dt='2026-08-13';   -- 会变成 24
--
-- 然后修回来：
-- INSERT OVERWRITE dp_lab6.stg_orders
-- SELECT order_id, region, amount, event_time, dt
-- FROM dp_lab6.stg_orders WHERE dt='2026-08-13'
-- WHERE 1=0;  -- 不行，得重跑 01-prepare 的完整语句

-- ------------------------------------------------------------
-- 4.5 多日分区互不影响验证
-- 用另一个日期跑一次，确认只覆盖自己的分区
-- ------------------------------------------------------------
-- 先看当前有多少个分区
SELECT dt, COUNT(*) AS cnt
FROM dp_lab6.stg_orders
GROUP BY dt
ORDER BY dt;