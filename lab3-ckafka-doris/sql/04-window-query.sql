-- Lab 3 / 步骤 5：1 分钟滚动窗口聚合
-- 这是手册里 Flink TUMBLE 窗口在 Doris 侧的等价实现
-- 预期结果见文件末尾
--
-- 注意：本文件已按【实测跑通】的写法重写。
-- 最初用 DATE_TRUNC(ts, 'minute') 的版本在 GROUP BY 后引用裸列时
-- 报 ts not in aggregate's output，改用 DATE_FORMAT 截断到分钟后正常。

USE dp_lab3;

-- ------------------------------------------------------------
-- 1) 窗口 + 区域，预期 5 行（实测通过）
-- ------------------------------------------------------------
SELECT
    DATE_FORMAT(ts, '%Y-%m-%d %H:%i:00') AS window_start,
    region,
    COUNT(*)                             AS order_count,
    SUM(amount)                          AS revenue,
    SUM(CASE WHEN event_type = 'PAID' THEN amount ELSE 0 END) AS paid_revenue
FROM (
    SELECT STR_TO_DATE(event_time, '%Y-%m-%dT%H:%i:%sZ') AS ts,
           amount, region, event_type
    FROM order_events_raw
) t
GROUP BY DATE_FORMAT(ts, '%Y-%m-%d %H:%i:00'), region
ORDER BY window_start, region;

-- ------------------------------------------------------------
-- 2) 仅按窗口分组，对齐手册的 SELECT 形态，预期 4 行（实测通过）
-- ------------------------------------------------------------
SELECT
    DATE_FORMAT(ts, '%Y-%m-%d %H:%i:00') AS window_start,
    COUNT(*)                             AS cnt,
    SUM(amount)                          AS revenue
FROM (
    SELECT STR_TO_DATE(event_time, '%Y-%m-%dT%H:%i:%sZ') AS ts, amount
    FROM order_events_raw
) t
GROUP BY DATE_FORMAT(ts, '%Y-%m-%d %H:%i:00')
ORDER BY window_start;

-- ------------------------------------------------------------
-- 3) 带 window_end 的规范版本，预期 4 行（实测通过）
--
-- 为什么不能直接写 DATE_ADD(ts, ...)：GROUP BY 之后 ts 已不在输出集里，
-- Doris 会报 ts not in aggregate's output。
-- 正确做法是先在子查询里把窗口起点算成独立列 win_start，
-- 外层 GROUP BY win_start，再对它做 DATE_ADD。
-- ------------------------------------------------------------
SELECT
    DATE_FORMAT(win_start, '%Y-%m-%d %H:%i:%s')                              AS window_start,
    DATE_FORMAT(DATE_ADD(win_start, INTERVAL 1 MINUTE), '%Y-%m-%d %H:%i:%s') AS window_end,
    COUNT(*)    AS cnt,
    SUM(amount) AS revenue
FROM (
    SELECT
        STR_TO_DATE(DATE_FORMAT(ts, '%Y-%m-%d %H:%i:00'), '%Y-%m-%d %H:%i:%s') AS win_start,
        amount
    FROM (
        SELECT STR_TO_DATE(event_time, '%Y-%m-%dT%H:%i:%sZ') AS ts, amount
        FROM order_events_raw
    ) a
) b
GROUP BY win_start
ORDER BY window_start;

-- ------------------------------------------------------------
-- 4) 对账：原始合计必须等于窗口合计
--    实测 561.90 = 561.90
-- ------------------------------------------------------------
SELECT SUM(amount) AS raw_total FROM order_events_raw;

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
--   window_start          region  order_count  revenue  paid_revenue
--   2026-08-13 09:00:00   East    1             88.00     88.00
--   2026-08-13 09:00:00   South   1            128.50    128.50
--   2026-08-13 09:01:00   South   1             36.50      0.00
--   2026-08-13 09:02:00   North   1            259.90    259.90
--   2026-08-13 09:03:00   West    1             49.00      0.00
--
-- 查询 2（仅窗口，4 行）：
--   2026-08-13 09:00:00   cnt 2  revenue 216.50
--   2026-08-13 09:01:00   cnt 1  revenue  36.50
--   2026-08-13 09:02:00   cnt 1  revenue 259.90
--   2026-08-13 09:03:00   cnt 1  revenue  49.00
--
-- 查询 3（带窗口边界，4 行）：
--   09:00:00 → 09:01:00   2   216.50
--   09:01:00 → 09:02:00   1    36.50
--   09:02:00 → 09:03:00   1   259.90
--   09:03:00 → 09:04:00   1    49.00
--
-- 查询 4：raw_total = 561.90，必须与上面合计一致
-- 合计 = 128.50 + 88.00 + 36.50 + 259.90 + 49.00 = 561.90
--
-- 【踩坑记录】最初的预期值写成 562.40，是人工累加时的笔误（多进 0.5）。
-- 靠 SELECT SUM(amount) 对账才发现。预期值一律用 SQL 算，不要心算。
--
-- ============================================================
-- 与 Flink TUMBLE 的差异（写进报告）
-- ============================================================
-- 1. 语序：Flink 是 TABLE(TUMBLE(TABLE t, DESCRIPTOR(event_time), INTERVAL '1' MINUTE))，
--    在查询时把流切成窗口；Doris 是 GROUP BY DATE_FORMAT(ts, '...%i:00')，
--    对已经落地的明细做分组。前者窗口随水位推进不断产出，
--    后者只在查询那一刻对存量数据重算。
-- 2. 增量 vs 全量：Flink 每个窗口结束输出一次，之后不再变；
--    Doris 每次查询都重算全部历史，数据量变大后线性变慢。
--    生产上应改成 INSERT INTO ... SELECT 定时物化，或建异步物化视图。
-- 3. 迟到事件：Flink 靠 Watermark 允许迟到 5 秒，
--    超过水位的事件被丢弃。Doris 没有水位概念，
--    迟到数据只要落表就参与聚合，下次查询自动修正结果。
--    这是本改造方案丢失的核心语义。