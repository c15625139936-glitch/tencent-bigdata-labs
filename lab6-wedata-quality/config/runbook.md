# DataPulse 订单批处理 Runbook

> 按官方 `runbook-template.md` 逐项填写。这份东西是给下一个接手的人看的，
> 不是给自己看的——所以每一项都写「具体值」，不写「已配置」「正常」。

---

- **Task name and owner（任务名与责任人）**

  `lab6_order_batch`／陈建元

  为什么重要：无责任人的任务失败后会长期没人处理。手册设计决策表里写明
  「任务责任人即告警第一响应人」，这是把「谁会被告警叫醒」提前确定下来。

- **Input partition（输入分区）**

  `dt = 2026-08-13`，源表 `dp_lab.curated_orders`，物理位置
  `cosn://dp-chenjy-lake-2026-<APPID>/curated/orders/dt=2026-08-13/`（2 个 parquet，共 4.48 KB）

  为什么重要：不写分区就等于「全表跑」，既慢又可能读到测试数据。
  Lab 6 的 SQL 每一处都带 `WHERE dt = ...`，这是硬约束。

- **Output table（输出表）**

  | 层 | 表 | 粒度 |
  |---|---|---|
  | prepare | `dp_lab6.stg_orders` | 一行一订单，按 order_id 去重 |
  | transform | `dp_lab6.dws_region_revenue` | 一行一区域 |
  | quality | `dp_lab6.dq_result` | 一行一规则一次运行，追加写 |

- **First log to inspect（失败时先看什么）**

  1. 任务实例状态（成功/失败/等待）—— 先分清是「没跑」还是「跑挂了」
  2. 失败节点的 stderr，找 `AnalysisException`（SQL 写错）或 `AccessDenied`（权限）
  3. 若状态成功但结果为空：查分区是否真的存在
     `SELECT COUNT(*) FROM dp_lab6.stg_orders WHERE dt='...'`
  4. 若结果为空且分区存在：查 `dws` 层是否被 `INSERT INTO` 写重了

  顺序不能跳。手册 p53 的诊断原则是「先判断问题在哪一层，每次只改一个变量」。

- **Quality thresholds（质量阈值）**

  | 规则 | 阈值 | 判据 |
  |---|---|---|
  | `row_count` | > 0 | 分区不能为空 |
  | `duplicate_order_id` | = 0 | 主键唯一 |
  | `negative_amount` | = 0 | 金额非负 |
  | `null_amount` | = 0 | 金额非空 |
  | `total_conservation` | ≤ 0.01 | 加工前后总额守恒（自加，手册未给） |

  失败动作：**阻断下游，不刷新 BI**。不是只告警——这是手册决策表里
  「失败重试 2 次后阻断下游」的落地。

- **Rerun and backfill method（重跑与补数）**

  - **重跑**：原样执行 `01-prepare.sql` → `02-transform.sql` → `03-quality.sql`。
    `INSERT OVERWRITE` 保证幂等，跑一百次结果一样。
  - **补数**：把 SQL 里的 `2026-08-13` 全部替换成目标日期，按同样顺序执行。
    没有调度平台时，这一步靠人工；WeData 里改一个 `${biz_date}` 参数即可。
  - **禁止**：用 `INSERT INTO` 补数。会翻倍且不报错。

- **Rollback boundary（回滚边界）**

  能回滚的：`dp_lab6.*` 三张表（`DROP` 后重跑即可重建）。
  不能回滚的：`dp_lab.curated_orders`——这是 Lab 1 的产物，Lab 2 的时间旅行
  验证过它的快照，删掉会破坏前序实验的连贯性。

  所以：**Lab 6 的任何操作都不允许写入 `dp_lab` 库。**

- **Cleanup owner（清理责任人）**

  陈建元。清理清单：

  | 资源 | 动作 | 状态 |
  |---|---|---|
  | `dp_lab6.stg_orders_faulty` | DROP | 故障演练后立即删 |
  | `dp_lab6.dws_region_revenue_faulty` | DROP | 同上 |
  | `dp_lab6.stg_orders` / `dws_region_revenue` / `dq_result` | 保留 | 作为实验证据 |
  | DLC 引擎 `dp-spark-lab1` | 按需删除 | 空闲不计费，但会占用配额 |
  | COS 桶 `dp-chenjy-lake-2026-<APPID>` | 保留 | 前序 Lab 的产物 |
  | VPC `vpc-dp-lab3` / 子网 `subnet-lab3-gz6` | 保留 | 全部实验共用 |