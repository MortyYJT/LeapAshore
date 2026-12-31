"""Remember device-bound advisor handoffs and deduplicate clarification requests."""

import sqlalchemy as sa
from alembic import op

revision = "b65edbc291f0"
down_revision = "a329bf473acd"
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        "desktop_devices",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("client_id", sa.String(36), sa.ForeignKey("accounts.client_id", ondelete="CASCADE"), nullable=False),
        sa.Column("token_hash", sa.String(64), unique=True, nullable=False),
    )
    op.create_index("ix_desktop_devices_client_id", "desktop_devices", ["client_id"])
    op.create_table(
        "desktop_delegations",
        sa.Column("id", sa.String(64), primary_key=True),
        sa.Column("device_id", sa.String(36), sa.ForeignKey("desktop_devices.id", ondelete="CASCADE"), nullable=False),
        sa.Column("thread_id", sa.String(80), nullable=False),
        sa.Column("step_id", sa.Text, nullable=False),
        sa.Column("summary", sa.Text, nullable=False),
        sa.Column("status", sa.String(24), nullable=False),
        sa.Column("outcome", sa.String(16)),
        sa.Column("result", sa.Text),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
    )
    op.create_index("ix_desktop_delegations_device_id", "desktop_delegations", ["device_id"])
    op.create_index("ix_desktop_delegations_thread_id", "desktop_delegations", ["thread_id"])
    op.create_index(
        "ix_desktop_one_open_per_thread", "desktop_delegations", ["thread_id"], unique=True,
        postgresql_where=sa.text("status IN ('proposed', 'awaiting_result')"),
    )
    op.create_table(
        "desktop_questions",
        sa.Column("delegation_id", sa.String(64), sa.ForeignKey("desktop_delegations.id", ondelete="CASCADE"), primary_key=True),
        sa.Column("message_id", sa.String(64), primary_key=True),
        sa.Column("question", sa.Text, nullable=False),
        sa.Column("answer", sa.Text),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
    )


def downgrade():
    # Rolling the application back does not require dropping this additive schema.
    # A destructive schema rollback must not strand an unreported assignment.
    if op.get_bind().scalar(sa.text("SELECT EXISTS(SELECT 1 FROM desktop_delegations WHERE status='awaiting_result')")):
        raise RuntimeError("Desktop results are still pending")
    op.drop_table("desktop_questions")
    op.drop_table("desktop_delegations")
    op.drop_table("desktop_devices")
