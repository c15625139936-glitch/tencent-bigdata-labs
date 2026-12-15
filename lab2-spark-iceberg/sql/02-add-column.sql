-- Lab 2 步骤 2：Schema 演进（加列）
--
-- 观察重点：执行后快照列表不会新增。
-- ADD COLUMNS 只提交一个新的 metadata 版本（COS 上多一个 vN.metadata.json），
-- 不产生数据快照，因为一个数据文件都没动。

ALTER TABLE dp_lab.orders_iceberg ADD COLUMNS (coupon_id STRING);

-- 验证：应看到 coupon_id 排在最后，类型 string
DESCRIBE dp_lab.orders_iceberg;

-- 验证：快照数不变，仍为 1 条
SELECT snapshot_id, operation
FROM dp_lab.orders_iceberg.snapshots
ORDER BY committed_at;