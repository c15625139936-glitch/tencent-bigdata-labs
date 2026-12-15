-- Lab 4 / 步骤 3：灌入 9 万行测试数据
-- 为什么不用 Lab 1 的 12 行：样本太小，物化视图的收益完全看不出来。
-- 手册「受控故障」一节也提示了「样本是否过小」这个陷阱。
--
-- 数据规则：
--   日期   2026-08-01 起共 10 天
--   区域   East / South / North / West
--   商品   50 个
--   金额   10.00 至 500.00
--   状态   PAID / CREATED / CANCELLED
-- 主键   O + 8 位序号，保证唯一

USE dp_lab4;

-- ------------------------------------------------------------
-- 方案 A：numbers() 表函数（需 00-preflight.sql 第 2 句验证通过）
-- 300 × 300 = 90000 行
-- ------------------------------------------------------------
INSERT INTO orders
SELECT
    CONCAT('O', LPAD(CAST(a.number * 300 + b.number AS STRING), 8, '0'))                        AS order_id,
    DATE_ADD('2026-08-01', INTERVAL ((a.number * 300 + b.number) % 10) DAY)                      AS dt,
    ELT(((a.number * 7 + b.number * 13) % 4) + 1, 'East', 'South', 'North', 'West')              AS region,
    CONCAT('P', LPAD(CAST((a.number * 300 + b.number) % 50 AS STRING), 3, '0'))                  AS product_id,
    ROUND(10 + ((a.number * 17 + b.number * 31) % 490)
              + ((a.number + b.number) % 100) / 100, 2)                                           AS amount,
    ELT(((a.number * 3 + b.number) % 3) + 1, 'PAID', 'CREATED', 'CANCELLED')                     AS status
FROM numbers("number" = "300") a
CROSS JOIN numbers("number" = "300") b;

-- 校验（预期 90000）
SELECT COUNT(*) AS total_rows, MIN(dt) AS min_dt, MAX(dt) AS max_dt FROM orders;

-- 校验分区数据分布（预期 10 行，每行约 9000）
SELECT dt, COUNT(*) AS cnt FROM orders GROUP BY dt ORDER BY dt;

-- 校验无重复主键（预期 equal）
SELECT COUNT(*) AS rows_cnt, COUNT(DISTINCT order_id) AS distinct_cnt,
       CASE WHEN COUNT(*) = COUNT(DISTINCT order_id) THEN 'equal' ELSE 'duplicated' END AS check_result
FROM orders;

-- ------------------------------------------------------------
-- 方案 B：如果 numbers() 报「Unknown table function」
-- 用 UNION ALL 构造 30 个数字，三重 CROSS JOIN = 27000 行
-- 行数少一些但足够看出分区裁剪和物化视图效果
-- ------------------------------------------------------------
-- INSERT INTO orders
-- SELECT
--     CONCAT('O', LPAD(CAST(a.n * 900 + b.n * 30 + c.n AS STRING), 8, '0')) AS order_id,
--     DATE_ADD('2026-08-01', INTERVAL ((a.n * 900 + b.n * 30 + c.n) % 10) DAY) AS dt,
--     ELT((a.n % 4) + 1, 'East', 'South', 'North', 'West') AS region,
--     CONCAT('P', LPAD(CAST((b.n * 2 + c.n) % 50 AS STRING), 3, '0')) AS product_id,
--     ROUND(10 + ((a.n * 17 + b.n * 31 + c.n * 7) % 490) + (c.n % 100) / 100, 2) AS amount,
--     ELT((b.n % 3) + 1, 'PAID', 'CREATED', 'CANCELLED') AS status
-- FROM (SELECT 0 AS n UNION ALL SELECT 1 UNION ALL SELECT 2 UNION ALL SELECT 3 UNION ALL SELECT 4
--       UNION ALL SELECT 5 UNION ALL SELECT 6 UNION ALL SELECT 7 UNION ALL SELECT 8 UNION ALL SELECT 9
--       UNION ALL SELECT 10 UNION ALL SELECT 11 UNION ALL SELECT 12 UNION ALL SELECT 13 UNION ALL SELECT 14
--       UNION ALL SELECT 15 UNION ALL SELECT 16 UNION ALL SELECT 17 UNION ALL SELECT 18 UNION ALL SELECT 19
--       UNION ALL SELECT 20 UNION ALL SELECT 21 UNION ALL SELECT 22 UNION ALL SELECT 23 UNION ALL SELECT 24
--       UNION ALL SELECT 25 UNION ALL SELECT 26 UNION ALL SELECT 27 UNION ALL SELECT 28 UNION ALL SELECT 29) a
-- CROSS JOIN (SELECT 0 AS n UNION ALL SELECT 1 UNION ALL SELECT 2 UNION ALL SELECT 3 UNION ALL SELECT 4
--       UNION ALL SELECT 5 UNION ALL SELECT 6 UNION ALL SELECT 7 UNION ALL SELECT 8 UNION ALL SELECT 9
--       UNION ALL SELECT 10 UNION ALL SELECT 11 UNION ALL SELECT 12 UNION ALL SELECT 13 UNION ALL SELECT 14
--       UNION ALL SELECT 15 UNION ALL SELECT 16 UNION ALL SELECT 17 UNION ALL SELECT 18 UNION ALL SELECT 19
--       UNION ALL SELECT 20 UNION ALL SELECT 21 UNION ALL SELECT 22 UNION ALL SELECT 23 UNION ALL SELECT 24
--       UNION ALL SELECT 25 UNION ALL SELECT 26 UNION ALL SELECT 27 UNION ALL SELECT 28 UNION ALL SELECT 29) b
-- CROSS JOIN (SELECT 0 AS n UNION ALL SELECT 1 UNION ALL SELECT 2 UNION ALL SELECT 3 UNION ALL SELECT 4
--       UNION ALL SELECT 5 UNION ALL SELECT 6 UNION ALL SELECT 7 UNION ALL SELECT 8 UNION ALL SELECT 9
--       UNION ALL SELECT 10 UNION ALL SELECT 11 UNION ALL SELECT 12 UNION ALL SELECT 13 UNION ALL SELECT 14
--       UNION ALL SELECT 15 UNION ALL SELECT 16 UNION ALL SELECT 17 UNION ALL SELECT 18 UNION ALL SELECT 19
--       UNION ALL SELECT 20 UNION ALL SELECT 21 UNION ALL SELECT 22 UNION ALL SELECT 23 UNION ALL SELECT 24
--       UNION ALL SELECT 25 UNION ALL SELECT 26 UNION ALL SELECT 27 UNION ALL SELECT 28 UNION ALL SELECT 29) c;