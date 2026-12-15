-- Lab 2 步骤 1：创建 Iceberg 表，从 raw 层灌数据
--
-- 手册原文的分区写法是 PARTITIONED BY (days(event_time))，本仓库改用 dt，原因：
--   1. raw 层 event_time 是 STRING（原始值带字母 T），days() 要求 TIMESTAMP 入参
--   2. days() 属于 Iceberg 的转换分区语法，依赖扩展解析器，云上环境未必开放
--   3. dt 本身就是 DATE 类型，按它分区在语义上等价
--
-- 执行前确认：dp_lab.orders_raw 已建好且 COUNT = 12（见 lab1）

CREATE TABLE IF NOT EXISTS dp_lab.orders_iceberg
USING iceberg
PARTITIONED BY (dt)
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
SELECT COUNT(*) AS row_count FROM dp_lab.orders_iceberg;

-- 验证：此时应只有 1 个快照，operation = append
SELECT snapshot_id, committed_at, operation
FROM dp_lab.orders_iceberg.snapshots
ORDER BY committed_at;