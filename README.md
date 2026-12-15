# 腾讯云大数据工程师认证 · 实验实战

配套《腾讯云大数据工程师认证》第 11 章实验环节的实操仓库。六个 Lab 围绕同一条电商订单分析链路（DataPulse Analytics），从数据入湖一路做到调度治理。

这里存的是**我自己写的 SQL、执行记录与实验报告**，不含官方物料原件的全量副本。官方手册与物料包在[课程页](https://cloud.tencent.com/edu/learning/course-4741-84273-84372)第 11.1 节下载。

## 六个 Lab 与进度

| # | 实验 | 时长 | 核心产品 | 状态 |
|---|---|---|---|---|
| 1 | 创建 COS 数据湖并使用 DLC 查询 Parquet | 60 min | COS · DLC | 已完成 |
| 2 | EMR Spark SQL 批处理与 Iceberg 表演练 | 75 min | EMR · Spark · Iceberg | 已完成（用 DLC Spark 替代 EMR） |
| 3 | CKafka → Oceanus → TCHouse-D 实时订单流 | 75 min | CKafka · Oceanus · TCHouse-D | 未开始 |
| 4 | TCHouse-D 建模与物化视图查询加速 | 45 min | TCHouse-D | 未开始 |
| 5 | ES Service 日志写入、Kibana 检索与生命周期 | 45 min | ES · Kibana | 未开始 |
| 6 | WeData 批处理编排、质量规则与血缘追踪 | 75 min | WeData · DLC · TCHouse-D | 未开始 |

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
├── reports/
│   ├── lab1-report.md          # Lab 1 正式报告
│   └── lab2-report.md          # Lab 2 正式报告
└── README.md
```

后续 Lab 3–6 会按同样结构建目录：`labN-<主题>/` + `README.md` + `sql/` + `evidence/`。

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

## 数据说明

`data/orders.csv` 来自官方实验物料包，是合成训练数据，不含任何真实客户信息，仅用于本地实验与 COS 上传。

## 许可

本仓库的 SQL 与文字记录为原创，可自由参考。官方手册、物料包及截图版权归腾讯云所有，不在此仓库分发。