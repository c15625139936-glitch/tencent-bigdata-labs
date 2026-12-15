-- Lab 3 / 步骤 4：创建 Routine Load 持续消费作业
--
-- 前置：把 <CKAFKA_INTRANET_ADDR> 替换成 CKafka 实例详情页「接入点」里显示的
--       内网地址（形如 10.0.1.15:9092 或 b-xxxxx:9092），不要带 http:// 前缀。
--
-- 执行位置：TCHouse-D SQL 工作区
-- 预期：SHOW ROUTINE LOAD 里 State = RUNNING

USE dp_lab3;

CREATE ROUTINE LOAD dp_lab3.order_events_load ON order_events_raw
COLUMNS(order_id, user_id, amount, region, event_type, event_time)
PROPERTIES (
    "format"                     = "json",
    "jsonpaths"                  = "[\"$.order_id\",\"$.user_id\",\"$.amount\",\"$.region\",\"$.event_type\",\"$.event_time\"]",
    "desired_concurrent_number"  = "1",
    "max_batch_interval"         = "10",
    "max_batch_rows"             = "10000",
    "max_batch_size"             = "10485760",
    "strict_mode"                = "false",
    "timezone"                   = "Asia/Shanghai"
)
FROM KAFKA (
    "kafka_broker_list"            = "<CKAFKA_INTRANET_ADDR>:9092",
    "kafka_topic"                  = "order-events",
    "property.group.id"            = "dp-lab3-order-events",
    "property.kafka_default_offsets" = "OFFSET_BEGINNING"
);

-- 查看作业状态
SHOW ROUTINE LOAD FOR dp_lab3.order_events_load;

-- ============================================================
-- 参数说明（写进报告用）
-- ============================================================
-- format = json
--     消息体是 JSON 对象，一行一条。
-- jsonpaths
--     显式列出 6 个字段的 JSON 路径，按 COLUMNS 的顺序一一对应。
--     不写 jsonpaths 会走「简单模式」，靠列名自动匹配，
--     一旦消息里多一个字段就整行导入失败。显式指定更稳。
-- desired_concurrent_number = 1
--     Topic 有 3 个分区，理论最大并发 3。这里只给 1，
--     目的是让消费速率成为可观察的瓶颈，方便演示「堆积」这个现象。
--     生产环境应设为 3 以吃满分区并行度。
-- max_batch_interval = 10
--     每 10 秒提交一批。调小可以让数据更快出现在表里，
--     便于观察实时性；调大吞吐更高但延迟变大。
-- strict_mode = false
--     宽松模式：单个字段转换失败时置 NULL 而不是整批拒绝。
--     生产环境对金额类字段应设 true，避免脏数据静默入库。
-- property.group.id
--     Doris 2.x 之后的新写法，等价于旧版的 kafka_group_name。
--     这个名字会出现在 CKafka 控制台的「消费组」列表里，
--     后面查堆积（Lag）就靠它定位。
-- property.kafka_default_offsets = OFFSET_BEGINNING
--     从最早的消息开始消费。如果作业建在发消息之前，
--     消息进来后会立刻被消费到，不需要重发。
--     若 Topic 里已有历史消息且只想消费新的，改成 OFFSET_END。
--
-- ============================================================
-- 常见错误
-- ============================================================
-- 报 "Broker: ... Connection refused" / 超时
--     kafka_broker_list 写成了公网地址，或 CKafka 与 TCHouse-D 不在同一 VPC。
-- 报 "Unknown topic"
--     Topic 名拼错，或 Topic 还没创建。
-- State = PAUSED，ReasonOfStateChanged 有内容
--     点 ErrorLogUrls 看详细原因，通常是 JSON 字段类型不匹配
--     （例如 amount 传成了带引号的字符串）。
-- State = CANCELLED
--     不可恢复，必须删掉重建。先 SHOW CREATE ROUTINE LOAD 留存原定义。