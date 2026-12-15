-- Lab 3 / 步骤 2：建明细表（Kafka 消息落地表）
-- 设计要点见文件末尾「设计决策」
-- 预期：表创建成功，DESC 显示 7 列

USE dp_lab3;

DROP TABLE IF EXISTS order_events_raw;

CREATE TABLE order_events_raw (
    order_id    VARCHAR(32)    NOT NULL COMMENT '订单 ID',
    user_id     VARCHAR(32)    NOT NULL COMMENT '用户 ID',
    amount      DECIMAL(18, 2) NOT NULL COMMENT '订单金额',
    region      VARCHAR(16)    NOT NULL COMMENT '区域：South/East/North/West',
    event_type  VARCHAR(16)    NOT NULL COMMENT '事件类型：CREATED/PAID/CANCELLED',
    event_time  VARCHAR(32)    NOT NULL COMMENT '事件时间，保留 ISO8601 原值 2026-08-13T09:00:01Z',
    ingest_time DATETIME       NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '入库时间，用于观察端到端延迟'
)
DUPLICATE KEY(order_id)
DISTRIBUTED BY HASH(order_id) BUCKETS 1
PROPERTIES (
    "replication_allocation" = "tag.location.default: 1"
);

DESC order_events_raw;

-- ============================================================
-- 设计决策
-- ============================================================
-- 1. event_time 用 VARCHAR 而不是 DATETIME
--    消息里是 2026-08-13T09:00:01Z，带字母 T 和时区后缀 Z。
--    Doris 的 DATETIME 严格只吃 'yyyy-MM-dd HH:mm:ss'，导入时会静默变成 NULL
--    或直接报错。这和 Lab 1 里 Hive TIMESTAMP 遇到同一个格式是同一类问题。
--    按 raw 层忠实映射的原则：原样存字符串，转换放到查询层做。
--
-- 2. DUPLICATE KEY 而不是 UNIQUE KEY
--    允许重复行。Routine Load 在故障重启时可能重放消息，
--    用 DUPLICATE 模型可以让"重复"这件事情暴露出来，
--    后续用 COUNT(*) vs COUNT(DISTINCT order_id) 就能量化重复程度。
--    如果一开始就用 UNIQUE，重复会被悄悄幂等掉，失去观测能力。
--
-- 3. BUCKETS 1
--    5 条数据。分桶多了只会产生更多小 tablet，且存算分离集群若 BE 数少于
--    bucket 数会报错。单分桶最稳。
--
-- 4. replication_allocation = 1
--    存算分离集群不支持多副本，写 3 会直接建表失败。
--    这一行是存算分离和存算一体在建表语法上的硬性差异。