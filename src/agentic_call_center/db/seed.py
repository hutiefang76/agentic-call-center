"""
种子数据：首次启动时创建一个管理员账号。

安全默认值：
- 生产环境必须显式设置 BOOTSTRAP_ADMIN_PASSWORD（≥8 位），否则拒绝启动；
- 开发/Lite 模式未设置时生成随机密码，分别写入
  .run/agentic-call-center-admin.txt 和 .run/local/agentic-call-center-admin.txt；
- 新管理员首次登录必须修改密码。
"""
import os
import secrets
from pathlib import Path

from sqlalchemy import select

from agentic_call_center.core.config import PROJECT_ROOT, Settings, get_settings, ignore_dotenv
from agentic_call_center.core.logging import get_logger
from agentic_call_center.core.security import hash_password
from agentic_call_center.db.base import AsyncSessionLocal
from agentic_call_center.db.models import User

log = get_logger(__name__)

BOOTSTRAP_PASSWORD_MIN_LENGTH = 8
BOOTSTRAP_PASSWORD_FILE = PROJECT_ROOT / ".run" / "agentic-call-center-admin.txt"
LITE_BOOTSTRAP_PASSWORD_FILE = BOOTSTRAP_PASSWORD_FILE.parent / "local" / BOOTSTRAP_PASSWORD_FILE.name


def resolve_bootstrap_password(settings: Settings | None = None) -> tuple[str, bool]:
    """返回 (密码, 是否自动生成)。

    显式配置优先；生产环境缺失直接抛错；开发/Lite 生成随机密码。
    """
    settings = settings or get_settings()
    password = (settings.bootstrap_admin_password or "").strip()
    if password:
        if len(password) < BOOTSTRAP_PASSWORD_MIN_LENGTH:
            raise RuntimeError(
                f"BOOTSTRAP_ADMIN_PASSWORD 至少需要 {BOOTSTRAP_PASSWORD_MIN_LENGTH} 位"
            )
        return password, False

    if settings.is_production:
        raise RuntimeError(
            "生产环境首次启动必须设置 BOOTSTRAP_ADMIN_PASSWORD（至少 8 位）。"
            "请在 .env 中配置后重启；若管理员已存在，可删除该变量。"
        )

    return secrets.token_urlsafe(16), True


def persist_generated_password(
    username: str, password: str, path: Path | None = None
) -> Path:
    """把开发环境自动生成的管理员密码写入 .run/（权限尽量收紧），返回文件路径。"""
    target = path or BOOTSTRAP_PASSWORD_FILE
    target.parent.mkdir(parents=True, exist_ok=True)
    content = "username=" + username + chr(10) + "password=" + password + chr(10)
    target.write_text(content, encoding="utf-8")
    try:
        target.chmod(0o600)
    except OSError:
        pass
    return target


def _migrate_legacy_password_file(target: Path, *candidates: Path) -> None:
    try:
        if target.parent.is_symlink() or target.parent.is_junction():
            return
        for legacy in candidates:
            if legacy.parent.is_symlink() or legacy.parent.is_junction():
                continue
            if legacy.is_symlink() or not legacy.is_file():
                continue
            target.parent.mkdir(exist_ok=True)
            # 用硬链接建立新名称，避免在并发启动时覆盖目标文件。
            os.link(legacy, target, follow_symlinks=False)
            legacy.unlink(missing_ok=True)
            return
    except (FileExistsError, FileNotFoundError):
        return
    except (OSError, NotImplementedError):
        log.warning("seed.legacy_password_file_retained", target=str(target))


async def seed_admin() -> None:
    """初始化管理员账号（幂等；已存在则跳过，不重置密码）"""
    settings = get_settings()
    username = (settings.bootstrap_admin_username or "admin").strip() or "admin"
    lite = ignore_dotenv()
    password_file = LITE_BOOTSTRAP_PASSWORD_FILE if lite else BOOTSTRAP_PASSWORD_FILE

    async with AsyncSessionLocal() as session:
        exists = (
            await session.execute(select(User).where(User.username == username))
        ).scalar_one_or_none()
        if exists:
            legacy_names = (
                ("agentic-call-center-lite-admin.txt", "lite-web-admin.txt") if lite else ("bootstrap-admin.txt",)
            )
            legacy_files = (BOOTSTRAP_PASSWORD_FILE.with_name(name) for name in legacy_names)
            _migrate_legacy_password_file(password_file, *legacy_files)
            return

        password, generated = resolve_bootstrap_password(settings)
        session.add(
            User(
                username=username,
                password_hash=hash_password(password),
                role="admin",
                must_change_password=True,
            )
        )
        await session.commit()

    if generated:
        path = persist_generated_password(username, password, path=password_file)
        log.warning(
            "seed.admin_created",
            username=username,
            generated=True,
            password_file=str(path),
            hint="开发环境随机密码已写入该文件；首次登录后必须修改密码",
        )
    else:
        log.info("seed.admin_created", username=username, generated=False)
