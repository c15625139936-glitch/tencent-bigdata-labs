-- Lab 4 / 步骤 2：建事实表 orders
-- 手册原文：UNIQUE KEY(order_id) PARTITION BY RANGE(dt) DISTRIBUTED BY HASH(order_id) BUCKETS 8
--
-- 手册这句直接执行会报两个错，本文件是实测修正版：
--   1. PARTITION BY RANGE(dt) 后缺 PARTITION 定义 -> 语法错误
--   2. UNIQUE KEY 缺 dt -> Error 1105: Merge-on-Write table's partition column must be KEY column
--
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
UNIQUE KEY(order_id, dt)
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

-- 确认分区建出来了（预期 10 行，VisibleVersion 初始为 1，导入数据后变 2）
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
--    按天分区后，查询 08-09 之后的数据只扫 2 个分区，跳过前 8 个。
--    实测：EXPLAIN 显示 partitions=2/10、tablets=16/16。
--    按 region 分区只有 4 个分区，裁剪粒度太粗，且区域分布可能倾斜。
--
-- 3. 分桶：为什么 HASH(order_id) 8 桶
--    order_id 基数高、分布均匀，做哈希分桶后数据不会倾斜。
--    实测：10 分区 × 8 桶 = 80 个 tablet，EXPLAIN 里 tablets=80/80 与之吻合。
--    如果改成 HASH(region) 只有 4 个值，会出现严重倾斜（4 桶中某些桶空）。
--
-- 4. 加速：物化视图预聚合
--    查询都是 SUM(amount) GROUP BY dt, region，
--    建一个按 dt+region 预聚合的物化视图，可把扫描量从 9 万行降到 40 行。
--    注意：Unique 表上的**同步**物化视图不允许带 GROUP BY，必须改用异步物化视图，
--    详见 05-create-mv.sql。
--
-- ============================================================
-- 与手册原文的差异（两处，都会直接报错）
-- ============================================================
-- 差异一：分区定义缺失
--   手册写 `PARTITION BY RANGE(dt)` 后直接接 `DISTRIBUTED BY`，
--   缺少 PARTITION 定义。实际执行会报语法错，必须补 10 个分区的 VALUES 区间。
--   这与 Lab 2 的 `PARTITIONED BY (days(event_time))` 是同一类问题：
--   手册给的是意图示意，不是可执行语句。
--
-- 差异二：UNIQUE KEY 必须包含分区列
--   写成 UNIQUE KEY(order_id) 会报：
--     Error 1105: Merge-on-Write table's partition column must be KEY column
--
--   原因：Doris 的 Unique Key 表默认启用 Merge-on-Write（MoW）。
--   MoW 在写入时就把同 key 的旧行标成删除（delete bitmap），
--   而 bitmap 按分区组织，所以分区列必须出现在 KEY 里，
--   否则引擎无法把「哪一天」和「哪条 key」对应起来。
--
--   修正：UNIQUE KEY(order_id, dt)
--   代价：唯一性约束从 order_id 变成 (order_id, dt)，
--        同一订单跨天更新会产生两行。
--   本实验数据一单只落一天，不受影响；
--   但真实业务里若订单可能跨天变更，需要专门设计（如加版本列或改用 Duplicate + 应用层去重）。
--
--   保留 MoW 的理由：它是 Doris 查询最快的路径。
--   若业务确实要求 order_id 全局唯一且允许跨天，
--   可加 "enable_unique_key_merge_on_write" = "false" 退回旧版 Unique 模型，
--   但读时要做 merge，查询性能下降。