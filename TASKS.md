# LeapAshore 任务清单

2026-12-31 整理。先看[交接](note/handoff.md)和[协作规则](AGENTS.md)。勾选表示该行描述的工作已完成，部署和验收单独记录。原 P0–P2 的完成项、当次授权和当时的数据范围保留在[原清单](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/TASKS.md)。

## 先保护数据，再核对验收

- [x] [#140](https://github.com/MortyYJT/LeapAshore/pull/140) 隔离后端、浏览器与 Mac 测试。正常结束与中断后，模拟业务库、缓存及文件内容一致。
- [x] [#140](https://github.com/MortyYJT/LeapAshore/pull/140) 检查引文高亮、选校名称、账户切换和申请修改后重新读取。两项的前置条件、反例与跳过项见[测量记录](docs/measurements.md#isolated-product-verification-pr-140)。
- [x] 我的申请与截止日期管理已合入 [#91](https://github.com/MortyYJT/LeapAshore/pull/91)。[清单](openspec/changes/application-workspace/tasks.md)的 1.1–3.2 已勾选。
- [ ] 发布负责人核对上述清单 3.3 的备份、增量迁移和上线只读验证记录。另核对[持续部署](openspec/changes/continuous-deploy/tasks.md)的首次运行与手动发布凭据。一次自动部署成功不能证明全部步骤。
- [ ] 开发者核对[账号](openspec/changes/account-access/tasks.md)与[可观测性](openspec/changes/observability/tasks.md)的规范同步和归档条件，两份实现清单均已勾完。

## 尚未收尾的产品工作

- [ ] 材料归并 [#111](https://github.com/MortyYJT/LeapAshore/issues/111) 由开发者对照主线复核归档差异，按[批次清单](openspec/changes/materials-at-scale/tasks.md)继续。区分未读、读过但未列材料和确有条目，保留[小样本与模型标注限制](docs/measurements.md#random-sample-extraction-30-programs-and-one-entry-from-a-linked-page-pr-107)。
- [ ] 界面 [#109](https://github.com/MortyYJT/LeapAshore/issues/109) 由开发者对照现有页面和[遗留检查](openspec/changes/ledger-redesign/tasks.md)核定剩余范围，避免重复重做。
- [ ] MortyYJT 核实线上账号、双设备冲突、提醒收信、移动端安装和自带密钥。管理员权限、告警地址和 Langfuse 设置见[运维指南](docs/deploy.md#observability)，只记录启用状态。
- [ ] MortyYJT 复核学校简称、记忆预算、提醒与告警参数以及[留出集标签](docs/measurements.md#held-out-evaluations-2026-12-05)。新的想法仍放在[想法池](note/product/backlog.md)。

当前范围不含微服务、Kubernetes、Kafka、RabbitMQ、Milvus、Elasticsearch、本地嵌入模型、微调或多智能体。
