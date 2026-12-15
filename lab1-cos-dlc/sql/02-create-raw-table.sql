-- Lab 1 步骤 2：建 CSV 外部表，指向 COS 的 raw 层
--
-- 要点：
-- 1. 这是 EXTERNAL 表，删表不删数据，数据仍在 COS 上
-- 2. dt 同时作为普通列存在，下一步 CTAS 时才升为分区列
-- 3. skip.header.line.count=1 跳过 CSV 表头，否则行数会多 1
-- 4. 桶名请替换为你的实际值（见仓库根 README 的环境约定）

CREATE EXTERNAL TABLE IF NOT EXISTS dp_lab.orders_raw (
  order_id   STRING,
  user_id    STRING,
  product_id STRING,
  region     STRING,
  amount     DECIMAL(18,2),
  status     STRING,
  event_time TIMESTAMP,
  dt         DATE
)
ROW FORMAT DELIMITED FIELDS TERMINATED BY ','
STORED AS TEXTFILE
LOCATION 'cosn://dp-chenjy-lake-2026-<APPID>/raw/orders/'
TBLPROPERTIES ('skip.header.line.count'='1');

-- 验证 1：行数应为 12
-- 返回 0  → LOCATION 路径错，或文件未上传到 raw/orders/
-- 返回 13 → 表头未跳过
SELECT COUNT(*) AS row_count FROM dp_lab.orders_raw;

-- 验证 2：时间字段不应为 NULL
-- CSV 中格式为 2026-08-13T09:00:01（带字母 T），部分引擎解析失败会返回 NULL
SELECT order_id, event_time FROM dp_lab.orders_raw ORDER BY order_id LIMIT 3;