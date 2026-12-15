-- Lab 6 / 步骤 1：prepare_orders（DAG 的第一个节点）
--
-- 在 WeData 里这对应一个「SQL 开发任务」节点，配置了 biz_date 参数。
-- 在 DLC 里没有参数机制，DATE '2026-08-13' 必须手工替换成具体日期。
--
-- >>> 这个替换动作本身就是「缺少调度平台」最具体的代价：
-- >>> WeData 里改日期不用动代码，这里每天要改 SQL。

-- ------------------------------------------------------------
-- 1.0 建库（只跑一次）
-- ------------------------------------------------------------
CREATE DATABASE IF NOT EXISTS dp_lab6;

-- ------------------------------------------------------------
-- 1.1 建准备层表
--
-- 和源表的关系：字段基本保留，只做两件事——
--   a) dt 从 date 转成 string（分区字段统一成字符串，便于跨引擎）
--   b) 按 order_id 去重
--
-- >>> 关键设计：这里【不过滤】任何业务数据。
-- >>> 不剔除 NULL 金额、不剔除负数金额、不剔除异常 region。
-- >>> 原因：如果准备层把脏数据洗掉了，后面的质量规则检查的就是
-- >>> 已经干净的产物，永远通过。质量门禁会变成装饰品。
-- >>>
-- >>> 正确分工：
-- >>>   prepare 负责「格式规范 + 去重」
-- >>>   quality 负责「发现脏数据并阻断」
-- ------------------------------------------------------------
DROP TABLE IF EXISTS dp_lab6.stg_orders;

CREATE TABLE dp_lab6.stg_orders (
  order_id    STRING         COMMENT '订单号，业务主键',
  user_id     STRING         COMMENT '用户 ID',
  product_id  STRING         COMMENT '商品 ID',
  region      STRING         COMMENT '销售区域',
  amount      DECIMAL(18,2)  COMMENT '订单金额，单位元',
  status      STRING         COMMENT '订单状态',
  event_time  STRING         COMMENT '事件时间，原始 ISO8601 字符串',
  dt          STRING         COMMENT '业务日期分区，yyyy-MM-dd'
)
USING iceberg
PARTITIONED BY (dt)
COMMENT 'Lab 6 准备层：规范化 + 去重的订单明细';

-- ------------------------------------------------------------
-- 1.2 写入
--
-- 去重规则：同一 order_id 保留 event_time 最大的一条。
-- Iceberg 的 INSERT OVERWRITE 是动态分区覆盖，只重写涉及的分区，
-- 这是后面「幂等重跑」成立的基础。
-- ------------------------------------------------------------
INSERT OVERWRITE dp_lab6.stg_orders

WITH deduped AS (
  SELECT
    order_id,
    user_id,
    product_id,
    region,
    amount,
    status,
    event_time,
    CAST(dt AS STRING) AS dt,          -- date -> string，分区统一口径
    ROW_NUMBER() OVER (
      PARTITION BY order_id
      ORDER BY event_time DESC
    ) AS rn
  FROM dp_lab.orders
  WHERE dt = DATE '2026-08-13'         -- <<< ${biz_date} 的落地位置
)
SELECT order_id, user_id, product_id, region, amount, status, event_time, dt
FROM deduped
WHERE rn = 1;

-- 预期写入 12 行。
-- 源表 12 行、无重复主键、不过滤任何数据，所以行数不变。
-- 如果变成 11 或更少，说明 ROW_NUMBER 的 PARTITION BY 写错了。

-- ------------------------------------------------------------
-- 1.3 节点产出验证
-- ------------------------------------------------------------
SELECT COUNT(*) AS row_count,
       COUNT(DISTINCT order_id) AS distinct_order_id
FROM dp_lab6.stg_orders
WHERE dt = '2026-08-13';

-- 两个数字必须相等（都是 12）。不等说明去重逻辑没生效。

-- ------------------------------------------------------------
-- 1.4 准备层不该改变业务数据 —— 自证
-- 这一步证明「只是规范化，没有偷偷过滤」
-- ------------------------------------------------------------
SELECT
  (SELECT COUNT(*) FROM dp_lab.orders        WHERE dt = DATE '2026-08-13') AS src_rows,
  (SELECT COUNT(*) FROM dp_lab6.stg_orders   WHERE dt = '2026-08-13')      AS stg_rows,
  (SELECT SUM(amount) FROM dp_lab.orders     WHERE dt = DATE '2026-08-13') AS src_total,
  (SELECT SUM(amount) FROM dp_lab6.stg_orders WHERE dt = '2026-08-13')     AS stg_total;

-- 四个数必须成对相等：src_rows = stg_rows，src_total = stg_total。
-- 如果 stg_total 比 src_total 小，说明准备工作里混进了过滤条件——
-- 那质量规则就抓不到东西了。