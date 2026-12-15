-- Lab 1 步骤 4：业务查询（手册原题）
-- 预期 8 行，按 region × status 分组

SELECT region, status, COUNT(*) AS order_count, SUM(amount) AS revenue
FROM dp_lab.orders
WHERE dt = DATE '2026-08-13'
GROUP BY region, status
ORDER BY region, status;

-- 预期结果（已按种子数据核算）：
-- East   PAID       4   905.90
-- North  PAID       2   519.80
-- South  CANCELLED  1    36.50
-- South  CREATED    1    49.00
-- South  PAID       1   128.50
-- South  REFUNDED   1    88.00
-- West   CREATED    1    49.00
-- West   PAID       1    65.00

-- ── 步骤 5：分区裁剪对比，这是 Lab 1 的考点 ──

-- 5.1 全表扫描
SELECT COUNT(*) FROM dp_lab.orders;

-- 5.2 分区过滤扫描
SELECT COUNT(*) FROM dp_lab.orders WHERE dt = DATE '2026-08-13';

-- 两次都在 Query Profile 里看扫描数据量。
-- 数据量小时差异不明显，但要理解机制：分区过滤会让引擎直接跳过无关目录。
-- 生产环境这个差异就是账单差异，也是 DLC 按扫描量计费的直接来源。