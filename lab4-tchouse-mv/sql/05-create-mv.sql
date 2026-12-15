-- Lab 4 / 步骤 5：创建物化视图
--
-- Doris 有两类物化视图，本实验用同步物化视图：
--   同步（单表）  CREATE MATERIALIZED VIEW ... AS SELECT ... FROM 单表
--                 自动透明改写，Query Profile 能看出是否命中
--   异步（多表）  CREATE MATERIALIZED VIEW ... REFRESH ... 需手动或定时刷新
--
-- 我们的查询是单表 + SUM 聚合，正好落在同步物化视图的适用范围里。

USE dp_lab4;

-- ------------------------------------------------------------
-- 1) 创建按 dt + region 预聚合的物化视图
--    预期：创建成功，下方 SHOW 能看到 mv_dt_region_revenue
-- ------------------------------------------------------------
CREATE MATERIALIZED VIEW mv_dt_region_revenue AS
SELECT
    dt,
    region,
    SUM(amount) AS revenue,
    COUNT(*)    AS order_count
FROM orders
GROUP BY dt, region;

-- 查看已建物化视图（同步 MV 挂在基表下）
SHOW ALTER TABLE MATERIALIZED VIEW FROM dp_lab4;

-- 也可以从表的 schema 里看
DESC orders ALL;

-- ------------------------------------------------------------
-- 2) 确认自动改写是否生效
--    关键：执行计划里应出现 mv_dt_region_revenue，而不是扫 orders 全表
-- ------------------------------------------------------------
EXPLAIN
SELECT dt, region, SUM(amount) AS revenue
FROM orders
WHERE dt >= '2026-08-01'
GROUP BY dt, region;

-- ------------------------------------------------------------
-- 3) 用同一 SQL 复测，对比耗时与扫描量
-- ------------------------------------------------------------
SELECT dt, region, SUM(amount) AS revenue
FROM orders
WHERE dt >= '2026-08-01'
GROUP BY dt, region
ORDER BY dt, region;

-- ------------------------------------------------------------
-- 4) 结果一致性校验：物化视图结果必须与直接查基表完全一致
--    逐行比对，(a.revenue - b.revenue) 全部为 0
-- ------------------------------------------------------------
SELECT COUNT(*) AS mismatch_rows
FROM (
    SELECT dt, region, SUM(amount) AS revenue FROM orders GROUP BY dt, region
) a
JOIN (
    SELECT dt, region, revenue FROM orders
    WHERE dt >= '2026-08-01'
    GROUP BY dt, region, revenue
) b ON a.dt = b.dt AND a.region = b.region AND a.revenue <> b.revenue;

-- 更直接的方式：两次查询结果分别导出 CSV，用 diff 比对
-- SELECT dt, region, SUM(amount) AS revenue FROM orders GROUP BY dt, region ORDER BY dt, region;

-- ============================================================
-- 需要手工记录（写进报告）
-- ============================================================
-- 物化视图名称：mv_dt_region_revenue
-- 创建耗时：______ 秒（SHOW ALTER 的 State 从 PENDING → FINISHED）
-- 执行计划是否命中 MV：是 / 否
--   EXPLAIN 输出里如果出现 TABLE: mv_dt_region_revenue，即命中
-- 复测耗时：______ ms（与 04-baseline 的基线值对比）
--
-- ============================================================
-- 如果执行计划没有命中物化视图，按这四条排查
-- ============================================================
-- 1. 聚合函数不匹配：查询用 SUM(amount)，MV 必须也有 SUM(amount)；
--    查询里多一个 AVG() 就不会改写。
-- 2. 查询带了 MV 里没有的列：例如多 SELECT 一个 product_id，无法改写。
-- 3. WHERE 条件超出 MV 覆盖范围：MV 没有任何过滤条件时覆盖面最大。
-- 4. 改写开关被关：SET enable_materialized_view_rewrite = true;
--    查询前确认这个会话变量。
--
-- ============================================================
-- 删除物化视图（清理时用）
-- ============================================================
-- DROP MATERIALIZED VIEW mv_dt_region_revenue;