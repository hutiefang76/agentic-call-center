# Agentic 呼叫中心开发指引

从仓库根目录执行命令。启动和环境参数见 [README](README.md)。
分支选择、PR 和版本发布流程见 [贡献指南](CONTRIBUTING.md)。

## 目录

- `src/agentic_call_center/` 是 Python 后端，`frontend/` 是 Vue 和 Vite 前端。
- `requirements/` 和 `frontend/package-lock.json` 管理依赖。`migrations/` 管理数据库迁移。
- `tests/` 存放回归测试，`evaluation/` 存放评测入口，`tools/` 存放演示和维护工具。
- `data/samples/` 是仓库样例，`data/runtime/` 是本地运行数据。`docs/` 包含设计说明和历史评测。
- `deploy/windows/` 和 `deploy/docker/` 分别提供本机运行与容器部署入口。

## 开发与验证

Windows 上运行 `.\deploy\windows\setup.ps1` 准备锁定依赖，准备后端时可加 `-BackendOnly`。用 `.\start.ps1 -LiteWeb` 启动网页和 API，用 `.\stop.ps1` 停止两者。

```powershell
.\.venv\Scripts\python.exe -m pytest tests -q
.\start.ps1 -Lite
```

前端构建使用 Vite，输出到 `frontend/dist/`。下面的命令使用准备脚本选中的 Node.js。

```powershell
$node = (.\deploy\windows\setup.ps1 -PassThru).NodePath
Push-Location frontend
try { & $node .\node_modules\vite\bin\vite.js build --config config/vite.config.js }
finally { Pop-Location }
```

安装 Ruff 后，运行 `ruff check src tests evaluation tools`。评测按 [CI 的 Lite 环境与命令](.github/workflows/ci.yml) 执行，输出到 `artifacts/`。需要手动迁移时，用项目虚拟环境运行 `python -m alembic -c migrations/alembic.ini upgrade head`。

## 部署与首次登录

- Windows 配置使用 `deploy/windows/.env`。Lite Web 首次创建管理员时将凭据写到 `.run/local/agentic-call-center-admin.txt`。普通开发模式未指定初始密码时写到 `.run/agentic-call-center-admin.txt`。
- Docker 配置使用 `deploy/docker/.env`。先从同目录的 `.env.example` 复制，再设置 `SECRET_KEY` 与 `BOOTSTRAP_ADMIN_PASSWORD`。运行 `docker compose --env-file deploy/docker/.env -f deploy/docker/compose.yml up --build`。
- 管理员默认账号为 `admin`，可在首次建库前配置 `BOOTSTRAP_ADMIN_USERNAME`。初始密码由部署者设置或在开发模式首次创建账号时随机生成。首次登录后需要修改初始密码。
- Git 保留环境模板。实际 `.env`、`.run/`、`data/runtime/` 和本地 AI 工作记录留在本机。
