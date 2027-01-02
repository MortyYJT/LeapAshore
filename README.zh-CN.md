<div align="center">
  <img src="web/public/icons/icon-192.png" width="76" alt="">
  <h1>鱼跃彼岸 · LeapAshore</h1>
  <p><strong>在网页和 Mac 上管理硕士申请。</strong><br>
  对照学校要求选项目，在一张时间线上看截止日期，找出能一起准备的材料。</p>
  <p>
    <a href="https://leapashore.mortyyjt.site/overview"><strong>在线演示</strong></a> ·
    <a href="#本地运行">本地运行</a> ·
    <a href="docs/mac.md">Mac 指南</a> ·
    <a href="README.md">English</a>
  </p>
  <a href="https://github.com/MortyYJT/LeapAshore/actions/workflows/ci.yml"><img src="https://github.com/MortyYJT/LeapAshore/actions/workflows/ci.yml/badge.svg?branch=main" alt="主线检查"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-28775b" alt="MIT 许可证"></a>
</div>

<a href="https://leapashore.mortyyjt.site/overview">
  <picture>
    <source media="(max-width: 600px) and (prefers-color-scheme: dark)" srcset="docs/images/home-mobile-dark.png">
    <source media="(max-width: 600px)" srcset="docs/images/home-mobile.png">
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/home-dark.png">
    <img src="docs/images/home.png" width="100%" alt="格拉斯哥大学的截止倒计时和爱丁堡大学待确认的虚线日期。">
  </picture>
</a>

免登录即可浏览[学校库](https://leapashore.mortyyjt.site/schools)和演示申请。登录后可以保存自己的选校清单、向顾问提问，并在网页与 Mac 之间同步申请进度。

## 从一份申请开始

**哪一轮最先截止？** 在学校库里按学校或专业查项目，对照自己的背景查看已满足和待确认的要求。每条申请记录对应一个申请轮次，也可以手动添加项目。轮次、日期或来源变更后，需要重新核对。

**截止日期还没确认，去哪里查？** 打开[总览](https://leapashore.mortyyjt.site/overview)，在爱丁堡大学旁点「让顾问去查」。右侧会填好包含项目名称的问题，等你编辑、发送。顾问找到依据后，可以沿引用回到学校官网，核对适用的入学季。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/advisor-dark.png">
  <img src="docs/images/advisor.png" width="100%" alt="总览右侧的 AI 顾问已填入爱丁堡大学计算机硕士项目的截止日期问题，尚未发送。">
</picture>

**哪些材料可以一起准备？** 在[材料页](https://leapashore.mortyyjt.site/materials)，图中的四个项目都需要成绩单和语言成绩。沿着不同颜色的线往右看，就能找到各项目对简历、推荐信和个人陈述的不同要求。每个项目独立勾选，避免把一所学校的进度算到另一所。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/materials-dark.png">
  <img src="docs/images/materials.png" width="100%" alt="材料线路图中四个项目共用成绩单和语言成绩两站，随后分开显示各自的材料要求。">
</picture>

<details>
<summary><strong>查看申请路线图和手机界面</strong></summary>

[申请路线图](https://leapashore.mortyyjt.site/roadmap)把建议的准备时间和各项目的截止日期放在一起。手机上每个申请单独一行，方便查看倒计时和材料进度。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/roadmap-dark.png">
  <img src="docs/images/roadmap.png" width="100%" alt="准备阶段按时间依次排列，下方是各个申请项目的截止日期。">
</picture>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/home-mobile-dark.png">
  <img src="docs/images/home-mobile.png" width="320" alt="手机总览列出每个项目的剩余天数、状态和材料进度。">
</picture>

</details>

截图来自 2027 年 1 月 2 日的网页端未登录演示。项目来自学校库，申请状态和材料进度为示例。

## 数据和顾问

- [学校库](web/prototype-fixtures/overseas-institutions.json)覆盖 **29 个国家和地区的 287 所学校**。[采集文件](api/data/requirements/)中有 250 所学校的 9,035 条项目记录。数字按[此版本](https://github.com/MortyYJT/LeapAshore/tree/6a682825e65f80c99aa867b3cc592f1984f30608)统计，各项目的字段完整度不同。
- 未收录材料时，是否需要仍待核实。系统分别标注机器核对和人工核验。选校分档只反映背景与已公布要求的匹配程度，无法预测录取概率。
- 顾问更改选校或申请记录前会[等待确认](api/app/agent/confirm.py)。写入截止日期时必须能追溯到学校库或[申请人自己提供的日期](api/app/agent/stated.py)。
- 只有 Mac 端提供桌面操作。网页端能查看委派状态和简要结果。执行时，可见桌面画面会直接发送给所选视觉服务，请提前收起隐私内容。

## 本地运行

准备 Node.js 24、Python 3.12、[uv](https://docs.astral.sh/uv/)、Make 和带 Compose v2 的 Docker。启动 Docker 后执行以下命令，创建开发库并导入学校数据。

```bash
git clone https://github.com/MortyYJT/LeapAshore.git
cd LeapAshore
unset NODE_ENV NODE_DEBUG
make install
docker compose up -d --wait db redis
make migrate
make seed
(cd api && .venv/bin/python -m app.collect.importer)
make dev
```

打开 [localhost:3000](http://localhost:3000)。API 使用 8000 端口，本地登录验证码默认写入 `api/var/mail.log`。

- **启用顾问**　浏览学校和管理申请无需模型密钥。使用服务端对话时，在 `api/.env` 中填写 `CHAT_API_KEY` 及对应的 `CHAT_BASE_URL`、`CHAT_MODEL`，再重启 API。
- **构建 Mac 客户端**　在 macOS 14 或更高版本安装完整 Xcode 后运行 `make mac-build`。产物位于 `.build/mac/LeapAshore.app`，不会替换已安装的应用。详见 [Mac 指南](docs/mac.md)。
- **运行测试**　只做检查时，完成 `make install` 即可跳到[测试说明](README.md#checks)。检查会启动临时 PostgreSQL 和 Redis。浏览器走查前先在 `web/` 运行 `npx playwright install chromium`。

## 参与开发

网页端使用 Next.js 和 TypeScript，原生端使用 SwiftUI。两端共用 [FastAPI 服务](api/app/)、[业务规则](shared/Rules.ts)和账号数据。[LangGraph 顾问](api/app/agent/graph.py)负责检索、引用和申请操作。PostgreSQL 存储申请与对话检查点，Celery 和 Redis 负责后台任务。

提交问题时请注明客户端、复现步骤和预期行为，截图请使用示例数据。提交修复前请阅读[开发约定](AGENTS.md)，补充回归测试并运行相关检查。

[产品需求](docs/product/PRD.md) · [技术决策](note/decisions.md) · [测试与评测](docs/measurements.md) · [部署指南](docs/deploy.md) · [待办任务](TASKS.md)

## 许可证

代码采用 [MIT 许可证](LICENSE)。学校原文、标识和第三方数据沿用各自的授权条款，详见[数据来源与署名](README.md#data-and-coverage)。
