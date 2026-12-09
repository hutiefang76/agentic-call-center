# Agentic 呼叫中心 · Agentic Call Center

Agentic 呼叫中心用于处理电商客服问询，支持商品问答、参数对比、订单状态和售后政策查询。问答页面显示知识库引用，执行轨迹记录本次回答调用过的工具。管理端可上传知识文档、查看入库状态和运行指标。

当前本地版为 **1.0.0**，由 `hutiefang` 维护。前端包为 `@hutiefang/agentic-call-center-web`，Python 业务包为 `agentic_call_center`。

## Windows 本地启动

先克隆项目并进入目录。

```powershell
git clone https://github.com/hutiefang76/agentic-call-center.git
cd agentic-call-center
```

开发环境使用 Python 3.12、uv 和 Node.js 24 LTS。在项目根目录执行一次依赖安装。

```powershell
uv venv --python 3.12 .venv
uv pip sync --python .\.venv\Scripts\python.exe backend/requirements.lock
npm.cmd --prefix frontend ci
```

### Lite 网页模式

```powershell
.\start.ps1 -LiteWeb
```

也可通过 `start.bat -LiteWeb` 启动。首次启动会创建 SQLite 数据库并导入示例商品、售后资料。此模式使用 BM25 检索和模拟 LLM，无需 MySQL、GPU 或模型 API Key。

- 网页为 <http://127.0.0.1:5173>，API 文档为 <http://127.0.0.1:8000/docs>。
- 首次登录使用 `.run/lite-web-admin.txt` 中的账号和初始密码，并按页面提示修改密码。
- 可试问「星河 X5 智能手机多少钱？」。示例订单属于首次创建的管理员账号，管理员可试问「订单 ORD-20260905-0001 到哪了？」。
- `.\stop.ps1` 停止服务，运行日志位于 `.run/`。如端口已被占用，可用 `.\start.ps1 -LiteWeb -FrontendPort 15173 -BackendPort 18000`。

### Lite 命令行演示

```powershell
.\start.ps1 -Lite
```

命令行演示运行 6 个典型问答，用于快速检查路由、检索和工具行为。

### 连接真实模型与数据库

将 `config/env/.env.example` 复制为同目录的 `.env`，填写 MySQL 连接、`LLM_API_KEY`、`LLM_BASE_URL`、`LLM_MODEL` 与 `SECRET_KEY`。向量检索和重排的提供方也在同一文件中设置。使用本地模型或 Chroma 时，先按所需模式安装可选依赖。

```powershell
uv pip install --python .\.venv\Scripts\python.exe -r backend/requirements-ai.txt
.\start.ps1
```

将 `config/env/.env.docker.example` 复制为同目录的 `.env.docker`，设置签名密钥和管理员初始密码，然后在项目根目录执行：

```powershell
docker compose --env-file config/env/.env.docker -f config/docker/compose.yml up --build
```

默认网页端口为 8080。使用 MySQL 时，在 `up` 前再加 `-f config/docker/compose.mysql.yml`。

## 项目目录

- `backend/agentic_call_center/` 是 Python 业务包，数据库迁移和测试位于独立目录。
- `scripts/` 放置 Windows、Docker、Python 工具和实验脚本。根目录的启停文件调用这些脚本。
- `config/` 放置 Alembic、运行环境和 Docker 配置。前端的 Vite 配置位于 `frontend/config/`。

## 验证与资料

- 后端测试由 `.github/workflows/ci.yml` 定义，覆盖数据库迁移、Lite 演示和 Agent 评测。
- 前端构建使用 `npm.cmd --prefix frontend run build`。
- [设计取舍](docs/设计取舍.md)说明意图路由、检索和工具调用设计。
- [历史评测快照](docs/10-Agent评测报告-v2.md)保留上游的评测条件和原始结果。

项目自上游默认分支的源码提交 `fd1025609a2eac20e249a0255e27ff635a4df432` 派生，按 [MIT 许可证](LICENSE) 提供。
