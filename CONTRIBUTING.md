# 贡献指南

## 提交改动

在 GitHub 上 Fork 本仓库。克隆自己的 Fork，将命令中的 `YOUR_USERNAME` 换成你的 GitHub 用户名，再从上游 `dev` 创建工作分支。

```sh
git clone https://github.com/YOUR_USERNAME/agentic-call-center.git
cd agentic-call-center
git remote add upstream https://github.com/hutiefang76/agentic-call-center.git
git fetch upstream
git switch -c fix/example upstream/dev
```

按 [开发指引](AGENTS.md) 运行与改动相关的本地检查。提交后执行 `git push -u origin fix/example`，在 GitHub 创建 PR，将目标设为 `hutiefang76/agentic-call-center:dev`，来源设为你的 Fork 工作分支。在 PR 中说明改动、验证结果和关联 Issue（如有）。

面向 `dev` 或 `main` 的 PR 和这两个分支上的推送会触发 [CI](.github/workflows/ci.yml)。`CI gate` 汇总后端测试与评测、前端构建、Windows 启动和 Docker Compose 检查。合并前确认 `CI gate` 通过，失败时在 PR 的 **Checks** 中查看对应日志，修复后推送到同一分支。

如果 Fork PR 显示 **Awaiting approval**，需由有写入权限的维护者批准本次工作流运行。[GitHub 的 Fork 工作流说明](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/approve-runs-from-forks)

Dependabot 常规更新提交到 `dev`。如果 GitHub 将安全更新开到默认分支 `main`，维护者将修复通过 PR 合入 `dev`，再随发布 PR 进入 `main`。[Dependabot 分支设置](https://docs.github.com/en/code-security/reference/supply-chain-security/dependabot-options-reference#target-branch)

调整 Python 基础依赖时，在同一个 PR 中更新锁文件。可选模型依赖 `requirements/ai.txt` 由维护者单独核对。

```sh
uv pip compile requirements/base.txt --universal --python-version 3.12 --no-header -o requirements/base.lock
```

## 发布版本

由维护者从本仓库 `dev` 向 `main` 提交发布 PR。

1. 通过 PR 将版本改动合入 `dev`。把 `src/agentic_call_center/__init__.py` 的 `__version__` 更新为 `X.Y.Z`，并从仓库根目录运行 `npm --prefix frontend version X.Y.Z --no-git-tag-version`。确认 `frontend/package.json` 的 `version`、`frontend/package-lock.json` 的顶层 `version` 和 `packages[""]` 下的 `version` 均为 `X.Y.Z`。
2. 创建本仓库 `dev` → `main` 的发布 PR，待 `CI gate` 通过后在 GitHub 选择 **Create a merge commit**。
3. 确认 `main` 上的发布合并提交已通过 CI。在维护者的上游仓库克隆中执行以下命令，把 `X.Y.Z` 和 `RELEASE_COMMIT_SHA` 替换成实际版本号和该合并提交的 SHA。

   ```sh
   git fetch origin main
   git tag -a vX.Y.Z -m "Release vX.Y.Z" RELEASE_COMMIT_SHA
   git push origin vX.Y.Z
   ```

标签推送触发 [Release 工作流](.github/workflows/release.yml)，校验标签格式、提交是否已进入 `main` 以及版本号是否一致。完整 CI 通过后，在 [GitHub Releases](https://github.com/hutiefang76/agentic-call-center/releases) 提供自动生成的变更说明和源码归档。运行和部署步骤见 [README](README.md)。
