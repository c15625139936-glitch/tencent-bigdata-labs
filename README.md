# 腾讯云大数据工程师认证 · 实验实战

配套《腾讯云大数据工程师认证》第 11 章实验环节的实操仓库。六个 Lab 围绕同一条电商订单分析链路（DataPulse Analytics），从数据入湖一路做到调度治理。

这里存的是**我自己写的 SQL、执行记录与实验报告**，不含官方物料原件的全量副本。官方手册与物料包在[课程页](https://cloud.tencent.com/edu/learning/course-4741-84273-84372)第 11.1 节下载。

## 六个 Lab 与进度

| # | 实验 | 时长 | 核心产品 | 状态 |
|---|---|---|---|---|
| 1 | 创建 COS 数据湖并使用 DLC 查询 Parquet | 60 min | COS · DLC | 已完成 |
| 2 | EMR Spark SQL 批处理与 Iceberg 表演练 | 75 min | EMR · Spark · Iceberg | 已完成（用 DLC Spark 替代 EMR） |
| 3 | CKafka → Oceanus → TCHouse-D 实时订单流 | 75 min | CKafka · Oceanus · TCHouse-D | 已完成（Oceanus 不可购买，改用 Routine Load） |
| 4 | TCHouse-D 建模与物化视图查询加速 | 45 min | TCHouse-D | 已完成（同步 MV 不可用，改用异步 MV） |
| 5 | ES Service 日志写入、Kibana 检索与生命周期 | 45 min | ES · Kibana | 已完成（手册查询 1 实测 0 条，为受控故障设计） |
| 6 | WeData 批处理编排、质量规则与血缘追踪 | 75 min | WeData · DLC · TCHouse-D | 已完成（WeData 无法自助购买，改用 DLC Spark 模拟三段 DAG） |

## 目录结构

```
.
├── data/
│   └── orders.csv              # 12 行订单种子数据（官方物料，仅用于实验）
├── lab1-cos-dlc/
│   ├── README.md               # 操作记录与排错
│   ├── sql/                    # 建库、建表、CTAS、业务查询
│   └── evidence/               # 查询 ID、扫描量、截图
├── lab2-spark-iceberg/
│   ├── README.md               # 环境替代说明与执行顺序
│   ├── sql/                    # Iceberg 建表、加列、写入、时间旅行、回退
│   └── evidence/
├── lab3-ckafka-doris/
│   ├── README.md               # Oceanus 替代方案、能力对照、排错
│   ├── sql/                    # 建库、明细表、Routine Load、窗口聚合、验证
│   ├── data/                   # 5 条订单事件种子数据
│   └── evidence/
├── lab4-tchouse-mv/
│   ├── README.md               # 四处手册差异、改写验证、为什么没变快
│   ├── sql/                    # 自检、建库、建表、造数、基线、物化视图
│   └── evidence/               # 两次 EXPLAIN、MV 定义、清理截图
├── lab5-es-kibana/
│   ├── README.md               # mapping 决策、空结果排查、时区口径
│   ├── dsl/                    # 建索引、bulk 写入、三条对照查询
│   ├── data/                   # 8 行 logfmt 日志种子数据
│   └── evidence/
├── lab6-wedata-quality/
│   ├── README.md               # 为什么不用 WeData、能力覆盖对照、五条规则设计
│   ├── sql/                    # 自检、准备、加工、质量、幂等、受控故障、血缘
│   ├── config/                 # runbook（按官方八项模板填实值）
│   └── evidence/
├── reports/
│   ├── lab1-report.md          # Lab 1 正式报告
│   ├── lab2-report.md          # Lab 2 正式报告
│   ├── lab3-report.md          # Lab 3 正式报告
│   ├── lab4-report.md          # Lab 4 正式报告
│   ├── lab5-report.md          # Lab 5 正式报告
│   └── lab6-report.md          # Lab 6 正式报告
└── README.md
```

六个 Lab 均已完成。Lab 5 用的是 `dsl/` 而非 `sql/`（ES 用 REST DSL 不用 SQL）；Lab 6 的 `config/` 存 runbook，因为手册要求提交一份可交接的运维手册而不只是 SQL。

## 环境约定

| 项 | 值 |
|---|---|
| 地域 | 广州 ap-guangzhou |
| 计算引擎 | DLC 标准 Spark 引擎，16 CU，按量计费 |
| 单价 | 5.60 元/小时（仅任务执行与资源组运行期间计费） |
| 共享引擎 | SuperSQL `public-engine`（Presto，按扫描量计费） |
| 命名前缀 | `dp-` |

**存储桶名在本仓库中始终写成 `dp-chenjy-lake-2026-<APPID>`**，APPID 已脱敏。实际执行时替换为你自己的桶名。

## 成本纪律

按量计费的三条规矩，写在最前面：

1. **DLC 标准 Spark 引擎按任务执行与资源组运行计费**，空闲时 `0/16 CU` 不产生费用，不需要手动挂起。
2. **EMR、TCHouse-D、ES 是常驻型资源**，实例在跑就计费，必须显式停止或销毁。
3. 每个 Lab 结束当天核对一次费用中心，别等到月底。

Lab 1 的实际开销约 1.4 元，Lab 2 约 0.9 元，详见两份报告。Lab 2 原定的 EMR 集群已用 DLC Spark 引擎替代，省掉集群闲置期的基础开销。

Lab 3 的成本结构不同：CKafka（1.84 元/小时）与 TCHouse-D（3.52 元/小时）**都是常驻计费**，创建即开始计时，合计 5.36 元/小时。这个 Lab 必须一口气跑完立刻销毁，不能像 Lab 1 那样分几天做。实际用时 45 分钟，花费约 4.5 元。

注意两者粒度不同：**TCHouse-D 按秒计价，CKafka 不足一小时按一小时**。CKafka 跨过 60 分钟会直接跳到第二档，是这类实验最容易忽略的成本陷阱。

Lab 4 的 TCHouse-D 存算分离 4 核 16GB（1.34 元/小时）跑了 40 分钟，约 0.90 元。Lab 5 的 ES 2 核 4G × 2 节点加 Kibana（1.55 元/小时）跑了 30 分钟，**0.78 元**。Lab 6 用 DLC Spark 16 CU 跑了约 30 分钟，**约 2.80 元**。

六个 Lab 合计约 **11 元**。作为对照，如果真按手册开 WeData（专业版加调度资源 5,400 元/月起），单个 Lab 6 的成本就是这六个总和的近 500 倍。

## 云端产品可购买性也是实验约束

跑 Lab 3 时遇到一个手册没写的情况：Oceanus 在广州地域无法自助购买按量集群，购买页直接返回「该产品暂不支持在本区域售卖」。官方文档写在计费说明里——「如果控制台不可以直接购买按量计费集群，可以通过在线客服寻求帮助」。

包月最便宜的 12 CU 套餐 2352 元/月，对单人实验而言不可接受。Lab 2 的 EMR 也是同样情况（改用 DLC Spark）。

**结论**：认证实验手册假设学员处于「企业账号 + 全量产品可购买」的前提，个人账号跑实验时会持续撞上可购买性限制。这不是配置问题，是账号类型问题，排错时不要往网络和权限上找。

## 数据说明

`data/orders.csv` 来自官方实验物料包，是合成训练数据，不含任何真实客户信息，仅用于本地实验与 COS 上传。

## 许可

本仓库的 SQL 与文字记录为原创，可自由参考。官方手册、物料包及截图版权归腾讯云所有，不在此仓库分发。