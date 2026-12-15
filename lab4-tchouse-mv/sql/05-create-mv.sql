-- Lab 4 / 步骤 5：创建物化视图
--
-- 本文件记录了两次尝试：同步物化视图失败，异步物化视图成功。
-- 两次的差别不是版本问题，是 Doris 的硬约束。
--
-- ============================================================
-- 尝试一（失败）：同步物化视图
-- ============================================================
-- USE dp_lab4;
--
-- CREATE MATERIALIZED VIEW mv_dt_region_revenue AS
-- SELECT
--     dt,
--     region,
--     SUM(amount) AS revenue,
--     COUNT(*)    AS order_count
-- FROM orders
-- GROUP BY dt, region;
--
-- 报错：
--   Error 1105: errCode = 2,
--   detailMessage = The materialized view of unique table must not has grouping columns
--
-- 原因：
--   同步物化视图在 Doris 里本质是「基表的另一个物理索引」，不是独立的数据副本。
--   Unique Key 表维护 MoW 的 delete bitmap，每写一行都要按 key 找到物理位置打删除标记。
--   如果物化视图做了聚合，一行基表数据不再对应一行 MV 数据，delete bitmap 无法映射，
--   更新语义直接崩溃。所以 Doris 强制禁止：Unique 表的同步 MV 不能带 GROUP BY。
--
-- 结论：想在 Unique 表上做「预聚合加速」，同步 MV 这条路走不通，必须用异步 MV。
--
-- ============================================================
-- 尝试二（成功）：异步物化视图
-- ============================================================
USE dp_lab4;

CREATE MATERIALIZED VIEW mv_dt_region_revenue
BUILD IMMEDIATE
REFRESH COMPLETE ON MANUAL
DISTRIBUTED BY HASH(dt) BUCKETS 1
PROPERTIES (
    "replication_allocation" = "tag.location.default: 1"
)
AS
SELECT dt, region, SUM(amount) AS revenue, COUNT(*) AS order_count
FROM orders
GROUP BY dt, region;

-- 三个关键子句：
--   BUILD IMMEDIATE            建完立刻回填一次，不用手动触发
--   REFRESH COMPLETE ON MANUAL 全量刷新、手动触发（也可 ON SCHEDULE EVERY 1 DAY）
--   BUCKETS 1                  只有 40 行，1 个桶足够（这个选择后来成为实验结论的一部分）

-- ------------------------------------------------------------
-- 验证对象存在
-- ------------------------------------------------------------
-- 本内核不支持的写法（实测报错）：
--   SHOW MATERIALIZED VIEWS FROM dp_lab4;                -> no viable alternative at input 'SHOW MATERIALIZED'
--   SELECT * FROM information_schema.materialized_views; -> Table [materialized_views] does not exist
--
-- 可用的写法：
SHOW CREATE MATERIALIZED VIEW mv_dt_region_revenue;

-- ------------------------------------------------------------
-- 确认自动改写是否生效（本实验的核心判定）
-- ------------------------------------------------------------
EXPLAIN
SELECT dt, region, SUM(amount) AS revenue
FROM orders
WHERE dt >= '2026-08-01'
GROUP BY dt, region;

-- 实测输出（序号 416992）：
--   0:VOlapScanNode(292)
--   TABLE: __internal_schema.mv_dt_region_revenue(mv_dt_region_revenue), PREAGGREGATION: ON
--   PREDICATES: (dt[#0] >= '2026-08-01')
--   partitions=1/1 (mv_dt_region_revenue)
--   tablets=1/1, tabletList=1797333083223
--
-- 对比基线（序号 416984）：
--   TABLE: __internal_schema.orders(orders)
--   partitions=10/10 (p20260801...p20260810)
--   tablets=80/80, tabletList=1797333082862,...
--   cardinality=90000
--
-- Scan 的表从 orders 换成了 mv_dt_region_revenue，tablets 从 80 降到 1。
-- SQL 一个字没改，执行计划自己换的，这就是「透明改写」。

-- ------------------------------------------------------------
-- 用同一 SQL 复测耗时（必须关缓存，且连跑三次取最小值）
-- ------------------------------------------------------------
SET enable_sql_cache = false;

SELECT dt, region, SUM(amount) AS revenue
FROM orders
WHERE dt >= '2026-08-01'
GROUP BY dt, region
ORDER BY dt, region;

-- 实测结果（三次）：
--   416995  173ms
--   416996  165ms
--   416997  163ms
-- 基线（同 SQL，两次）：
--   19:37:43  216ms  （节点 10.0.2.12）
--   19:39:38  142ms  （节点 10.0.2.17）
--
-- 结论：改写成功，但耗时没有下降，反而从 142ms 升到 163ms（+15%）。
-- 原因见 README「为什么改写成功却没变快」。

-- ------------------------------------------------------------
-- 结果一致性：改写不能改错数
-- ------------------------------------------------------------
-- 40 行，金额与基线逐行一致。抽样核对：
--   2026-08-01 East  573080.00
--   2026-08-01 North 572635.00
--   2026-08-01 South 575137.50
--   2026-08-01 West  574112.50
--   2026-08-02 East  572835.00
--   2026-08-02 North 572300.00
--   2026-08-02 South 574742.50  <- 与基线完全一致
--
-- 跨表对账（序号 417001）：
SELECT
    (SELECT SUM(amount)  FROM orders)               AS base_total,
    (SELECT SUM(revenue) FROM mv_dt_region_revenue) AS mv_total;
-- 实测：base_total = 22948400.00，mv_total = 22948400.00，分毫不差。
-- 9 万行求和与 40 行求和相等，证明预聚合没有丢数。

-- ============================================================
-- 如果 EXPLAIN 里没命中物化视图，按这五条排查
-- ============================================================
-- 1. 聚合函数不匹配：查询用 SUM(amount)，MV 必须也有 SUM(amount)；多一个 AVG() 就不会改写。
-- 2. 查询带了 MV 里没有的列：例如多 SELECT 一个 product_id，无法改写。
-- 3. WHERE 条件超出 MV 覆盖范围：MV 无过滤条件时覆盖面最大。
-- 4. 改写开关被关：
--      SHOW VARIABLES LIKE '%materialized_view%';
--    enable_materialized_view_rewrite 应为 true。
-- 5. 数据未就绪：异步 MV 需要 BUILD IMMEDIATE 或手动 REFRESH 后才能被改写命中，
--    状态未 SUCCESS 时优化器不会选它。

-- ============================================================
-- 删除物化视图（清理时用）
-- ============================================================
-- DROP MATERIALIZED VIEW mv_dt_region_revenue;