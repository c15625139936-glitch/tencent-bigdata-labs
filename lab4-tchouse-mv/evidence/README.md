# Lab 4 证据清单

手册要求「至少提交一条输入证据、一条过程证据、一条输出证据和一条清理证据」。本实验的核心证据是**同一 SQL 在物化视图前后的两次 Query Profile 对比**。

| 文件 | 对应检查项 | 截图或记录内容 |
|---|---|---|
| `01_input.png` | 输入行数 | `SELECT COUNT(*) FROM orders` 返回 90000；`SHOW PARTITIONS` 显示 10 个分区 |
| `02_resource-config.txt` | 资源可追溯 | 集群 ID、规格、单价、创建时间、网络 |
| `03_task-or-query-id.txt` | 任务可定位 | 每次查询的序号（工作区「查询结果（序号：xxx）」） |
| `04_baseline-explain.txt` | 过程证据 | 物化视图前的 EXPLAIN，确认扫全表 |
| `05_baseline-result.csv` | 输出证据 | 基线查询结果 40 行，导出 CSV |
| `06_mv-explain.txt` | 关键指标 | 物化视图后的 EXPLAIN，确认出现 `mv_dt_region_revenue` |
| `07_mv-result.csv` | 输出行数 | 复测结果 40 行，与 05 逐行一致 |
| `08_profile-before.json` | 扫描行数 | 基线 Query Profile，记录扫描行数与耗时 |
| `09_profile-after.json` | 扫描行数 | 复测 Query Profile，对比下降幅度 |
| `10_partition-pruning.txt` | 分区裁剪 | `dt >= '2026-08-09'` 的 EXPLAIN，确认只扫 2 个分区 |
| `11_cleanup.png` | 清理结论 | 集群列表为空 |

## 两次查询必须严格同条件

对比才成立的前提：

- 同一 SQL 文本
- 同一数据范围（`dt >= '2026-08-01'`）
- 数据量不变（物化视图创建前后不再插入数据）
- 关闭查询缓存，或两次之间间隔足够长

**如果不满足，耗时差异可能来自缓存而不是物化视图。** 手册「受控故障」一节专门提示了「缓存是否影响测试」这一条，这就是它的用处。

## 证据的组织逻辑

前面三个 Lab 的证据都是「截图 + 结果文件」，本实验多一层：**执行计划文本**。

原因是这个 Lab 的结论不是「跑通了」，而是「扫描量下降了」。只看耗时会被缓存干扰，只有 `EXPLAIN` 里出现 `mv_dt_region_revenue` 这个节点，才能证明改写真的发生了，而不是数据碰巧小。