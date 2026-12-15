-- Lab 2 步骤 4：时间旅行（Time Travel）
--
-- 本环境实测快照：
--   快照 A = 5126326331166013474  12 行（CTAS 写入，已含批次 B 之前的状态）
--   快照 B = 118781288068088168   15 行（批次 B 追加后）
--
-- 快照 ID 是实例相关的，换环境重跑后必须重新查 snapshots 表，不能照抄。

-- 当前视图：15 行
SELECT COUNT(*) AS current_cnt FROM dp_lab.orders_iceberg;

-- 回到快照 A：12 行
SELECT COUNT(*) AS snap_a_cnt
FROM dp_lab.orders_iceberg VERSION AS OF 5126326331166013474;

-- 明细对照：只选快照 A 当时存在的列
--
-- 注意：DLC 上的时间旅行会连 schema 一起回退。
-- 快照 A 提交时还没有 coupon_id，查它会直接报 UNRESOLVED_COLUMN，
-- 所以这里不能 SELECT *，也不能带 coupon_id。
SELECT order_id, user_id, region, amount, status
FROM dp_lab.orders_iceberg VERSION AS OF 5126326331166013474
ORDER BY order_id
LIMIT 3;

-- 备选写法：按时间戳回退（VERSION AS OF 不可用时）
-- SELECT COUNT(*) FROM dp_lab.orders_iceberg TIMESTAMP AS OF '2026-12-15 17:18:45';