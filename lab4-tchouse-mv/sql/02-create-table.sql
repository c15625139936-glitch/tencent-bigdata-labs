-- Lab 4 / 步骤 2：建事实表 orders
-- 手册原文：UNIQUE KEY(order_id) PARTITION BY RANGE(dt) DISTRIBUTED BY HASH(order_id) BUCKETS 8
-- 注意：手册没写分区具体定义，实际执行必须补 PARTITION 列表，否则报语法错
-- 预期：DESC 显示 6 列；SHOW PARTITIONS 显示 10 个分区

USE dp_lab4;

DROP TABLE IF EXISTS orders;

CREATE TABLE orders (
    order_id   VARCHAR(64)    NOT NULL COMMENT '订单 ID，业务主键',
    dt         DATE           NOT NULL COMMENT '业务日期，分区字段',
    region     VARCHAR(32)    NOT NULL COMMENT '区域，核心过滤维度',
    product_id VARCHAR(64)    NOT NULL COMMENT '商品 ID，分桶备选维度',
    amount     DECIMAL(18, 2) NOT NULL COMMENT '订单金额，聚合字段',
    status     VARCHAR(16)    NOT NULL COMMENT '状态：PAID/CREATED/CANCELLED'
)
UNIQUE KEY(order_id)
PARTITION BY RANGE(dt) (
    PARTITION p20260801 VALUES [('2026-08-01'), ('2026-08-02')),
    PARTITION p20260802 VALUES [('2026-08-02'), ('2026-08-03')),
    PARTITION p20260803 VALUES [('2026-08-03'), ('2026-08-04')),
    PARTITION p20260804 VALUES [('2026-08-04'), ('2026-08-05')),
    PARTITION p20260805 VALUES [('2026-08-05'), ('2026-08-06')),
    PARTITION p20260806 VALUES [('2026-08-06'), ('2026-08-07')),
    PARTITION p20260807 VALUES [('2026-08-07'), ('2026-08-08')),
    PARTITION p20260808 VALUES [('2026-08-08'), ('2026-08-09')),
    PARTITION p20260809 VALUES [('2026-08-09'), ('2026-08-10')),
    PARTITION p20260810 VALUES [('2026-08-10'), ('2026-08-11'))
)
DISTRIBUTED BY HASH(order_id) BUCKETS 8
PROPERTIES (
    "replication_allocation" = "tag.location.default: 1"
);

DESC orders;

-- 确认分区建出来了（预期 10 行）
SHOW PARTITIONS FROM orders;

-- ============================================================
-- 设计决策（对应手册「架构与概念预热」四问）
-- ============================================================
-- 1. 模型：为什么是 Unique Key 而不是 Duplicate
--    订单事件会更新状态（CREATED → PAID → CANCELLED）。
--    Unique Key 按 order_id 去重，同一订单写入多次只保留最新一行，
--    这正是「业务主键 + 更新语义」的要求。
--    代价：导入时要做 merge，比 Duplicate 慢，且无法保留变更历史。
--
-- 2. 分区：为什么用 dt 而不是 region
--    典型查询是 WHERE dt >= '2026-08-01'，日期是必带过滤条件。
--    按天分区后，查询 08-05 之后的数据只扫 6 个分区，跳过前 4 个。
--    按 region 分区只有 4 个分区，裁剪粒度太粗，且区域分布可能倾斜。
--
-- 3. 分桶：为什么 HASH(order_id) 8 桶
--    order_id 基数高、分布均匀，做哈希分桶后数据不会倾斜。
--    8 桶 = 每个桶约 1.1 万行（9 万行数据），单桶扫描量适中。
--    如果改成 HASH(region) 只有 4 个值，会出现严重倾斜（4 桶中某些桶空）。
--
-- 4. 加速：物化视图预聚合
--    查询都是 SUM(amount) GROUP BY dt, region，
--    建一个按 dt+region 预聚合的物化视图，可把扫描量从 9 万行降到几百行。
--    是否真的命中要看 EXPLAIN 和 Query Profile，不能只看耗时。
--
-- ============================================================
-- 与手册原文的差异
-- ============================================================
-- 手册写 `PARTITION BY RANGE(dt)` 后直接接 `DISTRIBUTED BY`，
-- 缺少 PARTITION 定义。实际执行会报错，必须补 10 个分区的 VALUES 区间。
-- 这与 Lab 2 的 `PARTITIONED BY (days(event_time))` 是同一类问题：
-- 手册给的是意图示意，不是可执行语句。