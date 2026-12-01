# LeapAshore 任务清单

## 当前产品迭代（2026-11-18）

- [x] **侧栏与头像菜单** — PR #89；移除顶栏，加入持久化折叠、真实学校搜索和头像内主题控制。
- [x] **Neutral 工作台上线** — PR #88；完整验证通过，只替换前端。
- [ ] **我的申请 + 截止日期管理** — 先核实现有申请数据模型并写 OpenSpec，保留选校与申请管理之间的衔接；支持项目/轮次、手动添加、日期和来源核查、状态及材料管理。
- [x] **以截止日期驱动总览** — PR #95；每个申请在同一条从今天开始的时间轴上画成一条线，未知日期、已过日期和未核对的日期各有画法。[详情](docs/measurements.md#line-map-interface-tokens-shell-and-overview-pr-95)
- [x] **申请提醒**（[PRD-multi-device](docs/product/PRD-multi-device.md) 3.4）— PR #99；登录账号在截止前 14、7、3、1 天收到邮件（可改可关），每条提醒由数据库保证只发一次，一天一封，带免登录退订链接。[详情](docs/measurements.md)。
- [x] **可安装应用**（[PRD-multi-device](docs/product/PRD-multi-device.md) 3.2）— PR #100；清单、图标、独立窗口、设置和头像菜单里的安装入口（iOS 给出添加到主屏幕的步骤），连不上服务器时显示说明页，不做离线。同一个 PR 把邮件正文的退订链接改成先确认，并改正隐私页的发信方。[详情](docs/measurements.md#installable-app-pr-100)
- [x] **自己的模型密钥**（[PRD-multi-device](docs/product/PRD-multi-device.md) 3.5）— PR #102；申请者在「设置 → 模型密钥」填自己的 DeepSeek 或硅基流动密钥，只存在浏览器里，随顾问请求放在 `Authorization` 头里发到服务器，服务器在内存里用完即弃；这类请求不占每日额度，保留频率窗口。
- [x] **线路图界面第一步：设计系统、外壳、总览** — PR #95；换成已确认原型的设计变量和深色侧栏，手机改为顶栏加底部标签，其余页面只做变量适配。[详情](docs/measurements.md#line-map-interface-tokens-shell-and-overview-pr-95)
- [x] **线路图界面第二步：顾问停靠栏** — PR #96；顾问停在工作区右侧，一轮画成一条线上的各个站，来源卡片、写入前确认、停止；接口新增步骤事件和停止。[详情](docs/measurements.md#advisor-dock-step-events-and-the-run-interface-pr-96)
- [x] **未登录的总览画演示** — PR #97；用学校库里的真实项目和日期画一份只读演示并标明，会写入的操作引到登录；顾问输入区写明提问需要登录。只改前端。[决定](note/decisions.md)
- [x] **顾问管理申请的工具**（[PRD-multi-device](docs/product/PRD-multi-device.md) 3.6）— PR #98；先提议、确认后才写入，日期只能来自学校库或申请者原话。PR #106 实跑了工具选择评估（103 题，模型编写、没有人工复核）：第一次工具选对 61/103，写入类的题模型先用文字问「确认吗」而不出确认卡片；改了提示词和工具说明后在同一批题上 102/103，**这不是留出集上的数字**，各跑一次。[详情](docs/measurements.md#tool-choice-evaluation-two-live-runs-and-the-prompt-change-between-them-pr-106)
- [ ] **材料归并**（[PRD-multi-device](docs/product/PRD-multi-device.md) 3.7）— PR #103 做了数据、逐项勾选、顾问勾选和提取工具：学校库能存每个项目官网要求的材料（类型、份数、原文、出处），「材料就绪」一个勾改成逐项勾选加自己的清单，顾问只能勾清单里已有的项。材料线路图在 PR #104。PR #105 提取了演示名单的 11 个项目（41 条，其中 4 个项目的页面没有列材料），和另一个模型的标注逐条对过；**这只是一次流程试跑，不是学校库的提取质量数字**。PR #107 从有存页、还没提取的 7,540 个项目里随机抽 30 个再提取、再盲标：**30 个项目页里，提取方只在 12 个（40%）上找到任何材料（标注方 13 个）**；按（项目, 类型）计 33 对标注、31 对提取、30 对一致（精确率 30/31，召回 30/33），样本小、标注是同族模型做的，量的是「项目页上写了什么」，不是项目实际要交什么；另从帝国理工链接出去的申请页补了一条推荐人要求。其余项目还没提取。提取由 Claude 子代理读快照完成，标注也是模型做的、没有人工复核，忠实度判官没有覆盖新字段。[试跑](docs/measurements.md#first-material-extraction-the-11-demo-programs-pr-105) · [抽样](docs/measurements.md#random-sample-extraction-30-programs-and-one-entry-from-a-linked-page-pr-107)
- [x] **材料线路图** — PR #104；`/materials` 按原型画成线路图：通用材料是换乘站，各项目不同的材料各自停站，每条要求带官网原句和出处，没提取的项目是虚线加自己的清单。PR #105 提取了 11 个项目的材料（导入生产是合并后的一步，结果见 `note/handoff.md`），其余仍是「还没提取」；读过但页面没列材料的项目画成虚线并写明「页面没列材料」。[详情](docs/measurements.md#materials-line-map-pr-104)
- [x] **申请路线图改成线路图** — PR #108；准备过程画成一条墨色的线，阶段是线上的一段、任务是站，各项目的截止日期是各自颜色的线停在同一条时间轴上，手机上竖着画；没有入学时间时不画日期。同一个 PR 放宽了材料图的换乘站规则：每个已提取的项目都要的材料就是换乘站，要求特别的线在站上标黄。[详情](docs/measurements.md#the-roadmap-as-a-line-map-a-material-every-program-asks-for-is-an-interchange-pr-108)
- [ ] **线路图界面后续** — 其余页面的完整重做（我的申请、分档、选校组合、我的、学校库和项目页、隐私、退订、管理页）。
- [x] **多设备：同步冲突处理**（[PRD-multi-device](docs/product/PRD-multi-device.md) 3.3）— PR #94；两台设备同时改同一条记录只接受一个，另一个收到 409 和服务器上的内容；重试的创建不产生第二条。[详情](docs/measurements.md#sync-conflict-handling-pr-94)


> **执行规则**
> - 按顺序做：P0 → P1 → P2，上层没做完不开始下层；只卡在 MortyYJT 本人操作上的部分不算没做完。每做完一条就把 `[ ]` 改成 `[x]`，条目只留一行：任务名、PR 号、一个关键结果，后面链接到 `docs/measurements.md` 对应一节；测量结果、命令和注释（选了什么、为什么、什么没做或没验证）写进那一节（英文）。
> - 流程按 `CLAUDE.md`：大改动先写 OpenSpec；逻辑先 TDD；`make verify`；新上下文审查；CI 通过后合并。每条任务一个分支、一个 PR。
> - 已授权：AI 合并 PR；合并后 AI 部署（部署前备份生产库，部署后做线上只读检查，出问题就回滚；部署方式见 `docs/deploy.md`）。
> - 已批准：新依赖（celery、redis、langgraph-checkpoint-postgres、pgvector）；Alembic 改表（只加不删）；数据库镜像换成 `pgvector/pgvector:pg16`；compose 新增 redis、celery worker、celery beat；评估集里不调模型的部分进 CI。
> - **不要问 MortyYJT。** 所有选择（包括清单没写到的设计选择）都由 AI 自己决定，写进 `docs/measurements.md` 对应一节，并记进 `note/decisions.md`，标「Claude 自主（待 MortyYJT 复核）」。这是 MortyYJT 2026-10-30 的明确授权，执行本清单期间覆盖 `CLAUDE.md` 的「Ask the user first」。MortyYJT 回来看到不对会再改。
> - **卡住就跳过，不要停下来等。** 只有 MortyYJT 本人能做的（开账号、填密钥、加 DNS、提供 key），先做完其余部分，在 `docs/measurements.md` 对应一节写明卡在哪，继续往下做；`note/handoff.md` 里也写一份。
> - 学校范围（2026-10-29 定）：美国、英国、澳大利亚、加拿大、新西兰、中国香港、中国澳门、新加坡、韩国、马来西亚，欧洲 16 国（德、荷、瑞士、法、比、瑞典、意、西、爱尔兰、丹麦、挪威、奥地利、芬兰、葡萄牙、捷克、波兰），中东 3 国（阿联酋、沙特、卡塔尔），共 287 所。

## P0：最先修

- [x] **修复个人网站 mortyyjt.site** — PR #28。`mortyyjt.site` 200、`www` 301。[详情](docs/measurements.md#fix-the-personal-site-mortyyjtsite-pr-28)
- [x] **按新范围收缩学校库** — PR #34。346 → 287 所，生产范围外项目 0。[详情](docs/measurements.md#shrink-the-school-list-to-the-new-scope-pr-34)
- [x] **账号与登录（邮箱 + 验证码），砍掉背景测评** — PR #36（生产登录模式 2026-11-19 开启，验证码经 QQ 邮箱 SMTP 发出）。并发首次登录只建 1 个账号，猜码第 5 次起作废。[详情](docs/measurements.md#accounts-and-sign-in-email--code-background-assessment-removed-pr-36)
- [x] **修顾问检索：先测基线，再改** — PR #38。报数组 Recall@4 0.10 → 0.889，误拦 0.60 → 0。[详情](docs/measurements.md#fix-advisor-retrieval-baseline-first-then-change-pr-38)
- [x] **顾问接口限流与额度** — PR #40、#44。限流检查 p99 5.61 ms（50 并发），伪造转发头无效。[详情](docs/measurements.md#advisor-rate-limits-and-quotas-pr-40-follow-up-pr-44)
- [x] **抽取写成代码**（`app/collect/extract.py`）— PR #42（离线工具）。10 校 95 页拒收率 10.3%。[详情](docs/measurements.md#extraction-as-code-appcollectextractpy-pr-42-offline-tool)
- [x] **仓库清理** — PR #43。移植说法 0 处，加 MIT LICENSE。[详情](docs/measurements.md#repository-clean-up-pr-43-docs-and-comments-only)
- [x] **跑 `make verify` + 查生产库** — PR #46。口径统一后「有要求」4,383 → 4,815，生产和采集文件逐项一致。[详情](docs/measurements.md#unify-the-requirement-count-and-check-production-pr-46)

## P1：核心升级（按顺序做）

- [x] **截止日期和学术要求入库** — PR #48。3,986 条截止日期、4,831 个学术要求入库，重导 0 写入。[详情](docs/measurements.md#deadlines-and-academic-requirements-pr-48)
- [x] **采集队列 + 变更检测** — PR #50、#51、#52、#54。补采 3,628 页，模型费 36.37 元；生产「有要求」7,545（P1 第六条重导后为 7,374）。[详情](docs/measurements.md#collection-queue-and-change-detection-pr-50-queue-code-pr-51-data-pr-52-review-pr-54-second-round)
- [x] **对话持久化** — PR #56。等待确认时 `kill -9` 重启后确认，只写一次。[详情](docs/measurements.md#conversation-persistence-pr-56)
- [x] **混合检索** — PR #58（全文 + 管线；向量部分 10-31 拿到 key 后在 PR #85 实测）。报数组 Recall@4 0.8958 → 0.9583（只用全文）。[详情](docs/measurements.md#hybrid-retrieval-pr-58-vector-part-waiting-for-the-owners-siliconflow-key)
- [x] **快照 RAG** — PR #60。引文核对通过率 82/82，不可答 6/6 拒答。[详情](docs/measurements.md#snapshot-rag-pr-60)
- [x] **概括忠实度校验** — PR #62。字段越界检出 81.5%，误伤 6.8%；**125 个项目和中国学生要求 2,278 条等 DeepSeek 充值后补判**。[详情](docs/measurements.md#summary-faithfulness-check-pr-62)
- [x] **忠实度评估扩样**（490 个字段，Claude 盲标、不人工复核）— PR #83。检出 103/147（70.1%），误伤 27/343（7.9%），精确率 103/130。[详情](docs/measurements.md#summary-faithfulness-evaluation-second-set-pr-83)

## P2：有余力再做

- [x] **知识缺口审核队列** — PR #67（另：PR #65 模型不可用时的降级）。记录一次拒答 p99 2.23 ms。[详情](docs/measurements.md#knowledge-gap-review-queue-pr-67-also-pr-65-degrading-when-the-model-is-unavailable)
- [x] **可观测性**（#110）：本地每轮运行记录（不含内容）、管理页「运行状况」、告警邮件、请求 id、外部探活；Langfuse Cloud 已接好，没有 key 时关闭，key 到了填进服务器 `deploy/.env` 即开（PR 待填）。
  - 注：没有 key，按清单跳过；需要 MortyYJT 提供 Langfuse Cloud key 后再做（10-30 查过：本机和生产 `deploy/.env` 都没有 Langfuse 的 key）。
- [x] **人工核验入口** — PR #69。数据库触发器 + 静态扫描保证只有管理员确认能写 `verified_at`。[详情](docs/measurements.md#manual-verification-entry-pr-69)
- [x] **顾问检索评估 v2：分级标注 + nDCG/MRR**（MortyYJT 10-31 加，为开向量后的四路对比做准备）— PR #84。369 题，报数组 253 道要求题：全文 nDCG@4 0.524、MRR 0.519，规则 0.446、0.394，误放 0/26；标注由 Claude 写、不做人工复核。[详情](docs/measurements.md#advisor-retrieval-evaluation-v2-graded-set-and-rank-aware-metrics-pr-84)
- [x] **向量 / 混合检索实测 + 选 K**（10-31 拿到硅基流动 key 后）— PR #85。报数组 nDCG@4 全文 0.524 → 混合 0.736、MRR 0.519 → 0.768，误放 0/26，回退 0/253；调参组扫 K，K 保持 4；段落检索金句 21 → 23/32；生产 13.2 万块已回填。[详情](docs/measurements.md#vector-and-hybrid-retrieval-on-the-v2-set-and-choosing-k-pr-85)
- [ ] **界面收尾**：做完 `ledger-redesign` 剩下的 6 项（4.4、5.12、7.1、7.2、7.3、7.5）。

## 不做

- Kafka、RabbitMQ、Milvus、Elasticsearch、本地 embedding 模型、微服务、K8s、微调、多 agent。
