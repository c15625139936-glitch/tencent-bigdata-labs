-- Lab 1 步骤 3：CTAS 把 CSV 转成 Parquet 并按天分区，落到 curated 层
--
-- 这一步是手册里隐含的：官方给的建表语句直接读 Parquet，
-- 但种子数据是 CSV，必须先转换。raw → curated 的分层也在这里体现。
--
-- 分区列 dt 必须出现在 SELECT 列表中，Spark 会据此写目录：
--   curated/orders/dt=2026-08-13/part-*.parquet

CREATE TABLE IF NOT EXISTS dp_lab.orders
USING PARQUET
PARTITIONED BY (dt)
LOCATION 'cosn://dp-chenjy-lake-2026-<APPID>/curated/orders/'
AS
SELECT
  order_id,
  user_id,
  product_id,
  region,
  amount,
  status,
  event_time,
  dt
FROM dp_lab.orders_raw;

-- 验证：行数应与 raw 一致（12）
SELECT COUNT(*) AS row_count FROM dp_lab.orders;

-- 验证：分区目录是否生成，应看到 dt=2026-08-13
SHOW PARTITIONS dp_lab.orders;