-- Lab 2 步骤 5：数据回退
--
-- 手册给的路径是 Iceberg 的 stored procedure：
--   CALL dp_lab.system.rollback_to_snapshot('dp_lab.orders_iceberg', <snapshot_id>);
--
-- 在 DLC 上执行会失败：
--   org.apache.spark.sql.catalyst.analysis.NoSuchProcedureException
--     at org.apache.iceberg.spark.BaseCatalog.loadProcedure
--     at org.apache.spark.dlc.SuperSessionCatalog.loadProcedure
--
-- 原因是 DLC 定制了 catalog（SuperSessionCatalog），只挂了表与数据读写能力，
-- 没有把 Iceberg 的 procedure 集注册进去。属于平台能力边界，不是语法问题。
--
-- 替代做法：读旧快照 + INSERT OVERWRITE 重写，让表的数据状态回到快照 A。
-- 这与真回滚的差别见 reports/lab2-report.md 第 4.4 节。

INSERT OVERWRITE TABLE dp_lab.orders_iceberg
SELECT
  order_id, user_id, product_id, region, amount, status, event_time, dt,
  CAST(NULL AS STRING) AS coupon_id
FROM dp_lab.orders_iceberg VERSION AS OF 5126326331166013474;

-- 验证：回到 12 行
SELECT COUNT(*) AS after_rollback FROM dp_lab.orders_iceberg;

-- 验证：快照变 3 条，第三条 operation = overwrite
-- 这一条正是"重写式回退"与"指针回退"的分水岭：快照数增加了。
SELECT snapshot_id, operation
FROM dp_lab.orders_iceberg.snapshots
ORDER BY committed_at;