# Session handoff

只写当前状态。历史在 git 里：11-19 到 11-24 的逐次发布见本文件在 `d5887a0` 的版本，更早的见标签 `archive/handoff-3e77448`、`archive/handoff-ea27c68`。决定见 `note/decisions.md`，数字见 `docs/measurements.md`，运维见 `docs/deploy.md`。

## 本地 A1（2026-12-21，未部署）

- 基于 e4f38e6 的 claude/a1-material-review。原顾问能读学校要求和自查，但读不到上传文件。顾问新增「复查申请材料」，只在本轮将选定申请和当前文字 PDF 摘录送给模型。复用 get_my_applications，专用只读路径禁用写工具和本轮 Langfuse 追踪。模型答复仍在会话里。
- api/tests/test_material_recheck.py 覆盖合成成绩单、一般选修认定和改版后的明确认定，陈旧选择、跨用户、跨项目、护照分类与重复内容。与 test_advisor_application_tools.py、test_application_tools.py 合跑 93 项通过。演示只用隔离库和合成件。
- 下一步用真实模型检查三轮结论和依据，再评估最小变化对照。当前只验证到脚本模型输入，未做跨轮结论保存、主动跟进和浏览器填报。

## 生产现状（2026-12-06）

- 地址 https://leapashore.mortyyjt.site 。api 镜像为 `main` 的 `e6f32c7`（PR #135，只多了评估文件，应用代码同 #133），Alembic `d4b6e8f0a2c1`。登录模式开启。
- **部署已经自动化（PR #130）**：`main` 上 CI 通过后，GitHub 构建镜像推 GHCR，服务器按 digest 拉取切换；改 api 时先备份数据库，健康检查不过自动回滚。手动重部署或回退：Actions → Deploy → Run workflow。细节、退出码、手动回滚见 `docs/deploy.md`「Continuous deployment」。服务器 `deploy/.cd-deployed` 记着每个镜像的部署提交。
- 已经走过的 CD 部署：#131（只 web）、#132（api+web，含迁移和备份 `~/db-backup-20261202-004148-pre-cd-c566b76.sql.gz`）、#133（api+web，含迁移）、#135（只 api，备份 `~/db-backup-20261206-023742-pre-cd-e6f32c7.sql.gz`）。全部成功，没有触发过回滚。
- 可观测性（PR #132）：顾问每轮一行 `advisor_runs`（不含内容）、请求 id、`/admin` 的「运行状况」、告警邮件、GitHub 定时探活。Langfuse 代码已上线但**关着**（没有 key）；告警邮件**没配地址**，目前只写日志和管理页。
- 服务器 Caddyfile 里有 Melbourne Marketplace 的站点块，仓库已同步；CD 发现服务器的 `deploy/` 和仓库不一致会停下，要人工同步。

## 进行中

- **留出集评估已合并（PR #135）**：检索分场景（`hybrid` 跨语言 0.438→0.735、口语模糊 0.285→0.650、复杂多条件 0.622→0.747、精确名对照 0.751→0.761）、工具选择留出集（PR #106 前 52/84，现在 82–83/84）、记忆保留（同等预算滑动窗口 27.3%、分层 97.0%）。数字在 `docs/measurements.md`，做法在 decisions 12-05、12-06。测试只回放记录，不连库、不调模型。
  - 待 MortyYJT：新写的 40 道检索题、84 道工具题和记忆保留的对话/探针/复核都是模型做的、没人复核；`h-multi-step-03` 的标签事后看是错的（数字照原标签报）。
  - 审查留下的低优先级问题：`api/evals/memory_retention.py` 的 `CHANGE_MARKERS` 含「现在」「最新」，把旧值说成现在的回答可能被判对；三次记录里没有出现，数字不受影响。
- **#111 材料提取（热门专业 × QS 前 200，共 2,113 个项目）**：工具已上线（PR #133：PDF 转文字、`targets --hot`、`links`、`accept --unread`）。第一波在分支 `claude/materials-wave-1`（已推送，未开 PR）：读完 77 个（原有 19 + 新增 58）。batch-002 剩 4 个、batch-003 剩 30 个，读的子代理因用量上限停了。批次文件和报告在本机 `api/var/work/materials/waves/`。实测每个项目约 5–6k token、每批 3–5 分钟；全部 73 批估计约 1,200 万 token。
  - 下一步：补完 002/003 → 新上下文审查 → `make verify` → PR → 合并后在生产 `importer --materials-only` 导入（见 deploy.md「Import extracted materials」）→ 下一波。
  - 读者报告里拿不准的约定（视频类陈述、Imperial 商学院 3 个 404 链接标了 `--unread` 等）在各 batch 报告里，合 PR 前汇总进 decisions。
- **#109 剩余页面改线路图设计**：没开始。起点是本地分支 `claude/routes-line-map`，先 `git rebase --onto origin/main e6a949d claude/routes-line-map`。

## 待 MortyYJT

- 告警邮箱：服务器 `deploy/.env` 加 `ALERT_EMAIL=…`，再 `up -d --force-recreate --no-deps api worker beat`。
- Langfuse：key 和区域（EU/US），填 `LANGFUSE_PUBLIC_KEY`、`LANGFUSE_SECRET_KEY`、（US 时）`LANGFUSE_BASE_URL`。
- 登录一次后给自己管理员权限：api 容器里 `python -m app.roles grant <登录邮箱>`，才能看 `/admin`。
- #112 的学校简称表（`web/lib/school-abbreviations.ts`，二选一的几处列在 decisions 12-02）。
- #112 里要本人登录才能做的线上检查（顾问改申请、两台设备冲突、手机安装、收到提醒邮件、自带密钥）。
- 历次待复核项：顾问记忆预算、提醒每日上限 1 / 补发 2 天 / 重试 4 次、告警阈值（10 个 5xx / 5 分钟）。

## 本地

- 只有 `leapashore/` 一个文件夹（评估工作树已在 #135 合并后删除）；本地分支 `main`、`claude/routes-line-map`、`claude/materials-wave-1`，以及本 PR 的分支。
- 本地库 `leapashore_evalresume`：`leapashore_evalci`（9,744 个项目、全部有 bge-m3 向量）的副本，迁移到当前 head，两项留出集评估都在它上面跑。`interview-prep/` 只在本机（`.git/info/exclude`）。
- `api/var/`（快照约 3G、提取草稿、批次报告）不进 git。

## 坑

- 评估标签里的正则，`(?i)` 必须放在最前面：放在中间时 Python 3.11+ 只在打分那一刻报错，钱已经花了（12-05 丢了 0.55 元）。原集 `manual-add-05` 也有这个问题，还没触发。
- `tests/test_model_key.py` 的 503 用例在整套后端单测里偶发失败（redis-py `AttributeError: 'list' object has no attribute 'get'`，共享本地 Redis），单独重跑通过。
- 本机 shell 导出了 `NODE_ENV`、`NODE_DEBUG`，构建前 unset。Docker Desktop 会自己停，测试前看 `docker ps`。
- `make api-dev-bg` 不要接管道（会挂住）；从某个后台 shell 启动的 uvicorn 会随那个 shell 被停掉。
- 测试里 `with TestClient(app)` 会跑应用的关闭钩子，关掉共享的顾问 checkpointer，后面的测试会挂；不要用上下文管理器。
- 走查偶发「AdminPage cannot have a negative time stamp」是 dev server 跑久了，重启 web dev server 再跑。走查会改写 `docs/screenshots/`，跑完 `git checkout -- docs/screenshots && git clean -f docs/screenshots`。
- 对服务器连续 SSH 会被断，间隔 160 秒以上；CD 的部署在服务器上脱离会话运行，断线后用 `result` 取结果。
- 子代理共用用户的用量上限：一次并行开 4 个 Opus 读者，约 10 分钟内就会碰到 5 小时上限。
