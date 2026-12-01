# Session handoff

## 当前发布（2026-11-19）

- [线上工作台](https://leapashore.mortyyjt.site/) 已部署动效更新。[PR #92](https://github.com/MortyYJT/LeapAshore/pull/92) 合并提交为 `9226830`，生产镜像从内容一致的分支提交 `241f249` 构建。GitHub `main` 另含 [PR #93](https://github.com/MortyYJT/LeapAshore/pull/93) 的 README 更新 `e8dcfe4`。
- README 已更新中英文产品介绍和 9 张当前界面截图。个人页面使用本地演示账号。GitHub About 已同步产品简介、官网链接和主题标签。
- 路由就绪后，新旧内容用 180ms 交叉淡化。侧栏保持可用，连续点击会结束前一次淡化。下一页加载期间保留旧内容。动效使用 Next.js 的实验性 View Transition，减少动态效果设置会关闭淡化。动效变量集中在 `web/app/motion.css`。
- 工作台和路线图的勾选会即时更新计数与进度，同一任务的快速改动按顺序保存，失败时恢复最近一次确认状态。学校库筛选期间保留旧结果，选校组合保存后平滑衔接。AI 顾问支持停止生成，查看历史消息时保持当前滚动位置。
- 生产构建、258 项前端测试和 Chromium 慢路由、连续切页、手机深色与 Reduced Motion 检查通过。更新截图时的本地浏览器走查通过 183 项。两个 PR 的 web、backend 和 advisor-eval CI 均通过。
- 线上浏览器确认加载了新构建的样式文件，实际观察到页面双向淡化。API 健康检查正常。生产已于 11-19 晚切到登录模式（见「生产运维」第一条），此前为匿名模式。发布验证首次打开路线图时触发了一次匿名会话初始化。复查优先走 `/advisor`、`/schools` 和 `/api/health`。

## 同步冲突处理（PR #94，已上线 2026-11-20 凌晨）

- [PR #94](https://github.com/MortyYJT/LeapAshore/pull/94) 合并提交 `0f67b52`：`application_plans`、`applications`、`roadmap_tasks`、`profiles` 加 `version`（Alembic `e5f6a7b8c9d0`，只加不删）；更新必须带所基于的版本，过期返回 409 和服务器当前内容；手动申请的创建带 `Idempotency-Key`，重试不产生第二条。需求见 `docs/product/PRD-multi-device.md` 3.3，数字见 `docs/measurements.md`「Sync conflict handling」，决定见 `note/decisions.md` 2026-11-20。
- **生产状态**：代码为 `main` 的 `0f67b52`，Alembic `e5f6a7b8c9d0`，登录模式开启。API 和 web 一起部署；api、web、worker、beat 重建（worker 和 beat 现在带登录模式的环境变量），db、redis、caddy 未动。`main` 的 CI 三个 job 全部通过。
- 发布前备份 `~/db-backup-20261120-pre-sync-conflicts.sql.gz`（632,642,230 字节，已校验完整；备份后到部署前生产无写入）。
- 回滚：把 `deploy-api:pre-sync-0f67b52`、`deploy-worker:pre-sync-0f67b52`、`deploy-beat:pre-sync-0f67b52`（镜像 `b47def058a34`）和 `deploy-web:pre-sync-0f67b52`（`3e0f0b5c45ca`）重新标成 `latest`，执行 `up -d --no-build`。迁移只加列，不需要还原数据库。
- 部署后只读检查全部通过：`/api/health` 200；`/api/auth/me` 返回 `authEnabled: true`；四张表的 `version` 列存在，现有行（applications 3、roadmap_tasks 713、profiles 34）都是 1；未登录访问 `/api/application-records` 返回 401；api 日志无错误行；主要页面 200；账号 1、clients 34 与部署前一致。
- **没有验证的**：线上没有做带登录态的写入，409 和幂等创建只在本机测过。两台设备的真实冲突流程需要 MortyYJT 登录后试一次。发布时没刷新的旧页面保存会失败一次（422），刷新后正常。
- 服务器对间隔不到 10 秒的连续 SSH 连接会直接断开，间隔 15 秒以上正常。构建日志留在服务器 `~/deploy-sync.log`。
- 前端冲突规则在 `web/lib/sync-conflict.ts`，前端重做时带走这个文件及其测试即可。
- 本机：开发库已迁到 `e5f6a7b8c9d0`（主检出更新到 `main` 之前在这里跑 alembic 会找不到这个版本）；worktree 在 `../leapashore-sync`；`api-dev-bg` 启动的 uvicorn 不带 `--reload`，改后端后要重启再跑走查。
- 流程说明：这一项按 MortyYJT 2026-11-19 晚的要求走了简化流程（先代码和测试，文档最后补），没有写 OpenSpec。
- 未覆盖：材料上传的幂等；顾问确认后的组合写入不带 base（有几毫秒窗口）；路线图重算不带版本；组合冲突没有逐行合并。审查发现的 7 个问题修了 5 个，修完后没有做第二轮审查。

## 线路图界面第一步（PR #95，已上线 2026-11-20 凌晨）

- [PR #95](https://github.com/MortyYJT/LeapAshore/pull/95) 合并提交 `9aac23f`：换成已确认原型的设计变量（浅色和深色）、深色侧栏外壳、以截止日期画线的总览。手机是顶栏加五个底部标签。后端没有改动。决定见 `note/decisions.md` 2026-11-20「线路图界面第一步」，数字见 `docs/measurements.md`「Line-map interface」。本地 `make verify` 通过（后端 873、前端 290、走查 217/217），CI 三个 job 通过。
- 生产只替换了 web 容器：当前镜像 `deploy-web:metro-ui-9aac23f`，回滚镜像 `deploy-web:pre-metro-ui-9aac23f`（api、worker、beat 也打了同名标签，这次没动）。发布前备份 `~/db-backup-20261120-pre-metro-ui.sql.gz`（632,642,095 字节，已校验）。回滚：把回滚镜像标回 `deploy-web:latest`，在 `deploy/` 下执行 `sudo docker compose -f compose.prod.yaml up -d --no-deps --no-build web`，不需要动数据库。
- 部署后只读检查通过：各页面 200，未登录访问 `/api/application-records` 是 401，`alembic current` 仍为 `e5f6a7b8c9d0`，日志无报错，个人网站正常。**没有用生产账号登录看过已登录的总览。**
- 代码位置：变量和共用样式在 `web/app/globals.css`，外壳在 `web/components/shell/` 和 `web/app/shell.css`，总览在 `web/app/page.tsx`、`web/components/home/DeadlineTable.tsx`、`web/lib/overview.ts`、`web/app/overview.css`。侧栏、总览和「我的申请」共用 `web/components/shell/ApplicationRecords.tsx` 的一次读取。旧页面通过 `globals.css` 顶部的别名读新变量，重做某页时把别名换掉。
- 其余页面（`/applications`、`/roadmap`、`/tiers`、`/portfolio`、`/me`、`/materials`、`/advisor`、`/schools`、学校页、项目页、`/privacy`、`/admin`）只靠变量适配，还没重做。已知不合新规则：分档页每行一个实心按钮；项目页「未分档」是 30px 大字；404 页按钮还叫「首页」。`/portfolio` 手机保存条抬到底部标签栏上方只改了 CSS，没有截图确认。
- 之后的顺序（MortyYJT 11-20 晚确认）：材料归并和材料线路图（后端还没有逐项材料要求的数据），再是其余页面重做。
- 待 MortyYJT 决定：未登录的首页大半屏是空的（不放示例数据），面试官打开链接看到的就是它；中文校名取前三个字作线路代号（「香港科」「新南威」）是否可以；README 的 9 张截图还是旧界面；`TASKS.md` 里「以截止日期驱动总览」已勾掉，确认是否算完成。
- 没验证：Windows（Bahnschrift 数字字体）和真机 Safari；修完审查问题后其余路由没有重新逐页截图；impeccable 引擎没有运行。
- 坑：本地账号如果编辑过学校库申请，`api/tests/test_seed.py` 会因外键失败（它要删 `programs`），跑 `make test` 前先删本地演示账号。走查在有经典滚动条的 Chromium 里，固定栏比窗口窄一个滚动条槽宽。`docs/screenshots/` 走查会改写，本次没有提交。

## 顾问停靠栏（PR #96，已上线 2026-11-20 11:12）

- [PR #96](https://github.com/MortyYJT/LeapAshore/pull/96) 合并提交 `d3da8c7`。顾问停在工作区右侧：1440px 及以上默认打开；901–1439px 打开时侧栏自动收成图标；900px 及以下仍是「顾问」标签整页。侧栏「AI 顾问」是开关（⌘/Ctrl J），Esc 停止正在进行的一轮。`/advisor` 是同一个组件、同一段对话。
- 一轮画成一条线上的各个站：判断问题类型、检索、每次工具调用各一站，可展开看参数和结果；来源卡片、写入前确认卡片（旧值 → 新值，确认后写入是单独一步）、拒答、停止、出错各有画法；可复制、重试、新对话。对话存在浏览器 localStorage（按账号，最多 30 轮），换页面和刷新都在，退出登录清掉。原顾问页左侧的对话列表去掉了。
- 接口：流里新增 `step` 和 `stopped` 事件，`error` 都带 `code`；新增 `POST /api/advisor/stop`；确认提问带 `target` 和 `changes`，确认时对不上就不写；来源带 `fields` / `quotes`。没有迁移，没有新的写入工具。`step` 不放工具原始返回，只给条数和项目名；不认识的工具也能显示（名字、截短到 80 字的参数）。
- 验证：`make verify` 通过（后端 899 passed 1 skipped，前端 321，走查 256/256）；CI web / backend / advisor-eval 通过。新上下文审查发现 10 项，合并前全部修掉，清单在 `docs/measurements.md`「Advisor dock」。
- 部署：重建并替换了 api、worker、beat、web（11:11:52–11:12:17，约 25 秒），caddy、db、redis 未动；alembic 仍是 `e5f6a7b8c9d0`。备份 `~/db-backup-20261120-advisor-dock.sql.gz`（632,642,092 字节，已校验）；回滚镜像 `deploy-{web,api,worker,beat}:pre-advisor-dock-d3da8c7`。
- 线上只读检查通过：9 个页面 200，`/api/health` 200，未登录 `/api/application-records`、`/api/advisor/chat`、`/api/advisor/stop` 都是 401，日志无错误，`mortyyjt.site` 200。
- **没有验证的**：生产开着登录，上线后没能真实问一句，步骤事件经过 Caddy 是否逐条到达没有实测，登录后问一句即可确认。本地没有 `CHAT_API_KEY`，界面是用脚本化模型接真实的 API、图、工具和数据库看的，没有调用任何模型。走查里的停靠栏用的是模拟事件流；契约由后端 26 个测试覆盖。
- 待 MortyYJT 决定：确认卡片的申请状态叫法（申请中、被拒、不考虑）和总览（准备中、未录取、已放弃）是原有的两套，没统一；1440px 以上默认打开停靠栏（未登录也是）要不要改。
- 加写入工具时：在 `api/app/agent/steps.py` 的 `TITLES` 和 `_RESULTS` 里登记就有中文标题和结果；需要确认的工具加进 `graph.CONFIRMED_TOOLS`，`interrupt` 的内容带上 `tool`、`target`、`changes`，并像 `propose_portfolio_change` 那样核对带回来的 `changes`。前端不用改。
- 坑：停止标记和「一个对话同时只跑一轮」都在 api 进程内存里，生产必须保持单个 uvicorn 进程，要开多进程先挪到 Redis（`docs/deploy.md`「Stopping a turn」）。停止不取消正在进行的模型调用，它会跑完并计费；按下停止到服务器收到之间开始的工具仍会执行。rsync 时除了 `deploy/.env`、`deploy/*.bak-*`、`api/var/`，还要排除 `deploy/Caddyfile.before-*`。本地 Next 开发服务器开着压缩时流式响应会攒到最后一起到，已在 `next.config.ts` 关掉（生产的 `/api` 不经过 Next）。登录过期（不是主动退出）时屏幕上的对话保留到换账号登录。本地库里有 3 个 10 月 29 日的 `dbg-*@example.test` 账号，来历不明，没动。

## 未登录总览的演示（PR #97，已上线 2026-11-20 12:27）

- [PR #97](https://github.com/MortyYJT/LeapAshore/pull/97) 合并提交 `2bf827d`。只换了 web，api、数据库、worker、beat、Caddy 没有重启，没有迁移，alembic 仍是 `e5f6a7b8c9d0`。
- 未登录的总览现在用真实的总览组件画一份只读演示：学校、项目、截止日期在打开页面时从公开的 `GET /api/programs` 读，代码里没有日期；申请状态和材料是示例，页面写明。标题、「接下来」和侧栏「我的申请」旁有「演示」标签，标题下有一行说明和登录按钮。
- 选项目的规则在 `web/lib/demo.ts`：12 个计算机类项目的学校库 id，按顺序取有未过截止日期的，每校一个，最多 4 个，两周内截止的优先一个，另取一个学校库里没有任何日期的画成「待确认」。不够 4 个时从这些学校名字含 Comput 的项目补位。有日期的不到 2 个、读取失败或超过 20 秒，就退回原来的登录入口。
- 2026-11-20 线上显示：香港大學 Master of Data Science（12-01）、帝国理工 MSc Computing（01-06，示例为已提交）、新加坡国立 Master of Computing CS（01-31）、UCL Computer Science MSc（03-22）、爱丁堡 Computer Science MSc（无日期）。日期一过会自动换成名单里靠后的项目。
- 演示不发写入请求：行名链接到公开项目页；「更新材料」「标记为已提交」打开登录；「让顾问去查」只把问题放进顾问输入框。顾问输入区未登录时写明「提问需要登录」并给登录入口；未登录点发送是弹出登录、登录后发出原句。1440px 以上未登录仍默认打开停靠栏。
- 验证：`make verify` 通过（后端 899 passed 1 skipped，前端 336，走查 271/271）；CI 三个 job 通过；线上只读检查通过（14 个页面和接口 200，未登录 `/api/application-records` 401，日志无错误，`mortyyjt.site` 200）。生产没有登录，也没有跑写入走查。
- 当前镜像 `deploy-web:signed-out-demo-2bf827d`；回滚镜像 `deploy-{web,api,worker,beat}:pre-signed-out-demo-2bf827d`；备份 `~/db-backup-20261120-pre-signed-out-demo.sql.gz`（632,642,096 字节，已校验）。
- 待 MortyYJT 复核：「让顾问去查」在演示里没有直接弹登录；名单里的项目 id 带采集时生成的后缀，重新采集如果换了 id 要更新 `DEMO_PROGRAM_IDS`，这一季的日期到 2027 年夏天全部过期后会退回登录入口；登录中途过期的人回到总览看到的也是这份演示（带标签）；「香港大學」是学校库里的繁体写法，没有改；演示里的日期都带「待核对」。
- 审查留下没改的 3 条风险：上一条的登录过期；补位只读一页 100 条（现在这些学校共约 50 条）；走查没覆盖非 2xx 的读取失败。
- 坑：`make verify` 的走查会改写 `docs/screenshots/`，跑完用 `git checkout -- docs/screenshots && git clean -f docs/screenshots` 还原，不要提交。服务器上等后台构建结束，不要用 `pgrep -f "<构建命令>"` 循环（会匹配到循环自己），看 `~/build-*.log` 里的 `Image deploy-web Built`。本机系统是深色，`realshot.mjs` 拍出来默认是深色。

## 顾问管理申请的工具（PR #98，已上线 2026-11-20 16:18）

- [PR #98](https://github.com/MortyYJT/LeapAshore/pull/98) 合并提交 `f3c8eb9`，api、worker、beat、web 一起换（切换约 16 秒）。没有迁移，alembic 仍是 `e5f6a7b8c9d0`。
- 顾问新增四个先提议、确认后才写入的工具（`api/app/agent/application_tools.py`）：`propose_manual_application`（学校库没有的项目）、`propose_application_deadline`（轮次和截止日期）、`propose_application_status`、`propose_material_tick`（勾材料和追加一行备注）。`get_my_applications` 现在带轮次、日期、日期来历、是否核对过、来源、状态、材料，学校库项目另带各轮日期的 id。学校库里有的项目仍用 `propose_portfolio_change` 加入。
- 日期只有两种来历：学校库那一行（模型只传 id，日期、轮次名、来源由服务器读，且必须属于这条申请的项目），或申请者在对话里写过的日期（`api/app/agent/stated.py` 由服务器读申请者的消息）。轮次、备注、手动添加的名称只能是申请者的原话。写入后一律「待核对」，顾问不能标成已核对。12 组编造参数对手动和学校库申请各试一遍，全部拒绝、不出卡片、记录不变。
- 写入走 `api/app/services/application_records.py`（和 HTTP 接口同一份代码），带卡片所依据的版本；版本过期不写，并说明别处改了什么。组合工具的写入也带 base 了（#94 留下的那条）。
- 只写一次：重复确认、重启后确认、同一张卡片两个确认同时到，都只写一次；两个对话同时确认同一条记录，10 轮每轮恰好一个写入；进程在提交后、检查点前被 SIGKILL，再确认不重复写；取消不写；用别的账号的申请 id 调工具返回「没有这个申请」。
- 申请状态统一叫：考虑中、准备中、已提交、收到录取、未录取、已放弃。
- 验证：`make verify` 通过（后端 1089 passed 1 skipped，前端 339，走查 275/275）；CI 三项通过；线上只读检查通过（8 个页面 200，未登录访问 `/api/application-records`、`/api/advisor/chat`、`/api/advisor/confirm` 都是 401，日志无 error）。
- 当前镜像 `deploy-{web,api,worker,beat}:agent-tools-f3c8eb9`；回滚镜像 `…:pre-agent-tools-f3c8eb9`；备份 `~/db-backup-20261120-agent-tools.sql.gz`（632,642,092 字节，已校验）。
- **评估集没有实跑，没有任何准确率数字。** `api/evals/tool_choice_cases.json` 97 题（Claude 编写，没有人工复核）。等 MortyYJT 同意花费后运行：`cd api && .venv/bin/python -m evals.run_tools --live --budget-cny 5`（`--estimate` 估算约 1.35–1.47 元，算式见 `docs/measurements.md`；单价取 `app/config.py` 的 DeepSeek 官方价，硅基流动上该模型的实际单价没核实）。跑完把结果文件提交，并在 `tests/test_tool_eval.py` 里加一条重放它的测试。意图分类提示词改了一行（业务操作包含改申请），对原意图评估的影响没测，实跑时一起看。
- 没有验证的：生产没有在线上走一遍确认写入，也没有调用模型；修完审查的 11 条后没有第二轮独立审查。
- 待 MortyYJT 复核：「日期出自申请者的话」不等于「是这条申请的截止日期」，对话里写过的任何日期都算说过，由确认卡片把关；手动添加的学校和项目名必须照抄原话、没写年份的日期在消息里另有年份时不读，两条都偏严。
- 坑：走查偶发失败「'AdminPage' cannot have a negative time stamp」是 dev server 跑久了，重启再跑。服务器 SSH 连接间隔留 30 秒。`make api-dev-bg` 的输出不要接管道，会挂住。
- 以后做材料归并（PRD 3.7）逐项勾选时，在 `ALL_MATERIALS` 旁边加键，工具和卡片已经按「勾」命名。

## 截止提醒邮件（PR #99，已上线 2026-11-20 傍晚）

- [PR #99](https://github.com/MortyYJT/LeapAshore/pull/99) 合并提交 `b0a3852`。规则见 `note/decisions.md` 2026-11-20「截止提醒邮件」，数字见 `docs/measurements.md`「Deadline reminders by email」，运维见 `docs/deploy.md`「Deadline reminders」。
- 已做：登录账号在截止前 14、7、3、1 天收到邮件（设置 → 提醒 可改可关，1 到 90 天、最多 6 个）；只提醒考虑中、准备中的申请，没填日期或日期已过不提醒；同一账号当天到期的提醒合成一封，每账号每天最多 1 封（`REMINDER_DAILY_CAP`）；免登录退订链接和 `List-Unsubscribe` 头；隐私页已说明。邮件只写记录里有的：日期、是否自行核对过、来源链接，并提示到官网确认具体时间和时区。
- 只发一次：`reminder_deliveries` 的唯一约束是（账号、申请、截止日期、提前天数），发信前先插入并提交；改截止日期是新的一行。邮件行用带条件的 `UPDATE` 改成发送中。并发测试（真实 PostgreSQL，8 轮、每轮 6 线程）：6 个同时计划每轮 1 封；6 个同时投递 1 个 `sent`、5 个 `not pending`，邮件后端只被调用一次。
- 补发：某个提前量当天没发成，2 天内可以补，超过就丢掉；更短的提前量已到期时只发更短的；停机恢复后每条申请最多一封。失败：确定没发出的共试 4 次（间隔 1、5、30 分钟），仍失败记 `failed` 并释放认领；结果不明的记 `uncertain`，不重试。
- 生产：beat 每天 09:07（北京时间）跑 `reminders.send_due`，**首次是 2026-11-21**。上线时 dry-run 为 1 个账号、0 封。没有手动发过任何邮件，三张提醒表上线时为空。
- 验证：`make verify` 通过（后端 1187 passed 1 skipped，前端 346，走查 281/281）；CI 三项通过；线上只读检查通过（坏退订令牌返回 400、表不变）。
- 镜像 `deploy-{web,api,worker,beat}:reminders-b0a3852`，回滚镜像 `…:pre-reminders-b0a3852`；备份 `~/db-backup-20261120-pre-reminders.sql.gz`（632,642,098 字节，已校验）。迁移 `a9c4e7d2b6f1` 只新建三张表，回滚代码不用动数据库。`PUBLIC_BASE_URL` 在 `deploy/compose.prod.yaml` 里，`.env` 没改。退订签名密钥每账号一把存数据库。
- 下一步：11-21 09:07 之后看结果，`select send_date, status, attempts, last_error from reminder_emails order by created_at desc;`，并确认邮件在 QQ 邮箱里的样子和退订入口。预览用 `… exec -T worker python -m app.reminders_cli --dry-run`。
- 待 MortyYJT 决定：每日上限 1、补发 2 天、重试 4 次这三个数。
- 没做或没验证：真实 SMTP 下的提醒发送没有验证过，QQ 邮箱对 `List-Unsubscribe` 头的处理未知；没有全站发送总量上限；新加一条 5 天内截止的申请要等到下一个提前量才提醒；邮件没有深色版本；生产部署的事实没有写进 `docs/measurements.md`。
- 坑：对服务器连续发起多次 SSH 或 rsync 会被断开，间隔至少 30 秒；`uncertain` 状态的邮件不会重发，属于设计。

## 可安装（PR #100，已上线 2026-11-20 18:40 前后）

- [PR #100](https://github.com/MortyYJT/LeapAshore/pull/100) 合并提交 `56de183`。只重建了 web、api、worker；beat、Caddy、数据库没动，Caddyfile 没改，alembic 仍是 `a9c4e7d2b6f1`。
- 网站可以安装成应用（PRD 3.2）：清单 `web/app/manifest.ts`，图标 `web/public/icons/`（由 `scripts/make-icons.cjs` 从 `icon.svg` 生成），安装入口在「设置 → 外观」和头像菜单；iOS 显示「分享 → 添加到主屏幕」的步骤；已在独立窗口里运行时不显示。
- service worker `web/public/sw.js` 只在打开页面连不上服务器时返回说明页，不缓存页面和接口，不处理 `/api`，只在生产构建注册。停用方法见 `docs/deploy.md`「Installed app and its service worker」。
- 邮件正文的退订链接改成先确认：页面上点「确认退订」才发请求。`List-Unsubscribe-Post` 一键退订没变。
- 隐私页写明验证码和提醒邮件经 `smtp.qq.com` 发出，不再写腾讯云 SES。
- 验证：`make verify` 通过（后端 1187 passed 1 skipped，前端 357，走查 283/283）；CI 三项通过；线上只读检查 38/38；无头 Chrome 的可安装性检查（清单 0 个解析错误、`getInstallabilityErrors` 为空、`beforeinstallprompt` 在线上触发）本地和线上各 24/24。
- 回滚镜像 `deploy-{web,api,worker,beat}:pre-installable-56de183`；备份 `~/db-backup-20261120-installable.sql.gz`（632 MB，已校验）。
- 没有验证的：真机（iPhone、安卓）上的安装、启动画面、状态栏颜色、主屏幕图标；Safari、Firefox 的实际安装行为。
- 待 MortyYJT 复核：隐私页「发出的邮件也可能保存在这个邮箱的已发送里」取决于 QQ 邮箱设置，没有查，不保存就删掉这半句；清单的两个颜色都用深色侧栏色，浅色主题启动时会先看到一块深色；安装入口放在「外观」里。
- 坑：在 `localhost:3000` 上跑过生产构建的浏览器会留下 service worker，之后 dev server 没起时看到的是说明页，要在浏览器里注销；无痕窗口不触发 `beforeinstallprompt`；本机 curl 走代理，偶尔返回空响应，线上检查失败先重跑一次。

## 图标透明（PR #101，已上线 2026-11-20 19:21）

- [PR #101](https://github.com/MortyYJT/LeapAshore/pull/101) 合并提交 `1f25e9d`，只重建了 web。回滚镜像 `deploy-{web,api,worker,beat}:pre-icons-1f25e9d`，备份 `~/db-backup-20261120-icons.sql.gz`（已校验）。
- 标签页图标（`icon.svg`、`favicon.ico`）和清单里 `purpose: any` 的两张 PNG 没有底色。`icon.svg` 跟随浏览器深浅色（`#121a28` / `#f2f5f9`）；位图用一种中间调 `#6c80a1`。maskable 两张和 `apple-icon.png` 仍是深底（启动器会裁切 maskable；iOS 把透明像素填黑，后者依据是开发者论坛帖子，没有找到 Apple 正式文档）。
- 改图标：编辑 `web/app/icon.svg` 后运行 `node scripts/make-icons.cjs`，`web/lib/icons.test.ts` 会检查生成的文件。
- 验证：前端测试 362，生产构建通过，CI 三项通过；这次没有跑完整 `make verify`。
- 待 MortyYJT 复核：装成应用后，中间调图标在任务栏里不如原来醒目；想恢复就只把 any 两张换回有底的版本。
- 没验证：真实浏览器标签栏、Safari、安装后的任务栏和程序坞、真机 iOS。浏览器缓存 favicon 很久，旧图标可能还会显示一段时间。
- 这次切换 web 容器时，api 日志里前 5 分钟内有登录用户的请求，没有拦住（影响是 web 重启的几秒）。之后的部署改成：切换前在同一条命令里检查 api 日志，有请求就中止。

## 自己的模型密钥（PR #102，已上线 2026-11-20 22:47）

- [PR #102](https://github.com/MortyYJT/LeapAshore/pull/102) 合并提交 `ec00872`，重建了 api、worker、web，beat 没动，alembic 仍是 `a9c4e7d2b6f1`。当前镜像 `deploy-{api,worker,web}:byok-ec00872`，回滚 `deploy-*:pre-byok-ec00872`，备份 `~/db-backup-20261120-byok.sql.gz`（已校验）。
- 申请者在「设置 → 模型密钥」填 DeepSeek 或硅基流动的密钥，只存浏览器 localStorage，随顾问请求放在 `Authorization: Bearer` 头里（服务商 id 在 `X-Model-Provider`），服务器在内存里用完即弃。代码在 `api/app/agent/model_key.py`，测试在 `api/tests/test_model_key.py`。
- 这类请求不占每日 token 额度，频率窗口照旧。服务商是服务器上的固定表（DeepSeek `deepseek-flash`，硅基流动 `deepseek-ai/DeepSeek-V4-Flash`），页面只能发 id。`POST /api/advisor/key/check` 用 `GET /models` 测密钥，不花 token，查不出余额不足。
- 密钥不落地的证明：测试对着本地假服务商跑真实的一轮（假服务商在报错里回显密钥），之后在 SSE 流、DEBUG 日志、本轮写入的所有数据库行（含 checkpoint 三张表）、Redis 所有库里搜整把密钥和末 8 位。首次运行抓到一个真漏洞（LangGraph 把失败步骤的异常存进 `checkpoint_writes`），已修；关掉抹除后测试会失败。
- 不要做的事：不要在 Caddyfile 里加 `log_credentials`，不要把密钥挪到自定义头（转发失败时 Caddy 的错误日志会原样写出自定义头）；不要打开会记录请求头或模型调用的东西（`LANGSMITH_TRACING`、`OPENAI_LOG=debug`）。详见 `docs/deploy.md`「An applicant's own model key」。
- 验证：`make verify` 通过（后端 1234 passed 1 skipped，前端 373，走查 288/288）；之后一个只改测试的提交由 CI 覆盖；CI 三项通过；线上未登录带编造密钥请求三个接口都是 401，日志里搜不到这把密钥。
- 没验证：生产上的真实对话（要登录，且不允许调用模型）；硅基流动的真实密钥；走 `answer_passages` 的自带密钥回合（只有单元测试）；Chromium 以外的浏览器。
- 待 MortyYJT 复核：生产 `CHAT_MODEL` 是 `deepseek-chat`，DeepSeek 文档现在只列 `deepseek-flash` 和 `deepseek-v4-pro`（没有改）；隐私页写了「公开的代码不保存也不记录它」，仓库改私有的话要改这句。
- 坑：Next 开发服务器在停机期间改过 `globals.css` 后会给出旧样式，要再实际改一次文件才刷新；`api-dev-bg` 的输出接了管道会卡住；本机 Docker Desktop 会自己停，测试前先确认 db 和 redis 容器在运行。

## 材料归并：数据、逐项勾选、提取工具（PR #103，已上线 2026-11-21 00:49）

- [PR #103](https://github.com/MortyYJT/LeapAshore/pull/103) 合并提交 `405fe9c`，api、worker、beat、web 一起换（切换 14 秒）。Alembic `b3d8f1a6c2e4`，只加一张表 `program_materials` 和三列。需求见 `docs/product/PRD-multi-device.md` 3.7，数字见 `docs/measurements.md`「Material merging」，决定见 `note/decisions.md` 2026-11-20。
- **PR #103 本身没有运行任何提取，仓库里只有工具，不调模型。** 提取由 Claude Opus 子代理读已存的快照完成（MortyYJT 定的）。忠实度判官没有覆盖材料字段（现有判官调用 DeepSeek，没有接）。
- 采集文件里每个项目可以带一个 `materials` 块（类型九选一、份数、说明、官网原文、出处）。`verify` 逐条核对，不通过的整条拒绝并写明原因，从不改值：原文逐字在快照里且至少 10 个字符；份数必须在原文里独立出现（数字或英文 one–twenty）；说明里的数字也要在原文里。没有块是「还没提取」，空块是「读过、页面没列」，全被拒或撤回的块算没提取。材料放在 `fields` 旁边而不是里面，因为队列重采会整块换掉 `fields`。
- 「材料就绪」一个勾改成逐项勾选加自己的清单（`application_plans.material_ticks`、`custom_materials`）。更新仍要带 `baseVersion`，过期 409；勾一项还要带页面当时显示的那条要求的摘要（`materialBasis`），对不上也是 409。官网要求变了，原来的勾不再算数。旧的 `materials_ready = true` 迁成自己清单里一条已勾的「全部材料（改版前的整体自查）」；生产上线时这张表是 0 行。`materialsReady` 改成算出来的，写入时不再接受（旧页面保存会得到一次 422）。
- 顾问：`get_my_applications` 带每条申请的材料、原文和出处；`propose_material_tick` 多一个参数 `material`，只能勾清单里已有的一项或 `all`，不能加行。工具选择评估集 103 题，仍未实跑。
- 提取工具：`python -m app.collect.material_extract targets | text | accept | withdraw | status`，说明在 `api/data/requirements/README.md`「Brief for a material-extracting agent」。worktree 里没有快照，用 `LEAPASHORE_SNAPSHOT_ROOT` 指到主检出的 `api/var/snapshots`。采集文件里 9,035 个项目本机都有快照文本，其中 7,551 个在本机学校库里。演示名单 12 个里 11 个有快照，`cricos-111671D` 不在任何采集文件里。
- 提取结果到生产：提交采集文件 → PR → 合并 → 部署 → `... exec -T api python -m app.collect.importer --materials-only data/requirements/<school>.json`（只写材料，不动别的；见 `docs/deploy.md`「Import extracted materials」）。
- 评估：`python -m evals.materials --template | --check | --score | --replay`，格式写在文件开头。仓库里只有手写的假页面夹具；真实标注集或结果进仓库时，`tests/test_materials_eval.py` 里那条「还没有真实结果」的测试要换成重放测试。
- 验证：`make verify` 通过（后端 1338 passed 1 skipped，前端 382，走查 295/295）；CI 三项通过；线上只读检查通过（13 个页面和接口 200，未登录访问 `/api/application-records`、`/api/advisor/chat`、`/api/advisor/confirm` 都是 401，`/api/programs` 返回 `materials: null`）。
- 回滚镜像 `deploy-{web,api,worker,beat}:pre-materials-405fe9c`；备份 `~/db-backup-20261121-pre-materials.sql.gz`（632,643,580 字节，已校验）。回滚代码不用动数据库，只是升级后打的勾旧代码看不到。
- 没验证：生产没有登录写入过；审查的 13 条修完后没有第二轮审查；`accept` 的并发只用线程测过；份数只认数字和英文数词。
- 待 MortyYJT 复核：`transcript` 一类把成绩单、学位证、在读证明放在一起；原文核对只是字面检查，「No references are required」里也能找到「references are required」，只有标注集能量出来。

## 材料线路图（PR #104，已上线 2026-11-21 03:27）

- [PR #104](https://github.com/MortyYJT/LeapAshore/pull/104) 合并提交 `5138137`，api、worker、beat、web 一起换（切换 14 秒），没有迁移，alembic 仍是 `b3d8f1a6c2e4`。决定见 `note/decisions.md` 2026-11-21，数字见 `docs/measurements.md`「Materials line map」。
- `/materials` 按原型画成线路图：提取过的项目各是一条线，都要且要求相同的材料是换乘站，其余材料各自停站，和多数不同的标黄。下面的清单逐项勾选，每条要求能点开官网原句和页面链接。没提取的项目是一条不汇入主干的虚线，只有自己的清单。原来的文件库在页面最下面。
- 规则：「通用」只在已提取的项目之间判断（至少两个项目、都要、各一条、份数相同、都没有说明）；「不一样」要有唯一的多数才标黄，2 比 2 不标；英文说明原样显示，没有翻译。
- **线上看到什么取决于导入了多少材料**：没有材料的学校库申请是虚线加「还没提取」；未登录页在至少两个演示项目有材料后才画演示（只用接口给的内容，全部不勾），否则是登录入口。
- 代码位置：规则和排版在 `web/lib/materials-map.ts`，页面在 `web/app/materials/page.tsx`，组件在 `web/components/materials/`，样式在 `web/app/materials.css`。
- 侧栏加了第六项「材料」；手机底栏仍是五个，材料页从总览的「更新材料」、我的申请和头像菜单进。
- 验证：`make verify` 通过（后端 1338 passed 1 skipped，前端 401，走查 314/314）；CI 三项通过；线上只读检查通过。带数据的截图用的是本机编的假材料行，拍完已删。
- 回滚镜像 `deploy-{web,api,worker,beat}:pre-materials-map-5138137`；备份 `~/db-backup-20261121-pre-materials-map.sql.gz`（632,645,125 字节，已校验）。
- 审查留下没改的两条：部署前画出、部署后才确认的勾选卡片会被拒（不写入，提示语说的是学校库变了）；自己清单加行失败时，输入的文字会丢。
- 没验证：生产没有登录看过；Windows、真机、Chromium 以外的浏览器；impeccable 引擎没有运行；审查的 13 条修完后没有第二轮审查；这次部署的事实没有写进 `docs/measurements.md`。
- 待 MortyYJT 复核：英文说明原样显示没有翻译；「准备一份就够」只按类型、份数、有无说明判断；手机底栏要不要放材料；未登录且没有演示时页面大半是空的；超过 8 个申请时线的颜色会重复。
- 坑：地图标签的类名不能叫 `end`、`group` 这类词，会撞上 Tailwind 的工具类；**服务器磁盘剩 8.8G（85%），每次备份 630MB**，旧备份和旧回滚镜像要 MortyYJT 同意后清理；本机库已迁到 `b3d8f1a6c2e4`。

## 第一次材料提取（PR #105，已上线 2026-11-21 04:42）

- [PR #105](https://github.com/MortyYJT/LeapAshore/pull/105) 合并提交 `473a349`，api、worker、beat、web 一起换（切换 14 秒），没有迁移，alembic 仍是 `b3d8f1a6c2e4`。决定见 `note/decisions.md` 2026-11-21「第一次材料提取」，数字见 `docs/measurements.md`「First material extraction」。
- 演示名单里有快照的 11 个项目有了材料：41 条，分在 7 个项目上；港大、帝国理工、港科大、港中文 4 个项目的页面没有列材料（清单在链接出去的页面或 PDF 上，没读）。生产已导入：`program_materials` 41 行，第二次导入写入 0。提取由 Claude Opus 5.5 子代理读快照完成，没有花 API 钱。
- **分数只是流程试跑，不是学校库的质量数字**：32/32/32 对、份数 4/4、空页 4/4（`api/evals/results/materials-2026-11-21.json`，有重放测试）。项目是挑的；标注是 Claude Fable 5.2 子代理做的，不是人；单位是（项目, 类型）；每个项目只读一页。README 里没有写这个数。
- 提取结果改过 5 个块，都用 `accept` 重交，`extractor` 字段写明：3 条翻译件 `other` → `transcript`；曼彻斯特补了两边都漏的「2+2 and 3+1 applicants…」一条；CMU 语言成绩的说明加了条件。标注集没有动，已知缺曼彻斯特那一条。
- 标注约定 13 条在 `api/data/requirements/README.md`「Conventions」，以后提取和标注都按它。
- 读过、页面没列材料的项目不再画成没有站的实线：和没提取的一样是虚线，图例和自己的清单写「页面没列材料」，带读过的那一页的链接，写明「这不等于不用交」。记录新增只读字段 `materialsPageUrl`，只有学校库存着那次快照时才给。总览「接下来」对没有官网要求可对照的项目写「自列材料已勾完」。
- 线上未登录 `/materials` 现在画演示：新加坡国立、UCL、爱丁堡 3 条线，11 个站，都没勾。侧栏演示有 5 个项目，港大和帝国理工页面没列材料，不在图上。
- 验证：`make verify` 通过（后端 1340 passed 1 skipped，前端 404，走查 315/315）；CI 三项通过；线上只读检查通过。审查 8 条全部处理，没有第二轮审查。
- 回滚镜像 `deploy-{web,api,worker,beat}:pre-materials-data-473a349`；备份 `~/db-backup-20261121-pre-materials-data.sql.gz`（632,645,123 字节，已校验）。只回滚数据：`DELETE FROM program_materials` 并把这 11 个项目的 `materials_snapshot_sha256` 置空，或 `material_extract withdraw` 后重新部署导入。
- 没验证：生产没有登录看过；四个空块项目链接出去的页面没读；标注和条目没有人工核对；部署事实没有写进 `docs/measurements.md`。
- 待 MortyYJT 复核：翻译件归 `transcript`；审查后补的曼彻斯特那一条和 CMU 那句说明；演示侧栏 5 个项目而地图只有 3 条线；顾问工具对空块项目只返回空清单、没有说明文字。
- 真实数据下的发现：3 条线之间「通用」是 0 项，没有换乘站。原因是通用规则要求「都没有说明」，而提取出的条目多数带说明。要么放宽规则（都要就算换乘站，个别说明在该线上标黄），要么收紧说明的写法；还没定。
- 坑：`pytest` 和走查都用本机库，跑之前先删本机测试账号和导入的材料行；服务器磁盘 8.8G（85%），有 30 个备份文件，清理要 MortyYJT 同意；zsh 里 `echo` 会改写 JSON 的反斜杠，线上响应用 `curl -o` 存文件再读；`material_extract targets` 必须带 `--school` 或 `--program`，不能一次列出全部。

## 工具选择评估实跑、随机抽样提取（PR #106、#107，已上线 2026-11-21 18:10）

- [PR #106](https://github.com/MortyYJT/LeapAshore/pull/106) 合并提交 `b693af6`，[PR #107](https://github.com/MortyYJT/LeapAshore/pull/107) 合并提交 `d77d32f`，一次部署：只重建了 api、worker、beat（切换 22 秒），web、Caddy、数据库没动，没有迁移，alembic 仍是 `b3d8f1a6c2e4`。决定见 `note/decisions.md` 2026-11-21 两条，数字见 `docs/measurements.md`「Tool-choice evaluation: two live runs」和「Random-sample extraction」。
- **工具选择评估跑了两次**（103 题，`deepseek-chat`，共 1.2546 元，在 MortyYJT 批准的 2 元内）：第一次工具选对 61/103，会出确认卡片的题里模型先用文字问「确认吗」而不调 `propose_*`；改了系统提示词第 10 条和五个 `propose_*` 工具说明的第一行后，同一批题 102/103、全对 101/103，不该出卡片的 10 题 0 张卡片。**第二个数不是留出集数字**（对着失败的题改完再测同一批），题目是模型写的、没有人工复核，各跑一次。剩两题：`manual-add-05` 先问档位，`material-03` 记备注时顺手勾了推荐信。再跑要 MortyYJT 另行同意花费；改提示词里那几句话会让一个测试失败，提醒去改数字旁的说明。
- **随机抽样**：从有快照、还没提取的 7,540 个项目里按种子 20261121 抽 30 个（`api/evals/materials_sample_2026-11-21.json`），Claude Opus 5.5 子代理提取，Claude Fable 5.2 子代理盲标（`api/evals/materials_gold_sample.json`）。**提取方只在 12/30（40%）个项目页上找到任何材料，标注方 13 个**；（项目, 类型）对：标注 33、提取 31、一致 30，份数 3/4，空页 17/17（`api/evals/results/materials-sample-2026-11-21.json`，有重放测试）。样本小、标注是同族模型做的、每个项目只读一页：量的是「项目页上写了什么」。五处分歧没有改任何一边，逐条判断在 measurements 里。
- 提取说明新增约定 14–22（`api/data/requirements/README.md`「Conventions」），是抽样之后写的，只管以后的提取和标注。
- **帝国理工 MSc Computing 多了一条**：从项目页链接的申请页读到「two referees」，`recommendation` 2 封，带 `source_sha256`。计分器不拿别的页面读到的条目和项目页的标注比（列在 `entries_from_other_pages`），试跑的记录分数不变。
- 生产：`program_materials` 75 行，已读项目 41 个（20 个有条目，21 个页面没列）；第二次导入写入 0。线上未登录 `/materials` 现在画四条线（帝国理工、新加坡国立、UCL、爱丁堡），12 个站，通用材料仍是 0 项。
- 验证：`make verify` 通过（后端 1351 passed 1 skipped，前端 404，走查 315/315，第一次走查 314/315 是已知的 AdminPage 时间戳错误，重启 dev server 后通过）；CI 三项通过；线上只读检查通过。新上下文审查 9 条，修了 7 条，没有第二轮审查。
- 回滚镜像 `deploy-{web,api,worker,beat}:pre-sample-d77d32f`；备份 `~/db-backup-20261121-pre-sample.sql.gz`（632,650,917 字节，已校验；14:13 做的，到 18:09 切换之间生产无写入）。只回滚数据：对这 30 个项目 `material_extract withdraw` 后重新部署导入，或删掉它们的 `program_materials` 行并把 `materials_snapshot_sha256` 置空；帝国理工那条撤回后回到空块。
- 服务器备份只留最新 5 个（MortyYJT 2026-11-21 同意）：现存 byok、pre-materials、pre-materials-map、pre-materials-data、pre-sample。磁盘剩 20G。
- 没验证：生产没有登录看过；没有人工核对任何标注或条目；18 个空页只按关键词行看过；部署事实没有写进 `docs/measurements.md`；抽样没有按约定 14–22 重新计分。
- 待 MortyYJT 复核：
  - 帝国理工现在是实线、只有一站，其余材料下写「帝国理工学院的页面没有列这一项」，而链接页只是总览、下一层没读，要不要给这种项目标「不完整」。
  - 约六成项目页不列材料，要不要系统地读链接页。
  - 约定 14 把「Supplementary Application: Required」这种没说清是什么的字段也记成一条。
  - `material-03` 那种顺手勾选算不算错。
  - 要不要另写一套没用来调过提示词的题。
  - Imperial MSc Optics and Photonics 有同一个链接，没有补条目。
- 坑：
  - `app/collect/snapshot.py` 把 PDF 响应当文本存，港大的「Supporting Documents」读不了；主检出快照库里留着不能用的 `7c15263e…`，没有文件引用它。
  - 港中文的 `documents-required` 页因 robots.txt 取不到（TLS 错误）被记为 blocked，没有重试。
  - 评估账号的四个学校库项目一旦被提取，`test_tool_eval.py` 里有一个测试会失败，提醒材料类的题要重看。
  - 不要用 `pkill -f "next dev"`，会杀掉别的 worktree 的开发服务器，按 PID 结束。
  - zsh 里变量不自动按空格拆分，给导入命令传多个文件要用 `${=FILES}`。

## 路线图改成线路图、换乘站规则放宽（PR #108，已上线 2026-11-21 18:58）

- [PR #108](https://github.com/MortyYJT/LeapAshore/pull/108) 合并提交 `ef5adb9`，只重建了 web（切换约 1 秒），api、worker、beat、Caddy、数据库没动，没有迁移，alembic 仍是 `b3d8f1a6c2e4`。决定见 `note/decisions.md` 2026-11-21「路线图改成线路图」和「材料线路图：都要就是换乘站」，数字见 `docs/measurements.md`「The roadmap as a line map」。
- `/roadmap` 按线路图重画：准备是一条墨色的线，阶段是线上的一段（台阶形），任务是站，做完实心；过期的段是红色。各项目是各自颜色的线，从今天画到截止那天；没日期是虚线加「待确认」，已截止的只在下面清单里写，已提交的变灰。手机上竖着画。没有入学时间时不画时间轴和日期，只按先后排。未登录是同一张图，标「演示」，点勾选只弹登录。
- 截止日期现在读「我的申请」的记录（和总览、侧栏同一次读取），不再读选校组合，手动添加的申请也在图上。这一页判断过期改用北京日期。
- 时间短、任务多的一段（每个站分不到时间轴的 1.76%），前两个站画在折下来的竖线上。
- `/materials`：每个已提取的项目都要的材料就是换乘站；带说明、有多条、或份数偏离唯一多数的线在站上标黄，并在清单里按项目分别列出和勾选；「准备一份就够」只对要求完全一样的说。**线上演示的四个项目之间仍然没有换乘站**（没有哪一类材料四个都列了）；换成爱丁堡、CMU、曼彻斯特、国王学院会有两个，等 MortyYJT 决定。
- 代码位置：模型和排版在 `web/lib/roadmap-map.ts`，组件在 `web/components/roadmap/RoadmapMap.tsx`，页面在 `web/app/roadmap/page.tsx`，样式在 `web/app/roadmap.css`。旧时间轴、进度条和 `globals.css` 顶部的旧变量别名已删。
- 验证：`make verify` 通过（后端 1351 passed 1 skipped，前端 441，走查 322/322）；PR 上 CI 三项通过；线上只读检查通过。新上下文审查 5 条全部修掉，没有第二轮审查。
- 当前镜像 `deploy-web:roadmap-ef5adb9`；回滚镜像 `deploy-{web,api,worker,beat}:pre-roadmap-ef5adb9`；备份 `~/db-backup-20261121-pre-roadmap.sql.gz`（632,656,974 字节，已校验）。服务器现存 5 个备份：pre-materials、pre-materials-map、pre-materials-data、pre-sample、pre-roadmap。
- 没验证：生产没有登录看过；合并后 `main` 的 CI 没查到结果；Windows、真机、Chromium 以外的浏览器；impeccable 引擎没运行；部署事实没写进 `docs/measurements.md`；未登录 `/api/roadmap` 返回 200，没确认是否原有行为。
- 待 MortyYJT 复核：申请超过 8 个时颜色重复；未登录示例把时间已过的阶段都画成做完，没有展示红色的过期段；终点站在这一页只有空心和「已提交」两种，没有沿用总览的「材料备齐就实心」。
- 其余页面重做还没开始：分支 `claude/routes-line-map`（只在本地，`0566232`）只有登录提示、加载块、404 页和各区域的空样式表，继续前先 `git rebase --onto origin/main e6a949d claude/routes-line-map`。同时派多个子代理会撞用量上限，一次只派一个。
- 坑：本机没有 API 时可以用夹具服务看页面，但要临时改 `web/next.config.ts` 的转发地址，记得还原、不要提交；生产截图用 `waitUntil: "load"`，用 `networkidle` 会超时。
- 本机：两个 worktree 都是游离 HEAD、工作区干净（`../leapashore-ui` 在 `ef5adb9`，`../leapashore-roadmap` 在 `fcf4cd3`），开发服务器都已停。

## 演示换成有换乘站的四个项目、README 截图换新（PR #113，已上线 2026-11-21 20:33）

- [PR #113](https://github.com/MortyYJT/LeapAshore/pull/113) 合并提交 `dc25ec6`（rebase 合并，一个提交）。只重建了 web（切换约 0.7 秒），api、worker、beat、Caddy、数据库没动，没有迁移，alembic 仍是 `b3d8f1a6c2e4`。**顺序和平常不同**：为了截线上的图，web 是在合并前从 PR 分支部署的（只同步了 `web/lib/demo.ts`），截完图把 README 加进同一个 PR 再合并；合并后 `main` 的树和分支一致，部署的 `demo.ts` 与 `main` 逐字节相同（sha256 前缀 `0d14b35d`）。
- `web/lib/demo.ts` 的名单现在是：CMU MCDS、曼彻斯特 AI MSc、国王学院 AI MSc、爱丁堡 CS MSc、格拉斯哥、港大、港科大、港中文、悉尼。四个都列了成绩单和语言成绩，**线上未登录 `/materials` 现在是 4 条线、2 个换乘站**（成绩单、语言成绩），标题写「4 个项目都要的材料有 2 项」。格拉斯哥也列了这两项，排第五，日期过了顶上去时换乘站还在。帝国理工、新加坡国立、UCL 拿掉了：每个至少缺一项，总览「两周内截止优先」会把它们拉进来，换乘站会在截止前两周消失。用生产学校库的数据按规则模拟到 2027-03，地图一直是 4–5 条线、2 个换乘站。
- 总览和路线图的演示现在是 5 个项目：港大（12-01 截止，按两周内优先选进来；没有材料，不上材料图）加上这四个，爱丁堡没日期画成待确认。12-01 之后港大换成格拉斯哥。项目和日期仍只来自 `GET /api/programs`，代码里没有日期。
- README：总览、顾问栏（用「让顾问去查」把问题放进输入框，没发送）、申请路线图、材料、手机总览，2026-11-21 从线上未登录的演示截（1440×900 浅色，手机 390×844 两倍图），截完自己看过。其余页面（我的申请、分档、选校组合、学校库、学校页、项目页、个人页）的旧截图和没人引用的 `.webp` 删了，README 写明等 #109 重做后再补。README 里三个被截页面的说明改成现在的样子，没加新数字；原有数字逐个对过 `docs/measurements.md`，只有「1,947 个项目有截止日期」和「3,167 所中国院校」出自 PRD、不在 measurements 里，没动。
- 验证：`make verify` 通过（后端 1351 passed 1 skipped，前端 441，走查 322/322）；PR 上 CI 三项通过两次（压成一个提交后重跑），合并后 `main` 的 CI 也通过；新上下文审查无缺陷，改了两句注释；线上只读检查通过（页面和接口 200，未登录 `/api/application-records` 401，web 日志无错误，`mortyyjt.site` 200；切换前 5 分钟 api 没有非健康检查请求）。
- 当前镜像 `deploy-web:demo-interchanges-6875c1a`；回滚镜像 `deploy-{web,api,worker,beat}:pre-demo-interchanges-6875c1a`；备份 `~/db-backup-20261121-pre-demo-interchanges.sql.gz`（632,657,055 字节，gzip 校验过，结尾是 dump complete）。按 MortyYJT 同意的规则删了最旧的 `pre-materials`，现存 5 个：pre-materials-map、pre-materials-data、pre-sample、pre-roadmap、pre-demo-interchanges。
- 没验证：生产没有登录看过；没有测试守着「线上演示有换乘站」，以后给名单里任何项目重新提取材料，都要看一眼未登录的 `/materials`（`demo.ts` 注释里写了）；README 里「Status and limitations」还写着「生产是匿名模式」「提醒没做」，已经过时，这次没改。
- 坑：worktree 里跑 `make dev`/`make db-up` 要带 `COMPOSE_PROJECT_NAME=leapashore`，否则 compose 按目录名另建一套空的 `leapashore-ui-*` 容器和卷，并因端口占用失败（这次建了又删了，本机库没受影响）。本机到线上很慢（每个请求 3–5 秒，偶尔 SSL 断开），截图要等 30 秒，服务器上看是 0.03–0.13 秒；两次 SSH 间隔不足 30 秒会被直接断开。
- 本机：`../leapashore-ui` 游离在 `dc25ec6`、工作区干净，开发服务器已停；`../leapashore-roadmap` 没动。

## README 现状更新（PR #115，2026-11-23，纯文档，没有部署）

- [PR #115](https://github.com/MortyYJT/LeapAshore/pull/115) 合并提交 `8dd30d0`。只改了 `README.md`、`TASKS.md` 和 `docs/measurements.md` 的一句话，生产没有动，alembic 仍是 `b3d8f1a6c2e4`。
- README 不再写「生产是匿名模式」「提醒没做」。现在写明：邮箱验证码登录、未登录的只读演示、逐项材料清单、截止提醒邮件、同步冲突、可安装、自带模型密钥、顾问对申请记录的确认写入；「Status and limitations」按现状重写（材料只读了 41 个项目、其中 20 个有条目，抽样 30 页里 12 页找到材料；提醒补发 2 天；未重做的页面见 #109）。截图一节没动，没有新增数字。
- `TASKS.md`「账号与登录」一条的「登录模式未开」已改成 2026-11-19 开启；`docs/measurements.md` 账号一节同一句也改了。
- 验证：`make check-dates` 通过；PR 上 CI 三项通过；新上下文审查提出的 6 处已修，没有第二轮审查。没有跑 `make verify`，没有访问生产。
- 没验证：README 里的生产现状只依据本文件；「生产还没有确认送达的提醒邮件」依据的是没有 11-21 之后的回查记录。
- 待 MortyYJT：确认提醒邮件和验证码邮件确实收到过，确认后删掉 README 里「No reminder email has been confirmed as delivered」一句。
- 留下没改的：`Makefile` 第 31–32 行注释还写生产是匿名模式；仓库里提交的 `note/handoff.md` 停在 11-18，而 README 链接到它；README 写「所有数字出自 measurements」，但 1,947 和 3,167 出自 PRD；`TASKS.md`「我的申请 + 截止日期管理」仍未勾选；`docs/measurements.md` 账号一节还写着生产没验证过真实发信。

## 路线图只在产生文件的步骤上显示上传（PR #116，已上线 2026-11-23 01:30）

- [PR #116](https://github.com/MortyYJT/LeapAshore/pull/116) 合并提交 `30422cc`（本地压成一个提交，CI 通过后快进推到 `main`）。只重建了 web（切换约 0.6 秒），api、worker、beat、Caddy、数据库没动，没有迁移，alembic 仍是 `b3d8f1a6c2e4`。
- 原因：`/roadmap` 的清单对已登录用户每一行都渲染「上传」，没有按任务区分。现在哪些步骤会留下文件写在 `web/lib/roadmap-files.ts`，按任务 key 逐项列出（33 个步骤里 18 个），没列的只能勾选；不加列、不迁移、不重新 seed。
- 保留上传的：学术与身份材料 5 项、`lang-score`、专项申请材料 6 项、`sub-receipt`、`dec-compare`（Offer 信）、`dec-coe`、`dec-visa`、签证阶段 2 项。「锁定申请组合」整段、报名考试、送分、注册账号、填表、缴费、跟进、面试、押金只能勾选。
- 行上新增「已上传 a.pdf。去材料库」，链接到 `/materials#materials`；已挂在步骤上的文件即使该步骤不再提供上传也照样列出。文件只存在材料库一处，下载、归档、送审都在那里。未登录演示没有上传，走查现在守着这一条。
- 生产 `documents` 表上线前是 0 行（只读查询），没有文件受影响。
- 验证：`make verify` 通过（后端 1351 passed 1 skipped，前端 448，走查 326/326）；PR 和合并后 `main` 的 CI 通过；新上下文审查 9 条，修了 6 条；线上只读检查通过（各页面和 `/api/health` 200，未登录 `/api/application-records` 401，web、api 日志无错误，`mortyyjt.site` 200）。
- 当前镜像 `deploy-web:task-files-30422cc`；回滚镜像 `deploy-{web,api,worker,beat}:pre-task-files-30422cc`；备份 `~/db-backup-20261123-pre-task-files.sql.gz`（632,659,168 字节，gzip 校验过，结尾是 dump complete）。删了最旧的 `pre-materials-map`，现存 5 个：pre-materials-data、pre-sample、pre-roadmap、pre-demo-interchanges、pre-task-files。
- 没验证：生产没有登录看过；Chromium 以外的浏览器和真机；切换前的 api 日志检查匹配到 0 行，没有单独确认 grep 能匹配访问日志格式。
- 待 MortyYJT 决定：`dec-compare` 和 `visa-gs-responses` 保留上传是否合适；缴费凭证（`sub-fee`、`dec-deposit`）没有入口；材料库没有不挂任务的上传入口，不属于任何步骤的文件现在没地方传（后端已支持不带 `task_id`）；同一步骤再传一次是新材料而不是新版本。
- 坑：本机 pytest 的 conftest 会删掉再恢复 `roadmap_tasks`，文档的 `task_id` 被置空，跑完 `make verify` 后本机行上的「已上传」会消失，是测试副作用；本机留了测试账号 `shots-task2-…@example.com`（带 4 个 PDF），`test_seed.py` 因外键失败时先删它。

## 点击导航立即响应（PR #117，已上线 2026-11-23 02:42）

- [PR #117](https://github.com/MortyYJT/LeapAshore/pull/117) 合并提交 `d8ccd2d`（本地压成一个提交，CI 通过后快进推到 `main`）。只重建了 web（切换约 0.6 秒），api、worker、beat、Caddy、数据库没动，没有迁移，alembic 仍是 `b3d8f1a6c2e4`。决定见 `note/decisions.md` 2026-11-23「点击导航立即响应」，数字见 `docs/measurements.md`「Instant navigation feedback」。
- 原因：侧栏选中读的是路由提交后的路径；学校库、学校页、项目页、管理页是服务端渲染、先等接口、没有加载边界，不被预取，点击后要两次网络往返屏幕才变。PR #92 的做法是下一页就绪前保留旧页，等待期间只有一个 180ms 后才出现的小圆点。
- 现在：外壳里有一个乐观路径（`useOptimistic`，和路由的 transition 在同一次点击事件里设置，导航提交、被取代或没发生时自己退回，没有定时器）。侧栏和手机底栏读它；内容区在离开的那一页上面画目标页的占位（真实标题、固定标签、面板和表头，值的位置是同样大小的灰条）。离开的页保持挂载、不可见、位置不动，窗口不滚动，后退时滚动位置还在。各页自己的首次读取用同一份占位。标题立即出现，下面的形状等 60ms 再淡入；Reduced Motion 下立即显示。
- 去掉了路由级 View Transition、等待小圆点和 `experimental.viewTransition`。学校列表和项目表的行链接不再预取。Cmd-K 的搜索表单改成客户端导航。没有用 `loading.tsx`（会把 404 变成流式 200，也会让学校库筛选丢掉「保留旧结果」）。
- 数字（本机生产构建，已登录，每个请求加 400ms）：点「学校库」到侧栏选中和标题出现，865ms → 25ms；加 2000ms 时 4045ms → 27ms。数据到齐的时间没变（849ms、4041ms），那是第 4 项。线上未登录从本机测：927ms → 24ms。
- 代码位置：`web/lib/navigation.ts`（判断）、`web/components/shell/Navigation.tsx`（乐观路径、`push()`、`stayOnPage()`）、`web/components/shell/RouteSkeleton.tsx` 和 `web/app/skeleton.css`（各路由的占位）、`web/components/shell/Shell.tsx`。新路由要在 `navigation.ts` 的 `routeShape` 和 `RouteSkeleton.tsx` 的 `PAGES` 里各加一项，标题要和页面一致（走查会比）。站内跳转用 `useNavigation().push`，不要直接 `router.push`；链接自己的 `onClick` 要留在本页时用 `stayOnPage(event)`，不要只 `preventDefault()`。
- 验证：`make verify` 通过（后端 1351 passed 1 skipped，前端 459，走查 355/355）；PR 和合并后 `main` 的 CI 通过；新上下文审查 7 条，修了 6 条，1 条加了注释，没有第二轮审查；线上只读检查通过（各页面和 `/api/health` 200，`/admin` 和不存在的学校 404，未登录 `/api/application-records` 401，web、api 日志无错误，`mortyyjt.site` 200）。切换前 5 分钟 api 日志 0 行，grep 的格式事先对过真实日志行；健康检查不写进 api 访问日志。
- 当前镜像 `deploy-web:instant-nav-d8ccd2d`；回滚镜像 `deploy-{web,api,worker,beat}:pre-instant-nav-d8ccd2d`；备份 `~/db-backup-20261123-pre-instant-nav.sql.gz`（632,659,169 字节，gzip 校验过，结尾是 dump complete）。删了最旧的 `pre-materials-data`，现存 5 个：pre-sample、pre-roadmap、pre-demo-interchanges、pre-task-files、pre-instant-nav。
- 没验证：生产没有登录看过；真机和 Chromium 以外的浏览器；taste-skill 检查器没跑；数字是单次测量。
- 待 MortyYJT 复核：路线图的占位不知道有几个申请，图比占位高（三个申请时清单下移 130px）；未登录演示页标题下的说明占位里没有，内容会下移；桌面离开顾问整页时顾问栏在提交后才出现，宽度变一次；已在学校库时用 Cmd-K 再搜，旧结果留到新结果到达，没有提示。
- 坑：导航走查靠开发服务器不预取，对生产构建跑会失败；换构建目录构建后要还原 `web/tsconfig.json`；量线上 `/schools` 会产生 api 请求，切换前 5 分钟内不要量。本机测试账号 `shots-task2-…@example.com` 现在多了 3 条手动申请。

## 读过的数据回来立即显示（PR #118，已上线 2026-11-23 11:37）

- [PR #118](https://github.com/MortyYJT/LeapAshore/pull/118) 合并提交 `f7048d2`（本地一个提交，CI 通过后快进推到 `main`）。只重建了 web（切换约 1 秒），没有迁移，alembic 仍是 `b3d8f1a6c2e4`。决定见 `note/decisions.md` 2026-11-23「读过的数据留在这次访问里」，数字见 `docs/measurements.md`「Data kept for the visit」。
- 原因：`useResource`、`useRoadmap` 每次挂载从空开始，离开页面不留；服务端渲染的路由（学校库、学校页、项目页、管理页）路由缓存默认 0 秒。
- 现在：`web/lib/resource-cache.ts` 在页面之上按键保存读到的值（只在内存），挂载时有就先画、后台再读，结果一样不换对象；第一次读仍是占位。保存的有背景、文件、选校组合、路线图定义和任务行、分档按方向的项目、选校按 slug 的项目、管理页两个列表（键在 `web/lib/resource-keys.ts`）。服务端路由 `experimental.staleTimes.dynamic = 300`，5 分钟内回访不发请求，没有后台刷新（`router.refresh()` 一次带出 17 个预取）。
- 写入：`lib/api.ts` 的写接口在服务器答复后把对应键标成过期；申请记录写入让选校组合过期；顾问写入步骤一结束就让背景和选校组合过期；管理员核验或撤销让管理列表和保存的项目过期。读取出发后存过新值的，结果整个丢掉。新增写接口时要在 `lib/api.ts` 里调 `wrote(KEY)`。
- 路线图：任务行和正在保存的勾选记录放在页面之上，勾完立刻切页仍显示勾上，后台读取盖不掉，保存返回后即使原页面已卸载也写回确认的行；重算写入按账号只写一次。勾选失败或冲突的提示只在勾选的页面上显示。
- 版本冲突：背景表单钉住打开时那份背景的版本号；选校组合草稿有就不被读取替换，没有时只在读到不同组合时才跟着换。
- 按账号隔离：会话读到的账号变了或没有了就清空全部保存的值并刷新路由缓存，在途读取的答复不会落进新账号；已有数据的资源被答复 401 时重新读会话。
- 占位：路线图按已知申请数留高度（三个申请时下移 130 px → 12 px）；未登录的总览、路线图、材料占位带演示标记和页面自己的说明句。
- 数字（本机生产构建，已登录，每请求加 2000 ms）：回到路线图看到真实内容 2032 ms → 20 ms，材料、我的、分档、选校组合、学校库同样从约 2 秒降到 13–18 ms；线上未登录回访 `/schools`、`/roadmap` 13 ms。
- 验证：`make verify` 后端 1351 passed 1 skipped，前端 493；走查重启开发服务器后单独重跑 365/365；PR 和合并后 `main` 的 CI 通过；新上下文审查 7 条，修了 6 条，1 条写进文档；线上只读检查通过（页面和 `/api/health` 200，`/admin` 和不存在的学校 404，未登录 `/api/application-records` 401，日志无错误，`mortyyjt.site` 200）。
- 当前镜像 `deploy-web:data-cache-f7048d2`；回滚镜像 `deploy-{web,api,worker,beat}:pre-data-cache-f7048d2`；备份 `~/db-backup-20261123-pre-data-cache.sql.gz`（632,659,164 字节，已校验）。删了 `pre-sample`，现存 5 个：pre-demo-interchanges、pre-roadmap、pre-task-files、pre-instant-nav、pre-data-cache。
- 没验证：生产登录态；两个浏览器实际切换账号；真机和其他浏览器；数字是单次测量。
- 待 MortyYJT：学校库变化最长 5 分钟才出现是否可以；勾选提示是否要跨页保留；另一台设备改过数据时回访先看到旧内容。
- 坑：路由会保存访问过的服务端页面，「还在加载」类走查要用没访问过的地址；开发服务器每次都重新渲染总览路由，扣请求的检查只扣 `/api`；跑走查期间改文件会触发 HMR 导致 `ERR_ABORTED`。学校库校徽回访时懒加载，晚 0.5–1.5 秒出现（留给第 6 项）。

## 过了建议时间的阶段从今天起重排（PR #119，已上线 2026-11-23 12:59）

- [PR #119](https://github.com/MortyYJT/LeapAshore/pull/119) 合并提交 `a8c63f4`（本地压成一个提交，CI 通过后快进推到 `main`）。只重建了 web（切换约 0.55 秒），没有迁移，alembic 仍是 `b3d8f1a6c2e4`。决定见 `note/decisions.md` 2026-11-23「过了建议时间的阶段从今天起重新排」。
- 原因：没做完、原计划已结束的阶段整段画红，写「已过建议时间」。
- 现在：`web/lib/roadmap-schedule.ts` 的纯函数 `schedulePhases` 是唯一决定阶段显示时间的地方。没做完、原计划结束日不晚于今天（北京日期）的段从今天起依次重排，每段天数 = 原计划天数 × 没做的比例；申请前的段要在最早未截止的申请日期（「待核对」的照用并注明）和原计划交完申请的日子中较早的那个之前排完，申请后的段在入学前排完；排不下就等比例压缩，整组平均每项至少一天。剩下的天数不到原计划一半就在标题下、相关段旁边和阶段说明里显示黄色「时间很紧」，带具体数字。不再有红色的段。任务行仍存原计划日期，重排只在显示时做。未登录演示按原计划勾选（读 `phase.planned`），永远按计划走。
- 图面：重排的段写「重排后 xx 起」，阶段说明同时写新旧两个时间（「系统按今天重新排的建议……（原来建议……）」）；第一段被重排时时间轴从今天开始，前面有做完的段时画一条浅灰细线到今天，图例「原来的建议时间」；手机竖排被压缩的段至少 44px 高。
- 验证：`make verify` 后端 1351 passed 1 skipped，前端 517（审查修复后），走查 368/368；PR 和合并后 `main` 的 CI 通过；新上下文审查 6 条，修了 4 条；线上只读检查通过。我看过本机复现 MortyYJT 状态的前后截图（两段红 → 从今天起重排）和「时间很紧」的截图。
- 当前镜像 `deploy-web:reschedule-a8c63f4`；回滚镜像 `deploy-{web,api,worker,beat}:pre-reschedule-a8c63f4`；备份 `~/db-backup-20261123-pre-reschedule.sql.gz`（632,659,165 字节，已校验）。删了 `pre-roadmap`，现存 5 个：pre-demo-interchanges、pre-task-files、pre-instant-nav、pre-data-cache、pre-reschedule。
- 没验证：生产登录态；真机和其他浏览器；taste-skill 检查器。
- 待 MortyYJT：「不到一半」和「平均每项一天」两个门槛；黄色同时表示「时间很紧」（第 8 项配色一起看）；压缩时不区分本身要等几周的步骤（认证、送分）。
- 已知缺陷（协调者决定在第 9 项里修）：没有过期段时，原计划交完申请晚于最早截止日期也照原样显示，于是勾掉最后一个过期步骤后「时间很紧」会消失、实际更紧。改法：申请前的段一律以最早截止日期为界。
- 坑：本机多了测试账号 `shots-task5-…@example.com`（三个手动申请）；ssh 里 `nohup … &` 时本地可能不返回，服务器上的任务照常跑完；线上截图的 `goto` 要给 240 秒。

## 切页、加载和数据填入的动效（PR #120，已上线 2026-11-23 18:30）

- [PR #120](https://github.com/MortyYJT/LeapAshore/pull/120) 合并提交 `4025a96`（本地压成一个提交，CI 通过后快进推到 `main`）。只重建了 web（切换约 0.54 秒），没有迁移，alembic 仍是 `b3d8f1a6c2e4`。决定见 `note/decisions.md` 2026-11-23「切页、加载和数据填入的动效」，数字见 `docs/measurements.md`「Motion on page switch, loading and fill-in」。
- 原因（先审计，本机生产构建，每请求加 400/2000 ms，登录与未登录、桌面与手机、深浅色、减少动态）：占位换成内容是硬切；整页加载时占位会中途消失约 150 ms 再出现；减少动态下快的页面闪一帧占位；整页加载有位移（路线图 0.14、手机未登录演示 0.11、我的 0.10）；回学校库时校徽每次重新请求；Cmd-K 搜索和翻页没有「正在筛选」。没有长任务，没有掉帧。
- 现在（`web/lib/motion.ts` 决定，`web/components/shell/Motion.tsx` 执行，不经 React 状态）：切页时内容区从 40% 不透明度在 180 ms 内变实，点击当帧开始，没有离开动画；占位前 100 ms 不画灰条，之后淡入；只有灰条显示过内容才淡入（180 ms），缓存和快到的数据直接画；侧栏选中是一个滑动的形状（Web Animations），手机底栏保持颜色渐变；学校库筛选、翻页、Cmd-K 共用「查询待到」状态（按钮「筛选中…」，旧结果 140 ms 后退到 50%）。路线图读到申请后才画图，未登录演示等示例项目到了才画；离开顾问整页时工作区在点击当帧让出停靠栏宽度；`/logos/*` 缓存一年（immutable）。减少动态保留 100 ms 等待，去掉全部动画。
- 数字（本机生产构建）：点击到侧栏选中+标题 6–30 ms → 7–32 ms（没有回退）；整页加载位移：路线图 0.1445 → 0、手机未登录路线图 0.1077 → 0、我的 0.1016 → 0.0446；回学校库时校徽 2.5 s/9.0 s → 23–33 ms。线上未登录回访学校库 26 ms。
- 验证：`make verify` 后端 1351 passed 1 skipped，前端 528，走查 378/378；PR 和合并后 `main` 的 CI 通过；新上下文审查 7 条，修了 6 条；线上只读检查通过（页面和 `/api/health` 200，`/admin` 和不存在的学校 404，未登录 `/api/application-records` 401，logo 响应头 immutable，日志无错误，`mortyyjt.site` 200）。协调者看过路线图逐帧截图：标题 → 灰条 → 内容淡入，位置不跳。
- 当前镜像 `deploy-web:smooth-motion-4025a96`；回滚镜像 `deploy-{web,api,worker,beat}:pre-smooth-motion-4025a96`；备份 `~/db-backup-20261123-pre-smooth-motion.sql.gz`（632,659,167 字节，已校验）。删了 `pre-demo-interchanges`，现存 5 个：pre-task-files、pre-instant-nav、pre-data-cache、pre-reschedule、pre-smooth-motion。
- 没验证：生产登录态；真机和其他浏览器（Safari）；数字是单次测量；impeccable 的 motion-reviewer 没跑。
- 待 MortyYJT：40% 起步和 180 ms 的手感；100 ms 的占位门槛；筛选时旧结果退到 50%；停靠栏开合仍逐帧改 margin（4 倍降速下不掉帧）。
- 留下没改的：「我的」材料表占位按 3 行画，文件多时下面的块下移（0.04）；学校库筛到更少结果时分页条上移；第一次进学校库校徽仍是懒加载。
- 坑：新占位要带 `.sk`、`.sk-late` 或 `.skeleton` 类才进统一计时；React 提交同一帧设置的 CSS 过渡不会启动，要淡入或滑动用 Web Animations；走查检查 `document.getAnimations()` 要排除开发徽标；ssh 里后台任务用 `ssh -f`。

## 从学校库一步加入「我的申请」（PR #121，已上线 2026-11-23 19:37）

- [PR #121](https://github.com/MortyYJT/LeapAshore/pull/121) 合并提交 `5bccac5`（本地一个提交，CI 通过后快进推到 `main`）。重建了 web、api、worker、beat（切换约 19 秒），没有迁移，alembic 仍是 `b3d8f1a6c2e4`。决定见 `note/decisions.md` 2026-11-23「从学校库一步加入「我的申请」」，点击次数见 `docs/measurements.md`「One-step add to 我的申请」。
- 原因：学校库项目只能走选校组合草稿变成申请：项目页「加入选校组合」（背景不全先「加入，自选档位」再选档）→「去确认组合」→「确认 N 个项目」，项目页 3–4 次点击、两次换页，学校页多 1 次，学校库列表多 2 次，加完没有通往这条申请的链接。
- 现在：`POST /api/application-records/catalog`（`{programId, tier?, needsReview?}`）写这个项目的组合行，按项目幂等（已有就 200 返回现有记录、什么都不写，新建 201），先锁申请人行、`UNIQUE (client_id, program_id)` 兜底。截止日期仍从学校库读（最早未过的、带来源、「学校库采集 · 请复核」），没有就「截止日期待确认」。档位按分档规则；「不满足」存「冲」、背景不全或没有可比要求存「稳」，都标「未经系统分档」。
- 界面（`web/components/shell/AddProgram.tsx`，提供者在 `layout.tsx`，提示框在 `Shell.tsx`）：学校页项目表最后一列「加入申请 / 已加入」，项目页标题行「加入我的申请 / 已加入我的申请」（原来面板里的组合草稿按钮去掉了）。按下立即显示已加入，外壳的申请列表（侧栏、总览、线路图）同时多一条，失败撤回并给「重试」。提示框写项目名和截止日期来源，「去看看」到 `/applications?record=…` 滚到这条并标黄，本次新建的有「撤销」（按版本删）。未登录先弹登录，登录后自动加完。手机上可点高度 44 px，提示框在底栏上方。`/schools` 列表每行是学校，没放按钮（第 9 项再看）。
- 点击次数（以前 → 现在）：项目页 3–4 → 1；学校页 4–5 → 1；学校库列表 5–6 → 2；加完去看这条申请：没有链接 → 「去看看」1 次。
- 验证：`make verify` 后端 1358 passed 1 skipped，前端 536，走查 385/385；PR 和合并后 `main` 的 CI 通过；新上下文审查 10 条，修了 9 条；线上只读检查通过（页面和 `/api/health` 200，未登录 `/api/application-records` 和新接口 401，日志无错误，`mortyyjt.site` 200）。协调者看过学校页加入后的截图（行变「已加入」、侧栏多一条、提示框带撤销和去看看）。
- 当前镜像 `deploy-{web,api,worker,beat}:one-step-add-5bccac5`；回滚镜像 `deploy-{web,api,worker,beat}:pre-one-step-add-5bccac5`（标回 latest 后 `up -d --no-deps --no-build web api worker beat`，不用动数据库）；备份 `~/db-backup-20261123-pre-one-step-add.sql.gz`（632,659,171 字节，已校验）。删了 `pre-task-files`，现存 5 个：pre-instant-nav、pre-data-cache、pre-reschedule、pre-smooth-motion、pre-one-step-add。
- 没验证：生产登录状态下的加入；真机和其他浏览器；键盘焦点只按代码推理；没有并发测试。
- 待 MortyYJT：多轮项目的截止日期沿用「最早未过的、请复核」（没按「多轮留空」做，改了会影响已有记录和提醒）；学校库列表不放按钮；「不满足」存冲、背景不全存稳且都标未经系统分档；提示框 8 秒；侧栏同一所学校的两个申请分不出来。
- 坑：SSH 间隔 30–45 秒时被断过两次，75 秒可以；pg_dump 结尾 dump complete 后面还有 `\unrestrict` 行，用 `tail -8`；worker 重启有 Celery 以 root 运行的 SecurityWarning，不是错误；本机多了 3 个 `shots-task7-…@example.com` 账号。

## 配色换成 Codex 桌面版（PR #122，已上线 2026-11-23 21:10；README 截图 PR #123，纯文档）

- [PR #122](https://github.com/MortyYJT/LeapAshore/pull/122) 合并提交 `b98cbc9`，[PR #123](https://github.com/MortyYJT/LeapAshore/pull/123) 合并提交 `d9b685d`（都是本地一个提交，CI 通过后快进推到 `main`）。只重建了 web（切换约 0.57 秒），没有迁移，alembic 仍是 `b3d8f1a6c2e4`。决定见 `note/decisions.md` 2026-11-23「配色换成 Codex 桌面版的浅色和深色」，数字见 `docs/measurements.md`「Codex palette」。
- 原因：MortyYJT 要求去掉蓝白（深蓝侧栏 + 白底），照搬 Codex 桌面版的浅色和深色，从真实应用里取色。
- 取色：Codex 窗口只显示启动图，改从 `app.asar` 里取。语义颜色由它的主题代码（`qBrZ`）现算，按桌面版默认值原样跑一遍，再把样式表装进无头 Chromium，根元素带应用自己的属性，读 `getComputedStyle`。`globals.css` 每个令牌旁边写着对应的 Codex 变量。三处因对比度不够没照搬原值（tertiary 文字、浅色 `--urgent`、深色 `--warn`），原因写在 decisions。
- 现在：侧栏 #f6f6f6 / #141414，内容区 #fff / #181818，正文 #1a1c1f / #dfdfdf，焦点环是 Codex 蓝，选中文字用 Codex 选区色。边框、悬停、选中都用 Codex 的半透明值。手机顶栏和 `theme-color` 都是侧栏色。iOS 主屏版状态栏后面固定垫 #141414。提醒色分三级：黄色表示「不一样/刚改过」，橙色表示「时间很紧」，红色表示两周内截止和错误。申请线 8 色取自 Codex 色阶和强调色，对两种底色都至少 3:1、代号至少 4.5:1，由 `web/lib/line-colours.test.ts` 守着；色盲下的最小色差都比旧色板大。主屏图标和 maskable 图标改为浅灰底、正文色标志。
- README：总览、顾问栏（问题放进输入框，没发送）、路线图、材料、手机总览，2026-11-23 从线上未登录演示重截，截完看过。数字没动。
- 验证：`make verify` 后端 1358 passed 1 skipped，前端 543，走查 385/385；两个 PR 和合并后 `main` 的 CI 都通过；新上下文审查 3 条（iOS 状态栏字看不见、路线图标签底板半透明、选中行剩余天数对比度），全部修了；线上只读检查通过（线上 CSS `--rail` 为 #f6f6f6 / #141414）。本机前后对比截图（桌面和手机，浅色深色）都看过。
- 当前镜像 `deploy-web:codex-palette-b98cbc9`；回滚镜像 `deploy-{web,api,worker,beat}:pre-codex-palette-5bccac5`；备份 `~/db-backup-20261123-pre-codex-palette.sql.gz`（632,659,071 字节，已校验）。删了 `pre-instant-nav`，现存 5 个：pre-data-cache、pre-reschedule、pre-smooth-motion、pre-one-step-add、pre-codex-palette。
- 没验证：生产登录态；真机（尤其 iOS 主屏版状态栏）；其他浏览器；深色材料页只在线上演示里看过。
- 待 MortyYJT：输入框边框照 Codex 约 1.3:1，比以前淡、不到 3:1；黄、橙分开是否合适；主屏图标改成浅底；透明图标保留 #6c80a1；深色下已提交的线 #414141 很暗；侧栏选中行里线色圆点对选中底色不到 3:1（靠代号区分）。
- 坑：Codex 颜色要用它自己的主题代码算，直接 grep CSS 会得到错误的值；新加的底色如果要遮住后面的线必须不透明（`--sunken`、`--hover`、`--selected`、`--line` 都是半透明的）；`public/sw.js` 离线页有自己的内联令牌，改色要一起改。

## 按申请人路径走查后的五处修正（PR #124，已上线 2026-11-23 22:52）

- [PR #124](https://github.com/MortyYJT/LeapAshore/pull/124) 合并提交 `6e8ab05`（本地压成一个提交，CI 通过后快进推到 `main`）。只重建了 web（切换约 0.56 秒），没有迁移，alembic 仍是 `b3d8f1a6c2e4`。决定见 `note/decisions.md` 2026-11-23「按申请人的路径走一遍后改的五处」，点击次数见 `docs/measurements.md`「Applicant walk-through fixes」。
- 做法：本机新账号先完整走一遍（注册、手动加申请、学校库加入、改日期和状态、勾路线图、勾材料、顾问、提醒、手机，深浅色），先记再改。
- 路线图：没有过期阶段时，只要申请前还有没做完的阶段原计划结束在最早截止日期之后，也从今天起重排到截止日期前，排不下照样「时间很紧」；提前做完、原计划还没结束的段画到今天为止。修掉了 #119 留下的「勾掉最后一个过期步骤后时间很紧消失」。
- 学校库：搜索两个字以上时，下面列出项目名里有这个词的项目（按 QS 顺序，每行带学校和「加入申请」，地区和 QS 筛选生效）。从 `GET /api/programs?q=` 读，最多 10 页 1,000 个；只因校名匹配被带出的项目不算。搜「Data Science」以前是 0 所，现在搜一次加点一下就加入。线上服务器整页：Data Science 332 ms、Technology 1,022 ms（各测一次）。
- 同校多申请：侧栏「我的申请」、总览「接下来」在校名下加一行项目名（有轮次带轮次），总览标题句和「时间很紧」也带项目名；只有同校出现两次以上时才这样（`lib/overview.ts` 的 `shared`、`whoOf`、`programOf`）。
- 「我的申请」卡片上的状态改成下拉框，选了就保存，只发状态和版本号（3 次点击 → 1）。路线图上直接选入学时间，只保存入学时间（5 步两次换页 → 1）。
- 验证：`make verify` 后端 1358 passed 1 skipped，前端 550，走查 390/390；PR 和 CI 三项通过；新上下文审查 4 条全修；线上只读检查通过（页面和 `/api/health` 200，未登录 `/api/application-records` 401，日志无错误，`mortyyjt.site` 200，线上未登录搜项目列出结果）。
- 当前镜像 `deploy-web:applicant-walk-6e8ab05`；回滚镜像 `deploy-{web,api,worker,beat}:pre-applicant-walk-b98cbc9`；备份 `~/db-backup-20261123-pre-applicant-walk.sql.gz`（632,659,081 字节，已校验）。删了 `pre-data-cache`，现存 5 个：pre-reschedule、pre-smooth-motion、pre-one-step-add、pre-codex-palette、pre-applicant-walk。
- 没验证：顾问的真实回答和写入（本机没有模型，只看到「顾问模型尚未配置」）；学校库材料的勾选（本机没有提取过的项目）；生产登录态；真机和其他浏览器。
- 待 MortyYJT：项目搜索的两个字门槛和 1,000 上限；同校时侧栏行变高；状态下拉直接保存不确认。建议未做：手动添加不查学校库；路线图勾选清单在图下（手机约 2,600 px）；时间很紧时五段各挂一个标签；「更新材料」不定位到申请；提醒入口只在设置里；手机底栏没有材料；筛选栏在顾问栏打开时折行。
- 坑：本机多了 3 个 `walk-task9-…@example.com` 账号；`pgrep -f pg_dump` 会匹配 ssh 自己的命令行，看备份是否完成要看文件结尾；SSH 间隔 75 秒仍被断过两次，90–100 秒可以；`IntakePicker` 的报错要留在页面上显示，它在没有入学时间和有入学时间时位置不同。

## 深浅色只在设置里选（PR #125，已上线 2026-11-24 00:01）

- [PR #125](https://github.com/MortyYJT/LeapAshore/pull/125) 合并提交 `f373ad9`（本地压成一个提交，CI 通过后快进推到 `main`）。只重建了 web（切换约 0.57 秒），没有迁移，alembic 仍是 `b3d8f1a6c2e4`。决定见 `note/decisions.md` 2026-11-23「深浅色只在「设置 → 外观」里选」。
- 原因：MortyYJT 说折叠侧栏后深浅色按钮有问题，要求放进设置、默认跟随系统。复现：折叠后侧栏 64 px，但底部那一格被透明的「已同步…」和用户名撑到 87 px，◐ 落在 x 36–76，压在侧栏边线上，同步按钮的悬停底色也伸出侧栏 23 px。
- 现在：侧栏（展开、折叠）和手机顶栏都没有深浅色按钮；只在「设置 → 外观 → 显示模式」选「跟随系统 / 浅色 / 深色」（本来就有，默认跟随系统），说明改为「跟随系统时，电脑或手机换深浅色，这里一起换。」。未登录也能从头像菜单进设置。折叠侧栏底部那一格限定为侧栏宽度，同步图标和头像居中；手机顶栏最后一个是头像，菜单右边离屏幕 8 px。存储没变，以前选过浅色或深色的照旧，其他都跟随系统；系统切换时不刷新就跟着换，`theme-color` 一起换。判断在 `web/lib/pwa.ts`（`appearanceMode`、`resolveAppearance`、首次绘制前脚本 `THEME_SCRIPT`），`lib/pwa.test.ts` 直接运行这段脚本对照，并检查离线页的判断与它一致。
- 验证：`make verify` 后端 1358 passed 1 skipped，前端 553，走查 397/397；CI 三项通过；新上下文审查 3 条（低）全修；线上只读检查通过（8 个页面和 `/api/health` 200，未登录 `/api/application-records` 401，`mortyyjt.site` 200，日志无错误，线上折叠侧栏底部控件都在 64 px 内，系统切深色后页面不刷新变深、`theme-color` #141414）。前后截图和线上截图都看过。
- 当前镜像 `deploy-web:theme-settings-f373ad9`；回滚镜像 `deploy-{web,api,worker,beat}:pre-theme-settings-6e8ab05`；备份 `~/db-backup-20261123-pre-theme-settings.sql.gz`（632,661,484 字节，已校验）。删了 `pre-reschedule`，现存 5 个：pre-smooth-motion、pre-one-step-add、pre-codex-palette、pre-applicant-walk、pre-theme-settings。
- 没验证：生产登录态；真机和其他浏览器；账号偏好与全局键在登录、退出之间的切换（沿用旧逻辑）。
- 待 MortyYJT：外观说明的措辞；「恢复默认外观」现在只等于选跟随系统，要不要留。
- 坑：SSH 间隔 95 秒仍被断过三次，160 秒可以；截图要藏掉开发徽标（`nextjs-portal`），它正好盖在侧栏左下角；侧栏宽度有约 220 ms 动画，测量要等它收窄。

## 顾问对话的三层记忆（PR #126，已上线 2026-11-24 01:48）

- [PR #126](https://github.com/MortyYJT/LeapAshore/pull/126) 合并提交 `c5f5f03`（本地压成一个提交，CI 通过后快进推到 `main`）。只重建了 api（`up -d` 约 10.6 秒）；worker、beat 不导入改动的模块，没重建。没有迁移，alembic 仍是 `b3d8f1a6c2e4`。决定见 `note/decisions.md` 2026-11-24「顾问对话的三层记忆」，数字见 `docs/measurements.md`「Advisor memory tiers」。
- 原因：MortyYJT 要求对话分三层记：远的压缩，中间的留用户原话和顾问回答的前几句，近的完整保留。以前每一步都把整段对话发给模型，40 轮的「管理申请」对话每步约 4.7 万 token（cl100k）。
- 现在（`api/app/agent/memory.py`，每步从存档现算，存档和页面不变）：近层 = 当前轮和上一轮整轮保留，再加 3,000 估算 token 以内的完整轮；中层 = 1,500 以内，申请者原话，顾问回答前两句（最多 160 字），只读工具去掉，改动各留一行结果；远层进系统提示词 = 模型摘要 + 没覆盖的轮按句压缩 + 代码生成的改动台账（写入的和没回应的提议全部保留）。只在轮与轮之间切，工具调用不和回复分开。摘要用这一轮同一个模型，没覆盖的远层超过 1,200 才调用，和意图分类并行，不进流，存在图状态里（`memory_summary`、`memory_turns`、`memory_failed_at`），只增量合并；失败或超时（30 秒）时保留旧摘要、按句显示、隔 3 轮再试，在途调用不取消（照常计费）。意图分类改读中层和近层的短形式（400 以内）。
- 数字（三段 40 轮代表性对话，cl100k，`python -m evals.memory_tiers`，不调用模型）：每步最大 9,793 → 5,579、47,235 → 7,775、15,603 → 5,793。
- 验证：`make verify` 后端 1394 passed 1 skipped（最后一处修改后重跑 1395），前端 553，走查 397/397；CI 三项通过；新上下文审查 5 条缺陷加 2 个弱测试，全修；线上只读检查通过（页面和 `/api/health` 200，`/api/advisor/status` configured，未登录 `/api/application-records` 401，`mortyyjt.site` 200，新镜像能导入 `app.agent.memory`，切换后 20 分钟 api 日志无错误，alembic head）。
- 当前镜像 `deploy-api:memory-tiers-c5f5f03`（web、worker、beat 不变）；回滚镜像 `deploy-{web,api,worker,beat}:pre-memory-tiers-f373ad9`（标回 latest 后 `up -d --no-deps --no-build api`，不用动数据库）；备份 `~/db-backup-20261124-pre-memory-tiers.sql.gz`（632,662,525 字节，已校验）。删了 `pre-smooth-motion`，现存 5 个：pre-one-step-add、pre-codex-palette、pre-applicant-walk、pre-theme-settings、pre-memory-tiers。
- 没验证：生产上顾问的真实一轮（只能未登录只读）；真实模型写的摘要质量、长度和延迟；真实对话上的效果；模型自己的分词器。
- 待 MortyYJT：各个预算数字；中层留两句、160 字；触发摘要的那一轮最多多等 30 秒；用申请者自己的密钥时摘要也花他的钱。
- 坑：SSH 间隔 160、240、300 秒都被断过，600 秒才连上；生产常有扫描器的 404 请求，会触发「5 分钟内有请求就中止」，等几分钟重试；本机两组 pytest 不要并行（会话清理会删别人的线程）。

## 生产运维

- **登录模式已开启（2026-11-19 23:19）。** MortyYJT 提供了 QQ 邮箱的 SMTP 授权码，服务器 `deploy/.env` 已写入 `AUTH_ENABLED=true`、`MAIL_BACKEND=smtp`、`SMTP_HOST=smtp.qq.com` 等七项（改前备份 `deploy/.env.bak-mail-20261119231428`）。只重建了 api 容器；worker 和 beat 仍是旧环境变量，下次常规部署时一起重建。发布前数据库备份为 `~/db-backup-20261119-pre-signin.sql.gz`（已校验完整）。启动日志无配置报错，`/api/health` 200，`/api/auth/me` 返回 `authEnabled: true`。**待 MortyYJT 用自己的邮箱登录一次确认能收到验证码**；发信失败会在 api 日志里显示 `login code mail to … failed`。回滚：从 `.env` 删掉 `AUTH_ENABLED=true` 后重建 api。`TASKS.md` 里「账号与登录」一条的「登录模式未开」尚未改。

- 当前 Web 镜像标签为 `deploy-web:motion-241f249`，由 Compose 以 `deploy-web:latest` 运行。回滚镜像为 `deploy-web:pre-motion-241f249`。本轮只重建并替换 Web 容器，数据库、Redis、API、worker、beat 和 Caddy 保持运行。
- 发布前数据库备份为 `~/db-backup-motion-D0594z.dump`，Web 源码备份为 `~/web-source-pre-motion-241f249.tar.gz`。已核对当前镜像、回滚标签和备份文件存在。回滚时将旧镜像重新标记为 `deploy-web:latest`，在生产 `deploy/` 下执行 `sudo docker compose -f compose.prod.yaml up -d --no-deps --no-build web`，再验证线上页面。
- 上一轮 [PR #91](https://github.com/MortyYJT/LeapAshore/pull/91) 上线了申请管理，生产 Alembic 版本为 `d1a2b3c4d5e6`，新增表为 `application_plans`。回滚 Web 无需数据库迁移。早一轮的服务镜像和备份记录见 `3e77448` 版 handoff。
- 运维流程见 [部署文档](../docs/deploy.md)。本地截图走查依赖 Docker 中的 PostgreSQL 和 Redis，验证码由本地邮件日志提供。避免将会重置定义表的 pytest 与浏览器走查并行运行。

## 当前产品与后续方向

- 「我的申请」已支持手动添加项目、选定轮次、日期和来源、显式自查、申请状态、材料自查及准备备注，现有选校组合会自动出现在列表中。首页按截止日期显示活跃申请，未知日期单列，并展示路线图准备进度。
- 工作台保留可折叠侧栏和移动端抽屉。快捷搜索为 Cmd/Ctrl K。主题入口位于「设置 → 外观」。
- 产品继续定位为硕士申请个人管理工具。线上使用反馈优先用于调整总览的截止日期和待办排序，之后再评估提醒。自动多轮安排、自动提交和材料完整性判断尚未实现，学校库扩充和 AI 新功能优先级较低。
