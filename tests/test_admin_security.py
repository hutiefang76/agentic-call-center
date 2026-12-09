"""管理员初始化与登录保护回归。"""
from types import SimpleNamespace

import pytest

from agentic_call_center.api.schemas.auth import UserOut
from agentic_call_center.core.config import get_settings
from agentic_call_center.core.deps import ensure_password_changed
from agentic_call_center.core.exceptions import BizError, ForbiddenError
from agentic_call_center.core.rate_limit import (
    TokenBucket,
    check_login_rate_limit,
    reset_rate_limits,
)
from agentic_call_center.core.security import hash_password
from agentic_call_center.db import seed
from agentic_call_center.db.models import User
from agentic_call_center.db.seed import resolve_bootstrap_password
from agentic_call_center.services.auth_service import change_password


def test_production_requires_bootstrap_password(monkeypatch):
    """生产环境没有显式密码时拒绝创建默认管理员。"""
    settings = get_settings()
    monkeypatch.setattr(settings, "app_env", "production")
    monkeypatch.setattr(settings, "bootstrap_admin_password", "")
    with pytest.raises(RuntimeError, match="BOOTSTRAP_ADMIN_PASSWORD"):
        resolve_bootstrap_password(settings)


def test_short_bootstrap_password_rejected(monkeypatch):
    """显式密码不足 8 位直接拒绝。"""
    settings = get_settings()
    monkeypatch.setattr(settings, "bootstrap_admin_password", "1234567")
    with pytest.raises(RuntimeError, match="至少需要 8 位"):
        resolve_bootstrap_password(settings)


def test_dev_generates_random_password(monkeypatch):
    """开发环境未配置密码时生成随机密码，而不是 admin/123456。"""
    settings = get_settings()
    monkeypatch.setattr(settings, "app_env", "dev")
    monkeypatch.setattr(settings, "bootstrap_admin_password", "")
    password, generated = resolve_bootstrap_password(settings)
    assert generated is True
    assert len(password) >= 16
    assert password != "123456"


def test_legacy_bootstrap_file_moves_to_new_directory_without_overwriting(tmp_path):
    recent = tmp_path / "agentic-call-center-lite-admin.txt"
    older = tmp_path / "lite-web-admin.txt"
    target = tmp_path / "local" / "agentic-call-center-admin.txt"
    recent.write_bytes(b"sample")
    older.write_bytes(b"older sample")
    seed._migrate_legacy_password_file(target, recent, older)
    assert not recent.exists()
    assert older.read_bytes() == b"older sample"
    assert target.read_bytes() == b"sample"

    recent.write_bytes(b"another sample")
    seed._migrate_legacy_password_file(target, recent, older)
    assert recent.read_bytes() == b"another sample"
    assert target.read_bytes() == b"sample"

    recent.unlink()
    recent.mkdir()
    target.unlink()
    seed._migrate_legacy_password_file(target, recent, older)
    assert recent.is_dir()
    assert not older.exists()
    assert target.read_bytes() == b"older sample"


def test_token_bucket_limits_burst():
    """令牌桶：容量耗尽后拒绝。"""
    bucket = TokenBucket(capacity=2, rate_per_min=60)
    assert bucket.try_take() is True
    assert bucket.try_take() is True
    assert bucket.try_take() is False


def test_login_rate_limit_returns_429(monkeypatch):
    """连续失败登录达到阈值后返回 429。"""
    reset_rate_limits()
    settings = get_settings()
    monkeypatch.setattr(settings, "login_rate_limit_per_min", 2)
    monkeypatch.setattr(settings, "login_rate_limit_burst", 2)
    try:
        check_login_rate_limit("203.0.113.10", "admin")
        check_login_rate_limit("203.0.113.10", "admin")
        with pytest.raises(BizError) as exc:
            check_login_rate_limit("203.0.113.10", "admin")
        assert exc.value.status_code == 429
        assert exc.value.code == "RATE_LIMITED"
    finally:
        reset_rate_limits()


def test_password_change_required_blocks_business_routes():
    """未改初始密码时，聊天等业务路由返回 403。"""
    user = SimpleNamespace(must_change_password=True)
    request = SimpleNamespace(url=SimpleNamespace(path="/api/v1/chat/stream"))
    with pytest.raises(ForbiddenError) as exc:
        ensure_password_changed(user, request.url.path)
    assert exc.value.code == "PASSWORD_CHANGE_REQUIRED"

    # 改密与个人信息接口必须放行，否则用户无法自救
    ensure_password_changed(user, "/api/v1/auth/password")
    ensure_password_changed(user, "/api/v1/users/me")


@pytest.mark.asyncio
async def test_password_change_flag_exposed_and_cleared():
    """UserOut 暴露标记；改密后标记清除。"""
    user = User(
        id=1,
        username="flag-user",
        password_hash=hash_password("old-password"),
        role="admin",
        must_change_password=True,
    )
    assert UserOut.model_validate(user).must_change_password is True

    class FakeDB:
        async def commit(self):
            return None

    await change_password(FakeDB(), user, "old-password", "new-password")
    assert user.must_change_password is False
