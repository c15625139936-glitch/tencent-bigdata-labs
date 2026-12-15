# Lab 1 实验报告：COS 数据湖 + DLC 查询 Parquet

> 状态：**环境已就绪，SQL 待执行回填**
> 本报告在实验进行中写成，结果空位用 `PENDING` 标记，跑完补数。保留空位而不是先编一个数字，是因为实验报告的价值在于可复核。

## 一、实验信息

| 项 | 值 |
|---|---|
| 实验 | 第 11 章 Lab 1 · 创建 COS 数据湖并使用 DLC 查询 Parquet |
| 开始时间 | 2026-12-15 15:30 |
| 地域 | 广州 ap-guangzhou |
| 计算引擎 | DLC 标准 Spark 引擎，`dp-spark-lab1` |
| 引擎规格 | 16 CU（16 核 64 GB），按量计费 5.60 元/小时 |
| 存储 | COS 桶 `dp-chenjy-lake-2026-<APPID>`，私有读写 |
| 数据量 | orders.csv，12 行，约 700 字节 |

选择 16 CU 而不是默认的 128 CU 是刻意的：12 行数据用 128 CU 等于开货车送快递，而默认选项恰好停在 128 CU（44.80 元/小时），下单前必须手动改。

## 二、环境准备与踩坑记录

这一节是报告里最值得留的部分。五个问题都是真实发生的，不是预设。

### 2.1 下单被拒：余额与计费中心

首次点「立即购买」返回：

```
errCode 23030
Balance not enough, please recharge and retry
Billing center in an abnormal state, please try again later or contact us!
```

**判断**：按量计费虽然名义上后付费，但下单时仍校验账户余额，余额为 0 直接拒绝。后半句"计费中心异常"是余额不足的连带状态，不是系统故障。

**处置**：完成实名认证 + 充值后重试成功。

### 2.2 引擎长时间「启动中」

引擎创建后状态停在「启动中」，超过二十分钟。

**判断**：首次创建需要拉起 Spark 集群、初始化元数据服务、启动 2 CU 网关，5–15 分钟属正常范围，超过 20 分钟需要排查。

**处置**：等待后转为「就绪」。注意 DLC 标准 Spark 引擎的终态是「就绪」而不是「运行中」，网关单独显示「运行中」。

### 2.3 「就绪」与计费的关系

引擎页显示 `使用资源 0/16 CU`，说明没有任务占用资源组。

**结论**：标准 Spark 引擎按「任务执行 + 资源组运行」计费，空闲时不产生费用，**不需要手动挂起**。这与 EMR、TCHouse-D 这类常驻型实例的计费模型完全不同，后者只要实例在跑就计费。

这一点容易混淆，因为 DLC 的独享引擎（非 Spark）确实有挂起概念。

### 2.4 桶名被自动加后缀

创建桶时填 `dp-chenjy-lake-2026`，实际生成 `dp-chenjy-lake-2026-1312833792`。

**原因**：COS 桶名全局唯一，原名被占用时系统自动追加 APPID 后缀。

**影响**：SQL 里的 `cosn://` 路径必须用完整桶名，否则表能建但查出来 0 行，且报错信息不指向根因。

**本仓库处理**：APPID 已脱敏为 `<APPID>`，公开仓库不暴露账号标识。

### 2.5 集群网段保持默认

`10.255.0.0/16` 未修改。

**原因**：该网段仅影响联邦查询（DLC 直连外部实例的联合查询）时的内网互通。Lab 1 读 COS 走 `cosn://` 服务通道，不经过账号 VPC。默认段是腾讯云为 DLC 预留的，与常见 VPC 段不冲突。

## 三、执行记录

| 步 | SQL 文件 | 状态 | 结果 |
|---|---|---|---|
| 1 | [01-create-database.sql](../lab1-cos-dlc/sql/01-create-database.sql) | 待执行 | PENDING |
| 2 | [02-create-raw-table.sql](../lab1-cos-dlc/sql/02-create-raw-table.sql) | 待执行 | PENDING |
| 3 | [03-ctas-parquet.sql](../lab1-cos-dlc/sql/03-ctas-parquet.sql) | 待执行 | PENDING |
| 4 | [04-business-query.sql](../lab1-cos-dlc/sql/04-business-query.sql) | 待执行 | PENDING |

## 四、预期结果

以下结果按 `data/orders.csv` 的 12 行数据核算得出，用于核对执行结果，不是跑出来的。

| region | status | order_count | revenue |
|---|---|---|---|
| East | PAID | 4 | 905.90 |
| North | PAID | 2 | 519.80 |
| South | CANCELLED | 1 | 36.50 |
| South | CREATED | 1 | 49.00 |
| South | PAID | 1 | 128.50 |
| South | REFUNDED | 1 | 88.00 |
| West | CREATED | 1 | 49.00 |
| West | PAID | 1 | 65.00 |

合计 12 行、8 个分组。

## 五、扫描量与成本

| 项 | 数值 |
|---|---|
| 全表扫描数据量 | PENDING |
| 分区过滤扫描数据量 | PENDING |
| 引擎计费时长 | PENDING |
| 本次实验总花费 | PENDING |

估算口径：16 CU × 5.60 元/小时，按实际任务执行分钟数计费；Lab 1 全流程预计 15 分钟以内，约 1.5 元；COS 存储 700 字节，可忽略。

## 六、知识点映射

本实验覆盖考纲两个章节的部分内容：

| 考纲章节 | 占比 | 本实验对应点 |
|---|---|---|
| 存储与数据接入基础 | 10% | COS 分层目录 raw / stage / curated、对象存储与本地文件系统的差异 |
| 数据湖计算 DLC | 10% | Serverless 形态、按量计费与空闲零成本、直读 COS 上的 Parquet、查询扫描量与计费的关系 |

未覆盖：DPU 计费模型的具体估算、DLC 与 EMR 的选型对比、联邦查询。这些是纯知识题，靠文档不靠操作。

## 七、下一步

1. 执行四条 SQL，回填第三节与第五节
2. 补 `evidence/` 四类证据图
3. 进 Lab 2 前先看 EMR 成本：按量集群在跑就计费，做完必须显式释放