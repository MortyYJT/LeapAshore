# Session handoff

只写当前状态。历史在 git 里：11-19 到 11-24 每次发布的细节见本文件在 `d5887a0` 的版本，更早的见标签 `archive/handoff-3e77448`、`archive/handoff-ea27c68`。决定见 `note/decisions.md`，数字见 `docs/measurements.md`，运维见 `docs/deploy.md`。

## 生产现状（2026-12-02 核对）

- 地址 https://leapashore.mortyyjt.site ，服务器 `ubuntu@43.161.224.82`（x86_64，2 核，3.6G 内存，常驻约 1.5G 可用并用到交换区；同机还有 Melbourne Marketplace 和个人网站的点赞服务）。
- 代码为 `main` 的 `c5f5f03`（PR #126），之后 `main` 上只有文档提交。Alembic `b3d8f1a6c2e4`。登录模式开启（QQ 邮箱 SMTP）。
- 镜像：`deploy-api:memory-tiers-c5f5f03`、`deploy-web:theme-settings-f373ad9`，worker 和 beat 为 `one-step-add-5bccac5`。回滚镜像 `deploy-{web,api,worker,beat}:pre-memory-tiers-f373ad9`（标回 latest 后 `up -d --no-deps --no-build <服务>`）。服务器上留 5 套回滚镜像、7 个数据库备份，最新 `~/db-backup-20261124-pre-memory-tiers.sql.gz`。
- 服务器的 `deploy/Caddyfile` 有 Melbourne Marketplace 的站点块（12-02 在服务器上加的），已补进仓库。同步 `deploy/` 前先比对，否则会冲掉。

## 这一轮在做（MortyYJT 12-02 定的范围，见 decisions 12-02）

1. 本地收拢成一个文件夹、清分支（本 PR `claude/housekeeping`）。
2. CD：GitHub 构建镜像推 GHCR，`main` CI 通过后自动部署，备份、健康检查、失败回滚。
3. 可观测性：Langfuse Cloud（key 待 MortyYJT 给，没有 key 时关闭）+ #110 的运行记录、管理页「运行状况」、告警邮件。
4. #112：线路代号改用学校中文简称（墨尔本大学 → 墨大）。
5. #109：剩余页面改成线路图设计。半成品在本地分支 `claude/routes-line-map`，先 `git rebase --onto origin/main e6a949d claude/routes-line-map`。
6. #111：只提取 QS 前 200 学校的热门专业（165 所学校共 6,234 个项目，已提取 35 个）。

## 待 MortyYJT

- #112 里需要本人登录的线上检查：顾问改申请出确认卡片、确认写入、有真实申请时的路线图和材料页、两台设备的冲突提示、手机安装、收到提醒邮件、自带密钥。
- 管理员权限：本人登录过一次后，在 api 容器里 `python -m app.roles grant <登录邮箱>`（邮箱不写进仓库）。
- 历次留下的待复核项（各条决定标了「待 MortyYJT 复核」）：顾问记忆的预算数字、提醒的每日上限 1 / 补发 2 天 / 重试 4 次、翻译件归 `transcript`、工具选择评估没有留出集。

## 本地

- 只有 `leapashore/` 一个文件夹。本地分支只有 `main` 和 `claude/routes-line-map`；远端只有 `main`，合并后自动删分支已打开。
- `interview-prep/` 是 MortyYJT 的个人学习资料，只在本机，用 `.git/info/exclude` 忽略，不进仓库。
- `api/var/`（3G 快照、上传文件、提取草稿）不进 git；`api/var/work/materials/` 有 42 个材料提取草稿。

## 坑

- 本机 shell 导出了 `NODE_ENV=development` 和 `NODE_DEBUG`，构建前 unset。
- 对服务器的 SSH 连续连接会被断开，间隔要 160 秒以上才稳；生产常有扫描器请求。
- 本机两组 pytest 不要并行；`make verify` 的走查会改写 `docs/screenshots/`，跑完用 `git checkout -- docs/screenshots && git clean -f docs/screenshots` 还原。
- 本机库里有走查留下的测试账号（`shots-*`、`walk-*`），`api/tests/test_seed.py` 因外键失败时先删它们。
- 停止标记和「一个对话一次一轮」在 api 进程内存里，生产必须单进程 uvicorn。
