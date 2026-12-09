"""会话历史回归：长会话返回最近 200 条消息。"""
from datetime import datetime, timedelta
from types import SimpleNamespace

import pytest
from sqlalchemy import delete

from agentic_call_center.api.v1.chat import get_message_trace
from agentic_call_center.core.exceptions import BizError
from agentic_call_center.db.base import AsyncSessionLocal, Base, engine
from agentic_call_center.db.compat import is_sqlite
from agentic_call_center.db.models import ChatSession, Message, User
from agentic_call_center.services.session_service import list_messages

pytestmark = pytest.mark.skipif(
    not is_sqlite(str(engine.url)),
    reason="会话历史测试依赖 SQLite（Lite/CI 环境）",
)

USERNAME = "test-history-user"
SESSION_ID = "test-history-session"


async def _cleanup() -> None:
    async with AsyncSessionLocal() as db:
        await db.execute(delete(Message).where(Message.session_id == SESSION_ID))
        await db.execute(delete(ChatSession).where(ChatSession.id == SESSION_ID))
        await db.execute(delete(User).where(User.username == USERNAME))
        await db.commit()


@pytest.mark.asyncio
async def test_long_session_returns_latest_200_ascending():
    """201 条消息：返回 msg1..msg200（最近 200 条），按时间升序"""
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
    await _cleanup()

    base = datetime(2026, 1, 1, 0, 0, 0)
    async with AsyncSessionLocal() as db:
        user = User(username=USERNAME, password_hash="x", role="user")
        db.add(user)
        await db.flush()
        db.add(ChatSession(id=SESSION_ID, user_id=user.id, title="长会话"))
        await db.flush()
        db.add_all([
            Message(
                id=f"m{i:03d}",
                session_id=SESSION_ID,
                role="user",
                content=f"msg{i}",
                created_at=base + timedelta(seconds=i),
            )
            for i in range(201)
        ])
        await db.commit()

    async with AsyncSessionLocal() as db:
        rows = await list_messages(db, SESSION_ID)

    assert len(rows) == 200
    assert rows[0]["content"] == "msg1"
    assert rows[-1]["content"] == "msg200"

    async with AsyncSessionLocal() as db:
        recent = await list_messages(db, SESSION_ID, limit=6)
    assert [m["content"] for m in recent] == [f"msg{i}" for i in range(195, 201)]

    await _cleanup()


@pytest.mark.asyncio
async def test_answer_execution_history_and_trace_keep_owner_boundary():
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
    await _cleanup()
    execution = {
        "source": "cache",
        "status": "complete",
        "route": "rag",
        "latency_ms": 1,
        "first_token_ms": None,
        "answer_model": None,
        "model_calls": [],
    }
    try:
        async with AsyncSessionLocal() as db:
            user = User(username=USERNAME, password_hash="x", role="user")
            db.add(user)
            await db.flush()
            user_id = user.id
            db.add(ChatSession(id=SESSION_ID, user_id=user_id, title="会话"))
            await db.flush()
            db.add_all([
                Message(id="old-answer", session_id=SESSION_ID, role="assistant", content="历史回答"),
                Message(id="new-answer", session_id=SESSION_ID, role="assistant", content="缓存回答", execution=execution),
            ])
            await db.commit()

        async with AsyncSessionLocal() as db:
            owner = SimpleNamespace(id=user_id)
            history = {row["id"]: row for row in await list_messages(db, SESSION_ID)}
            assert history["old-answer"]["execution"] is None
            assert history["new-answer"]["execution"] == execution
            assert await get_message_trace("new-answer", user=owner, db=db) == {
                "enabled": True, "execution": execution, "steps": [],
            }
            assert await get_message_trace("old-answer", user=owner, db=db) == {
                "enabled": False, "execution": None, "steps": [],
            }
            with pytest.raises(BizError, match="消息不存在") as denied:
                await get_message_trace("new-answer", user=SimpleNamespace(id=user_id + 1000), db=db)
            assert denied.value.status_code == 404
    finally:
        await _cleanup()
