-- Lab 2 步骤 3：写入批次 B，制造第二个数据快照
--
-- 3 行新订单，其中 2 行带 coupon_id，1 行留空（用于对比加列前后老数据的 NULL 表现）。

INSERT INTO dp_lab.orders_iceberg
(order_id, user_id, product_id, region, amount, status, event_time, dt, coupon_id)
VALUES
('O1013','U003','P02','East',199.00,'PAID','2026-08-13T10:15:00',DATE '2026-08-13','C001'),
('O1014','U004','P01','North',59.90,'CREATED','2026-08-13T10:20:30',DATE '2026-08-13',NULL),
('O1015','U007','P05','South',88.00,'PAID','2026-08-13T10:25:45',DATE '2026-08-13','C002');

-- 验证：row_count = 15
SELECT COUNT(*) AS row_count FROM dp_lab.orders_iceberg;

-- 验证：快照变为 2 条，第二条 operation = append
SELECT snapshot_id, operation
FROM dp_lab.orders_iceberg.snapshots
ORDER BY committed_at;