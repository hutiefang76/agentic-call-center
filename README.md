# Agentic 呼叫中心 · Agentic Call Center

Agentic 呼叫中心用于处理电商客服问询，支持商品问答、参数对比、订单状态和售后政策查询。问答页面显示知识库引用，执行轨迹记录本次回答调用过的工具。管理端可上传知识文档、查看入库状态和运行指标。

当前本地版为 **1.0.0**，由 `hutiefang` 维护。前端包为 `@hutiefang/agentic-call-center-web`，Python 业务包为 `agentic_call_center`。

## Windows 本地启动

先克隆项目并进入目录。

```powershell
git clone https://github.com/hutiefang76/agentic-call-center.git
cd agentic-call-center
```

Windows 启动脚本会复用可用的 `uv`、Python 3.12 和 Node.js 24 LTS。工具缺失时，脚本下载项目本地副本，`uv` 创建 `.venv` 并从 `requirements/base.lock` 安装后端依赖。启动网页时，也会从 `frontend/package-lock.json` 安装前端依赖。下载和工具缓存留在项目目录。

### 从 IntelliJ IDEA 或 PyCharm 启动

用 **File → Open** 打开克隆后的项目根目录。启用 **Shell Script** 插件后，在运行配置下拉框选择 **Start Lite Web** 并点击 **Run**。要关闭本次启动的前后端，运行 **Stop Local Web**。

### 从 VS Code 启动

打开项目根目录，从 **Terminal → Run Task** 选择 **Agentic Call Center: Start Lite Web**，关闭时选择 **Agentic Call Center: Stop**。调试命令行演示时，在 **Run and Debug** 选择 **Agentic Call Center: Debug Lite CLI**。

### Lite 网页模式

```powershell
.\start.ps1 -LiteWeb
```

也可通过 `start.bat -LiteWeb` 启动。两个入口都会按需准备依赖。首次启动会创建 SQLite 数据库并导入示例商品、售后资料。此模式使用 BM25 检索和模拟 LLM，无需 MySQL、GPU 或模型 API Key。

- 网页为 <http://127.0.0.1:5173>，API 文档为 <http://127.0.0.1:8000/docs>。
- 首次启动生成随机管理员密码，默认账号为 `admin`。打开 `.run/local/agentic-call-center-admin.txt` 查看初始凭据，登录后按页面提示修改密码。
- 可试问「星河 X5 智能手机多少钱？」。示例订单属于首次创建的管理员账号，管理员可试问「订单 ORD-20260905-0001 到哪了？」。
- `.\stop.ps1` 停止服务，运行日志位于 `.run/`。如端口已被占用，可用 `.\start.ps1 -LiteWeb -FrontendPort 15173 -BackendPort 18000`。

### Lite 命令行演示

```powershell
.\start.ps1 -Lite
```

命令行演示运行 6 个典型问答，用于快速检查路由、检索和工具行为。

### 选择依赖下载来源

只有工具或依赖缺失时才选择下载来源。Windows x64 上，`uv` 下载包约 16 MiB，Node.js 与 npm 约 36–40 MiB。Python 3.12 预计约 30–50 MiB，后端锁定依赖约 80–180 MiB，前端锁定依赖约 40–120 MiB。实际下载量随缓存而变，可选 AI 依赖与模型另计。

- `Auto` 为默认值。发现可用代理且有交互终端时，先显示预计下载量，再询问是否经代理访问官方源。选择否或直接回车会使用国内镜像直连。没有可用代理或处于非交互环境时，会直接使用国内镜像。
- `Mirror` 使用国内镜像直连。
- `Proxy` 使用代理访问官方源，需要可用的本机代理。指定此选项即确认走代理。
- `Official` 直连官方源，适用于 CI 等已明确选择下载来源的环境。

可用 `AGENTIC_DOWNLOAD_ROUTE` 设置启动时采用的策略。启动或单独准备时，也可显式传入 `-DownloadRoute`。

```powershell
.\deploy\windows\setup.ps1 -DownloadRoute Mirror
.\start.bat -LiteWeb -DownloadRoute Official
```

### 连接真实模型与数据库

将 `deploy/windows/.env.example` 复制为同目录的 `.env`，填写 MySQL 连接、`LLM_API_KEY`、`LLM_BASE_URL`、`LLM_MODEL` 与 `SECRET_KEY`。向量检索和重排的提供方也在同一文件中设置。使用本地模型或 Chroma 时，先准备基础环境，再安装可选 AI 依赖。

```powershell
.\deploy\windows\setup.ps1
. .\deploy\windows\toolchain.ps1
$uv = Get-LocalBootstrapTool -Name uv -RuntimePath (Join-Path $PWD '.run')
if (-not $uv) { $uv = (Get-Command uv.exe -ErrorAction Stop).Source }
& $uv pip install --python .\.venv\Scripts\python.exe -r requirements/ai.txt
.\start.ps1
```

默认账号为 `admin`，可在首次创建管理员前通过 `BOOTSTRAP_ADMIN_USERNAME` 配置。显式设置了 `BOOTSTRAP_ADMIN_PASSWORD` 时使用该值。开发模式中留空时，首次启动生成的凭据位于 `.run/agentic-call-center-admin.txt`。首次登录后按页面提示修改密码。

## Docker 启动

克隆项目后，将 `deploy/docker/.env.example` 复制为同目录的 `.env`，设置 `SECRET_KEY` 和 `BOOTSTRAP_ADMIN_PASSWORD`，然后在项目根目录执行。

```powershell
docker compose --env-file deploy/docker/.env -f deploy/docker/compose.yml up --build
```

默认网页端口为 8080。使用 MySQL 时，在 `up` 前再加 `-f deploy/docker/compose.mysql.yml`。首次登录使用 `admin`（或配置的账号）和 `.env` 中设置的初始密码，随后按页面提示修改密码。

## 项目目录

- `src/agentic_call_center/` 是 Python 导入包。HTTP 请求与响应模型位于 `api/schemas/`，数据库 ORM 模型位于 `db/models.py`。根目录的 `pyproject.toml` 和 `requirements/` 管理 Python 工具配置与依赖。
- `frontend/` 是独立的 Vite 子项目。页面源码在 `frontend/src/`，HTML 入口、`package.json` 和锁文件在该子项目根目录。
- `data/samples/` 存放随仓库分发的样例，`data/runtime/` 存放本机数据库、上传文件和模型缓存，由 Git 忽略。
- `tools/` 用于运行命令行演示、生成和导入样例、重建向量索引。`evaluation/` 用于检索实验和 Agent 评测，`tests/` 存放自动化测试。
- `deploy/windows/` 存放 Windows 本机启停脚本及其环境模板。根目录的 `start.bat`、`start.ps1`、`stop.ps1` 调用这些脚本。
- `deploy/docker/` 存放 Docker Compose、镜像构建、Nginx、容器启动脚本及其环境模板。
- `frontend/config/` 存放 Vite 配置。`docs/` 存放设计说明、历史测试和评测快照。

## 验证与资料

- 提交改动和发布版本的流程见 [贡献指南](CONTRIBUTING.md)。
- [GitHub Actions CI](.github/workflows/ci.yml) 检查后端、前端构建、Windows 启动和 Docker Compose，后端检查包含数据库迁移、Lite 演示和 Agent 评测。
- `migrations/` 存放数据库迁移。需要手动迁移时，在项目根目录使用项目 Python 环境运行 `python -m alembic -c migrations/alembic.ini upgrade head`。
- 本机开发、测试和前端构建命令见 [AGENTS.md](AGENTS.md)。
- [设计取舍](docs/设计取舍.md)说明意图路由、检索和工具调用设计。
- [历史评测快照](docs/10-Agent评测报告-v2.md)记录评测日期、配置和运行结果。

本项目按 [MIT 许可证](LICENSE) 提供。
