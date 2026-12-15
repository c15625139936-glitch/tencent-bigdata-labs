# Lab 6 证据清单

手册 p47 的完成标志：「不能只提交运行成功截图，至少提交一条输入证据、一条过程证据、一条输出证据和一条清理证据」。

本实验的要求比前几个更细，因为 p52 把验证分成了「功能正确」和「运行可解释」两层。**功能正确说明结果符合预期，运行可解释说明你能回答数据从哪来、扫了多少、为什么成功或失败。**

| 文件 | 对应检查项 | 内容 |
|---|---|---|
| `01_input.png` | 输入证据 | `quality_sample.csv` 期望值 + `curated_orders` 的 12 行 |
| `02_resource-config.txt` | 资源可追溯 | DLC 引擎 DataEngine ID、16 CU、单价 |
| `03_task-or-query-id.txt` | 任务可定位 | 每条 SQL 的 Query ID（DLC 查询历史里复制） |
| `04_preflight.txt` | 过程证据 | `SHOW TABLES` / `DESCRIBE` 输出，证明表和字段 |
| `05_prepare-result.txt` | 输出证据 | `row_count = distinct = 12` |
| `06_transform-reconcile.txt` | **输出证据（关键）** | `stg_total = dws_total`，两数完全相等 |
| `07_quality-result.txt` | 输出证据 | 5 条规则全部 `passed = true` |
| `08_gate-result.txt` | **过程证据（关键）** | `failed_rules = 0`，门禁判定 |
| `09_idempotent-before.txt` | 过程证据 | 重跑前行数、金额 |
| `10_idempotent-after.txt` | 过程证据 | 重跑后完全一致 |
| `11_faulty-rules.png` | **故障证据（关键）** | 坏表上 3 条规则失败，`row_count` 却通过 |
| `12_faulty-samples.txt` | 故障证据 | 重复主键、负金额、NULL 的具体记录 |
| `13_repaired.txt` | 故障证据 | 修复后 4 条规则重新通过 |
| `14_lineage-explain.txt` | 血缘证据 | `EXPLAIN` 输出里的 `Scan iceberg dp_lab6.stg_orders` |
| `15_cleanup.txt` | 清理证据 | 故障表已 DROP，`SHOW TABLES` 只剩 3 张 |

## 三张证据不能省

**`06_transform-reconcile.txt`**：`stg_total` 和 `dws_total` 必须完全相等。这是判断加工有没有丢数据的唯一硬指标。行数对得上但金额对不上，是聚合逻辑出错时最常见的形态。

**`08_gate-result.txt`**：`failed_rules = 0` 这个判定本身，比 5 条规则各自的结果更重要。它证明门禁是「机器读判定」，不是「人眼看结果」。

**`11_faulty-rules.png`**：这张要能同时看到 `row_count` **通过** 和另外三条 **失败**。如果只截失败的规则，说明不了「行数规则在数据翻倍时依然通过」这个陷阱。

## 运行可解释的部分

p52 要求能回答「数据从哪来、扫了多少、为什么成功或失败」。在证据里对应：

- **数据从哪来** → `14_lineage-explain.txt` 的 Scan 节点
- **扫了多少** → DLC 查询历史里的扫描量，记进 `03_task-or-query-id.txt`
- **为什么成功/失败** → `11` 和 `13` 成对出现，证明故障可复现、可修复