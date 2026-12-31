# LeapAshore 交接

## 下一步 · 2026-12-31

重新讨论顾问的整体架构，先沿 [Web、Mac 与 API 的实际入口](../AGENTS.md#从实际入口开始)核实已有能力。[MiniSkydive 接入范围](decisions.md#miniskydive)已确认，调用方式和任务状态归属尚未决定。

## 工程整改 · 2026-12-31

[#140](https://github.com/MortyYJT/LeapAshore/pull/140) 隔离测试数据，补查换号和跨设备更新冲突，拆分顾问事件与采集处理。复查时用[本地命令](../README.md#checks)和[测量记录](../docs/measurements.md#isolated-product-verification-pr-140)，按提交核对[主线检查](https://github.com/MortyYJT/LeapAshore/actions/workflows/ci.yml?query=branch%3Amain)和[部署记录](https://github.com/MortyYJT/LeapAshore/actions/workflows/deploy.yml)。Web 的选校提交会附带账号 ID，一起发布或回退 Web 与 API。

## 整改前的主线基准 · 2026-12-30

[主线快照 8edde3a](https://github.com/MortyYJT/LeapAshore/commit/8edde3a8749094fdd57ab226812325ce48a54347)包含 [#137 账号访问](https://github.com/MortyYJT/LeapAshore/pull/137)和 [#139 顾问首页与原生客户端](https://github.com/MortyYJT/LeapAshore/pull/139)。Web 的 `/`、`/advisor` 和 Mac 默认进入顾问，`/overview` 保留完整时间表。勾选材料不改变申请状态，个人确认不改变学校来源的人工核验状态。

- **发布证据**　该提交有 [CI 回执](https://github.com/MortyYJT/LeapAshore/actions/runs/52770952442)和[自动部署回执](https://github.com/MortyYJT/LeapAshore/actions/runs/52772495119)。当次只更新 Web，API 保持在 [67d0080](https://github.com/MortyYJT/LeapAshore/commit/67d0080d58577ebcb020897c5e510e28e65a700f)。运行版本以部署记录和服务器上的 `deploy/.cd-deployed` 为准。账号实测、回滚演练与 Mac 安装需单独举证。
- **本机客户端**　构建、测试和安装分开，见[Mac 指南](../docs/mac.md)。Web 与正式 Mac 客户端均未接入桌面任务。
- **未合入的材料工作**　原分支已归档。复查见[标签](https://github.com/MortyYJT/LeapAshore/tree/archive/a1-material-review-5f793c7)和[提交 5f793c7](https://github.com/MortyYJT/LeapAshore/commit/5f793c7745b050a4a9caffa2134851d039607afa)，采集见[标签](https://github.com/MortyYJT/LeapAshore/tree/archive/materials-wave-1-561d49f)和[提交 561d49f](https://github.com/MortyYJT/LeapAshore/commit/561d49f471a6c6f62aa1c19fe4dbd2d13f1ef1f1)。恢复时对照最新主线逐文件核查，尤其是 Imperial、MIT、Stanford 的材料。历史批次不能计入主线覆盖率。

## 接续工作

[任务清单](../TASKS.md)区分已验收与待核对的事项。后端测试不得连接日常开发库，走查使用临时库和合成核验样本。另查学校真实原文时，需要匹配版本的快照与分块。[本地检查](../README.md#checks)和[运维手册](../docs/deploy.md)分别说明准备方式。学校快照、批次草稿和原始报告只在本机，勿提交。

留出集标签和复核均由模型完成。`h-multi-step-03` 的标签有误，报告沿用原标签。记忆评估的 `CHANGE_MARKERS` 含「现在」「最新」，仍有将旧值误判为新值的风险。复测时保留原记录并标明新口径。

[产品决定](decisions.md) · [测量与限制](../docs/measurements.md) · [历次发布、批次进度与排查笔记](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/note/handoff.md)
