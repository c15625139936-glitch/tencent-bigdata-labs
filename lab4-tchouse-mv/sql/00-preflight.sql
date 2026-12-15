-- Lab 4 / 步骤 0：环境自检
-- 先跑这三句，确认集群能力，再建表。不确定的先试，不要凭猜测往下写。

-- 1) 版本与部署模式
SELECT VERSION();

-- 2) numbers() 表函数是否可用（用来批量造数）
--    成功返回 10 行 0-9；报错则改用 03-load-data.sql 里的 UNION ALL 备选方案
SELECT number FROM numbers("number" = "10");

-- 3) 当前库列表
SHOW DATABASES;