-- Lab 3 / 步骤 5：1 分钟滚动窗口聚合
-- 这是手册里 Flink TUMBLE 窗口在 Doris 侧的等价实现
-- 预期结果见文件末尾

USE dp_lab3;

-- ------------------------------------------------------------
-- 1) 窗口聚合视图：按 1 分钟窗口 + 区域统计
-- ------------------------------------------------------------
DROP VIEW IF EXISTS v_order_window_1m;

CREATE VIEW v_order_window_1m AS
SELECT
    DATE_FORMAT(DATE_TRUNC(ts, 'minute'), '%Y-%m-%d %H:%i:%s')                                   AS window_start,
    DATE_FORMAT(DATE_ADD(DATE_TRUNC(ts, 'minute'), INTERVAL 1 MINUTE), '%Y-%m-%d %H:%i:%s')      AS window_end,
    region,
    COUNT(*)                                                                                     AS order_count,
    SUM(amount)                                                                                  AS revenue,
    SUM(CASE WHEN event_type = 'PAID' THEN amount ELSE 0 END)                                     AS paid_revenue
FROM (
    SELECT
        order_id, user_id, amount, region, event_type,
        STR_TO_DATE(event_time, '%Y-%m-%dT%H:%i:%sZ') AS ts
    FROM order_events_raw
) t
WHERE ts IS NOT NULL
GROUP BY
    DATE_TRUNC(ts, 'minute'), region;

-- 查看窗口结果（按窗口 + 区域，预期 5 行）
SELECT * FROM v_order_window_1m ORDER BY window_start, region;

-- ------------------------------------------------------------
-- 2) 与手册 SELECT 完全对齐的写法：只按窗口分组，不带区域
--    手册原文：GROUP BY window_start, window_end
--    预期 4 行
-- ------------------------------------------------------------
SELECT
    DATE_FORMAT(DATE_TRUNC(ts, 'minute'), '%Y-%m-%d %H:%i:%s')                              AS window_start,
    DATE_FORMAT(DATE_ADD(DATE_TRUNC(ts, 'minute'), INTERVAL 1 MINUTE), '%Y-%m-%d %H:%i:%s') AS window_end,
    COUNT(*)                                                                                AS cnt,
    SUM(amount)                                                                             AS revenue
FROM (
    SELECT amount, STR_TO_DATE(event_time, '%Y-%m-%dT%H:%i:%sZ') AS ts
    FROM order_events_raw
) t
WHERE ts IS NOT NULL
GROUP BY DATE_TRUNC(ts, 'minute')
ORDER BY window_start;

-- ============================================================
-- 预期结果（基于 seed-data/events.json 的 5 条事件）
-- ============================================================
-- 输入 5 条：
--   O1001  U001  128.50  South  PAID       2026-08-13T09:00:01Z
--   O1002  U002   88.00  East   PAID       2026-08-13T09:00:07Z
--   O1003  U001   36.50  South  CANCELLED  2026-08-13T09:01:12Z
--   O1004  U003  259.90  North  PAID       2026-08-13T09:02:20Z
--   O1005  U004   49.00  West   CREATED    2026-08-13T09:03:03Z
--
-- 查询 1（窗口 + 区域，5 行）：
--   window_start         region  order_count  revenue  paid_revenue
--   2026-08-13 09:00:00  East    1             88.00     88.00
--   2026-08-13 09:00:00  South   1            128.50    128.50
--   2026-08-13 09:01:00  South   1             36.50      0.00
--   2026-08-13 09:02:00  North   1            259.90    259.90
--   2026-08-13 09:03:00  West    1             49.00      0.00
--
-- 查询 2（仅窗口，4 行）：
--   2026-08-13 09:00:00 → 09:01:00   cnt 2  revenue 216.50
--   2026-08-13 09:01:00 → 09:02:00   cnt 1  revenue  36.50
--   2026-08-13 09:02:00 → 09:03:00   cnt 1  revenue 259.90
--   2026-08-13 09:03:00 → 09:04:00   cnt 1  revenue  49.00
--
-- 合计 revenue = 561.90，等于 128.50+88.00+36.50+259.90+49.00
-- 窗口总数 4 个，覆盖 09:00 至 09:04。
--
-- ============================================================
-- 与 Flink TUMBLE 的差异（写进报告）
-- ============================================================
-- 1. 语序：Flink 是 TABLE(TUMBLE(TABLE t, DESCRIPTOR(event_time), INTERVAL '1' MINUTE))，
--    在查询时把流切成窗口；Doris 是 GROUP BY DATE_TRUNC(ts, 'minute')，
--    对已经落地的明细做分组。前者窗口随水位推进不断产出，
--    后者只在查询那一刻对存量数据重算。
-- 2. 增量 vs 全量：Flink 每个窗口结束输出一次，之后不再变；
--    Doris 视图每次查询都重算全部历史，数据量变大后会越来越慢。
--    生产上应改成 INSERT INTO ... SELECT 定时物化，或建异步物化视图。
-- 3. 迟到事件：Flink 靠 Watermark 允许迟到 5 秒，
--    超过水位的事件被丢弃。Doris 没有水位概念，
--    迟到数据只要落表就参与聚合，下次查询自动修正结果。
--    这是本改造方案丢失的核心语义。