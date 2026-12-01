"""Add advisor run records (openspec/changes/observability, #110).

Add-only: one table, `advisor_runs`, one row per advisor turn or confirm with its timing, outcome, token
counts and estimated cost. No message text and no subject id. An image from before this revision runs
on it unchanged; a downgrade drops the table and the records with it.
"""

import sqlalchemy as sa
from alembic import op

revision = "c7e2a9f4b1d3"
down_revision = "b3d8f1a6c2e4"
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        "advisor_runs",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("started_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("latency_ms", sa.Integer(), nullable=False),
        sa.Column("kind", sa.String(16), nullable=False),
        sa.Column("outcome", sa.String(16), nullable=False),
        sa.Column("error_code", sa.String(40), nullable=True),
        sa.Column("intent", sa.String(32), nullable=True),
        sa.Column("model_calls", sa.Integer(), nullable=False),
        sa.Column("input_tokens", sa.Integer(), nullable=False),
        sa.Column("output_tokens", sa.Integer(), nullable=False),
        sa.Column("cache_read_tokens", sa.Integer(), nullable=False),
        sa.Column("cost_cny", sa.Numeric(12, 6), nullable=True),
        sa.Column("tools", sa.JSON(), nullable=False),
        sa.Column("tool_failures", sa.Integer(), nullable=False),
        sa.Column("own_key", sa.Boolean(), nullable=False),
        sa.Column("request_id", sa.String(32), nullable=True),
    )
    op.create_index("ix_advisor_runs_started_at", "advisor_runs", ["started_at"])


def downgrade():
    op.drop_index("ix_advisor_runs_started_at", table_name="advisor_runs")
    op.drop_table("advisor_runs")
