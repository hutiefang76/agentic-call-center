"""add messages.execution

Revision ID: e9f0a1b2c3d4
Revises: d8e9f0a1b2c3
"""

import sqlalchemy as sa
from alembic import op

revision = "e9f0a1b2c3d4"
down_revision = "d8e9f0a1b2c3"
branch_labels = None
depends_on = None


def _message_columns() -> set[str]:
    inspector = sa.inspect(op.get_bind())
    if not inspector.has_table("messages"):
        return set()
    return {column["name"] for column in inspector.get_columns("messages")}


def upgrade() -> None:
    columns = _message_columns()
    if columns and "execution" not in columns:
        op.add_column("messages", sa.Column("execution", sa.JSON(), nullable=True))


def downgrade() -> None:
    if "execution" in _message_columns():
        op.drop_column("messages", "execution")
