"""Add `programs.materials_unread` (#111, openspec/changes/materials-at-scale).

Add-only: one nullable text column, the reader's sentence on what could not be read (a linked
documents page that refused us, a PDF without text). NULL means the reading is whole or there is none;
`materials_snapshot_sha256` tells those apart. An image from before this revision runs on it unchanged.
"""

import sqlalchemy as sa
from alembic import op

revision = "d4b6e8f0a2c1"
down_revision = "c7e2a9f4b1d3"
branch_labels = None
depends_on = None


def upgrade():
    op.add_column("programs", sa.Column("materials_unread", sa.Text(), nullable=True))


def downgrade():
    op.drop_column("programs", "materials_unread")
