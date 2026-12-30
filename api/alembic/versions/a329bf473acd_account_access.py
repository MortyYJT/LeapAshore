"""Existing accounts keep their owner, sessions and data. New identity is opt-in."""

import sqlalchemy as sa
from alembic import op

revision = "a329bf473acd"
down_revision = "d4b6e8f0a2c1"
branch_labels = None
depends_on = None


def upgrade():
    op.add_column("accounts", sa.Column("password_hash", sa.String(255)))
    op.add_column("accounts", sa.Column("display_name", sa.String(30)))
    op.add_column("accounts", sa.Column("avatar", sa.LargeBinary()))
    op.add_column("accounts", sa.Column("profile_version", sa.Integer(), nullable=False, server_default="0"))
    op.add_column("login_codes", sa.Column("purpose", sa.String(12), nullable=False, server_default="legacy"))
    op.create_table(
        "password_windows",
        sa.Column("bucket", sa.String(64), primary_key=True),
        sa.Column("started_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("attempts", sa.Integer(), nullable=False),
    )


def downgrade():
    op.drop_table("password_windows")
    op.drop_column("login_codes", "purpose")
    for field in ("profile_version", "avatar", "display_name", "password_hash"):
        op.drop_column("accounts", field)
