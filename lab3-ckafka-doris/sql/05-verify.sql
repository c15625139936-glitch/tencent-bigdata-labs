-- Lab 3 / 步骤 6：验证与取证
-- 每一项都对应手册「验证、结果记录与交付证据」表格里的一个检查项

USE dp_lab3;

-- ------------------------------------------------------------
-- 1) 输入证据：落表行数 + 重复检测
--    预期 total_rows = 5，distinct_orders = 5，duplicated = 0
--    若 total > 5 说明消息被重放（Routine Load 重启导致），
--    这正是用 DUPLICATE KEY 建表的价值：重复看得见。
-- ------------------------------------------------------------
SELECT
    COUNT(*)                        AS total_rows,
    COUNT(DISTINCT order_id)        AS distinct_orders,
    COUNT(*) - COUNT(DISTINCT order_id) AS duplicated_rows
FROM order_events_raw;

-- ------------------------------------------------------------
-- 2) 输入证据：明细内容逐条核对
--    预期 5 行，时间列保留 ISO8601 原值（带 T 和 Z）
-- ------------------------------------------------------------
SELECT order_id, user_id, amount, region, event_type, event_time, ingest_time
FROM order_events_raw
ORDER BY event_time;

-- ------------------------------------------------------------
-- 3) 时间口径证据：原值 vs 解析值 vs 端到端延迟
--    parse_ok 必须为 1（能解析），否则 event_time 格式动了
--    lag_seconds 是入库时间减事件时间，量级反映链路延迟
-- ------------------------------------------------------------
SELECT
    order_id,
    event_time                                                          AS raw_value,
    STR_TO_DATE(event_time, '%Y-%m-%dT%H:%i:%sZ')                        AS parsed_ts,
    CASE WHEN STR_TO_DATE(event_time, '%Y-%m-%dT%H:%i:%sZ') IS NULL
         THEN 0 ELSE 1 END                                              AS parse_ok,
    TIMESTAMPDIFF(SECOND,
                  STR_TO_DATE(event_time, '%Y-%m-%dT%H:%i:%sZ'),
                  ingest_time)                                          AS lag_seconds
FROM order_events_raw
ORDER BY event_time;

-- ------------------------------------------------------------
-- 4) 输出证据：窗口聚合结果
--    预期 4 个窗口、5 行（窗口+区域粒度）、revenue 合计 561.90
-- ------------------------------------------------------------
SELECT * FROM v_order_window_1m ORDER BY window_start, region;

SELECT COUNT(*) AS window_rows, SUM(revenue) AS total_revenue
FROM v_order_window_1m;

-- ------------------------------------------------------------
-- 5) 作业状态证据
--    State 应为 RUNNING；Statistic 里的 receivedBytes / loadedRows
--    是 Doris 侧的消费计数，可用来和 CKafka 控制台的消息数对账
-- ------------------------------------------------------------
SHOW ROUTINE LOAD FOR dp_lab3.order_events_load;

-- 只取关键字段，便于截图
SELECT
    Id, Name, State, TableName, DesiredConcurrentNum,
    Progress, Lag, ReasonOfStateChanged, ErrorLogUrls
FROM information_schema.routine_load
WHERE DbName = 'dp_lab3';

-- ------------------------------------------------------------
-- 6) 导入速率监控（对应手册「导入速率」观察点）
--    RoutineLoadStatistic 记录每分钟消费量，能看到速率突变
-- ------------------------------------------------------------
SHOW ROUTINE LOAD FOR dp_lab3.order_events_load\G

-- ============================================================
-- 证据清单（对应 evidence/ 目录）
-- ============================================================
-- 01_input.png          Topic 详情页：分区数 3、消息条数、最后写入时间
-- 02_resource-config.txt CKafka/TCHouse-D 的实例 ID、规格、内网地址、价格
-- 03_task-or-query-id.txt Routine Load 的 Id、group.id、创建时间
-- 04_first-result.csv   窗口聚合查询结果导出
-- 05_lag-zero.png       CKafka 消费组页面：堆积数归零
-- 06_routine-load.png   SHOW ROUTINE LOAD 的 State 截图