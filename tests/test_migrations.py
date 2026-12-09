"""Alembic 迁移回归：空库升级和旧库补列。"""
import os
import sqlite3
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BASELINE = "a269dc6291ef"


def _run_alembic(args: list[str], db_path: Path) -> subprocess.CompletedProcess:
    env = os.environ.copy()
    env["DATABASE_URL"] = "sqlite+aiosqlite:///" + db_path.as_posix()
    env["APP_ENV"] = "test"
    return subprocess.run(
        [sys.executable, "-m", "alembic", "-c", str(ROOT / "migrations" / "alembic.ini"), *args],
        cwd=ROOT,
        env=env,
        capture_output=True,
        text=True,
        timeout=60,
    )


def _tables(db_path: Path) -> set[str]:
    with sqlite3.connect(db_path) as conn:
        return {r[0] for r in conn.execute("select name from sqlite_master where type='table'")}


def _columns(db_path: Path, table: str) -> set[str]:
    with sqlite3.connect(db_path) as conn:
        return {r[1] for r in conn.execute(f"pragma table_info({table})")}


def test_fresh_database_upgrade_creates_full_schema(tmp_path):
    """空 SQLite 库：upgrade head 建出全部表与新增列。"""
    db_path = tmp_path / "fresh.db"
    result = _run_alembic(["upgrade", "head"], db_path)
    assert result.returncode == 0, result.stderr
    assert {"users", "messages", "qa_logs", "documents", "chunks"} <= _tables(db_path)
    assert "must_change_password" in _columns(db_path, "users")
    assert {"route", "tool_count"} <= _columns(db_path, "qa_logs")
    assert "sha256" in _columns(db_path, "documents")
    assert "idempotency_key" in _columns(db_path, "handoff_tickets")
    assert "execution" in _columns(db_path, "messages")


def test_execution_upgrade_preserves_existing_answer(tmp_path):
    db_path = tmp_path / "before-execution.db"
    result = _run_alembic(["upgrade", "d8e9f0a1b2c3"], db_path)
    assert result.returncode == 0, result.stderr
    with sqlite3.connect(db_path) as conn:
        conn.execute(
            "INSERT INTO messages (id, session_id, role, content, status) VALUES (?, ?, ?, ?, ?)",
            ("old-answer", "old-session", "assistant", "已有回答", "complete"),
        )
    result = _run_alembic(["upgrade", "head"], db_path)
    assert result.returncode == 0, result.stderr
    with sqlite3.connect(db_path) as conn:
        assert conn.execute("SELECT content, execution FROM messages WHERE id='old-answer'").fetchone() == (
            "已有回答",
            None,
        )


def test_existing_database_stamp_then_upgrade_adds_columns(tmp_path):
    """旧库：先 stamp baseline，再 upgrade head，只补缺失列。"""
    db_path = tmp_path / "old.db"
    with sqlite3.connect(db_path) as conn:
        conn.executescript(
            """
            CREATE TABLE users (
                id INTEGER PRIMARY KEY,
                username VARCHAR(64),
                password_hash VARCHAR(255),
                role VARCHAR(16),
                created_at DATETIME,
                updated_at DATETIME
            );
            CREATE TABLE qa_logs (
                id INTEGER PRIMARY KEY,
                user_id INTEGER,
                session_id VARCHAR(36),
                query TEXT,
                rewritten_query VARCHAR(512),
                latency_ms INTEGER,
                first_token_ms INTEGER,
                retrieval_count INTEGER,
                hit INTEGER,
                token_usage INTEGER,
                created_at DATETIME
            );
            """
        )
    stamp = _run_alembic(["stamp", BASELINE], db_path)
    assert stamp.returncode == 0, stamp.stderr
    result = _run_alembic(["upgrade", "head"], db_path)
    assert result.returncode == 0, result.stderr
    assert "must_change_password" in _columns(db_path, "users")
    assert {"route", "tool_count"} <= _columns(db_path, "qa_logs")


def test_existing_documents_table_gets_sha256(tmp_path):
    """旧库已有 documents 表：升级 head 时补 sha256 列与索引。"""
    db_path = tmp_path / "old_documents.db"
    with sqlite3.connect(db_path) as conn:
        conn.executescript(
            """
            CREATE TABLE documents (
                id VARCHAR(36) PRIMARY KEY,
                filename VARCHAR(255),
                orig_name VARCHAR(255),
                file_path VARCHAR(512),
                file_type VARCHAR(16),
                size BIGINT,
                doc_type VARCHAR(16),
                status VARCHAR(16),
                progress INTEGER,
                error_msg VARCHAR(512),
                chunk_count INTEGER,
                created_by BIGINT,
                created_at DATETIME,
                updated_at DATETIME
            );
            """
        )
    stamp = _run_alembic(["stamp", "b1c2d3e4f5a6"], db_path)
    assert stamp.returncode == 0, stamp.stderr
    result = _run_alembic(["upgrade", "head"], db_path)
    assert result.returncode == 0, result.stderr
    assert "sha256" in _columns(db_path, "documents")
