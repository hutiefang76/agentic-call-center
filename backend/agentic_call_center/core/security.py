"""
安全工具：bcrypt 密码哈希 + JWT 签发/校验。
密码永不存明文；token 载荷含 sub(user_id) / role / exp。
启动时校验 SECRET_KEY，避免「服务能启动、一登录就 500」。
"""
import secrets as pysecrets
from datetime import datetime, timedelta, timezone

import bcrypt
import jwt

from agentic_call_center.core.config import get_settings
from agentic_call_center.core.exceptions import AuthError
from agentic_call_center.core.logging import get_logger

log = get_logger(__name__)

MIN_SECRET_KEY_BYTES = 32


def ensure_secret_key(settings=None) -> None:
    """启动校验 JWT 密钥：生产环境必须 ≥32 字节；Lite 模式自动生成临时密钥并告警。"""
    settings = settings or get_settings()
    key = settings.secret_key or ""
    if key and len(key.encode("utf-8")) >= MIN_SECRET_KEY_BYTES:
        return

    reason = "为空" if not key else f"仅 {len(key.encode('utf-8'))} 字节（建议 ≥{MIN_SECRET_KEY_BYTES}）"
    if settings.is_lite_mode:
        settings.secret_key = pysecrets.token_urlsafe(48)
        log.warning(
            "security.secret_key_generated",
            reason=reason,
            hint="Lite/演示模式已生成进程级临时密钥，重启后旧 token 失效；生产环境请显式配置 SECRET_KEY",
        )
        return

    raise RuntimeError(
        f"SECRET_KEY 配置无效（{reason}）。请在 .env 中设置至少 {MIN_SECRET_KEY_BYTES} 字节的随机密钥，"
        "可用：python -c \"import secrets; print(secrets.token_urlsafe(48))\""
    )


def hash_password(plain: str) -> str:
    """生成 bcrypt 密码哈希（自动加盐）"""
    return bcrypt.hashpw(plain.encode("utf-8"), bcrypt.gensalt()).decode("utf-8")


def verify_password(plain: str, hashed: str) -> bool:
    """校验明文密码与哈希是否匹配（哈希损坏视为不匹配）"""
    try:
        return bcrypt.checkpw(plain.encode("utf-8"), hashed.encode("utf-8"))
    except ValueError:
        return False


def create_access_token(user_id: int, role: str) -> str:
    """签发 JWT（默认 24h 有效，过期时间可配）"""
    settings = get_settings()
    if not settings.secret_key:
        raise RuntimeError("SECRET_KEY 未配置，无法签发 token（请检查 .env）")
    now = datetime.now(timezone.utc)
    payload = {
        "sub": str(user_id),
        "role": role,
        "iat": now,
        "exp": now + timedelta(minutes=settings.access_token_expire_minutes),
    }
    return jwt.encode(payload, settings.secret_key, algorithm="HS256")


def decode_token(token: str) -> dict:
    """校验并解析 JWT；无效/过期/密钥异常统一抛 AuthError(401)"""
    settings = get_settings()
    try:
        payload = jwt.decode(token, settings.secret_key, algorithms=["HS256"])
    except jwt.ExpiredSignatureError as exc:
        raise AuthError("登录已过期，请重新登录") from exc
    except (jwt.InvalidKeyError, jwt.InvalidTokenError) as exc:
        # InvalidKeyError 不在 InvalidTokenError 继承链里，漏掉会变成 500
        raise AuthError("无效的登录凭证") from exc

    sub = payload.get("sub")
    try:
        int(sub)
    except (TypeError, ValueError) as exc:
        raise AuthError("无效的登录凭证") from exc
    return payload
