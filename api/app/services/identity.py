"""Small account-owned thumbnails. Device-only data is imported only on explicit save."""

import base64
import binascii
import io
import unicodedata

from PIL import Image, ImageOps
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models.account import Account
from app.services.auth import AuthError


def avatar_data(value: bytes | None) -> str | None:
    return "data:image/webp;base64," + base64.b64encode(value).decode("ascii") if value else None


def _thumbnail(value: str) -> bytes:
    error = AuthError(422, "invalid_avatar", "请选择有效的 JPG、PNG 或 WebP 头像。")
    prefix, _, content = value.partition(",")
    kind = {
        "data:image/png;base64": "PNG",
        "data:image/jpeg;base64": "JPEG",
        "data:image/webp;base64": "WEBP",
    }.get(prefix)
    if not kind or len(content) > 500_000:
        raise error
    try:
        data = base64.b64decode(content, validate=True)
        with Image.open(io.BytesIO(data), formats=[kind]) as source:
            if max(source.size) > 512 or getattr(source, "n_frames", 1) != 1:
                raise error
            # Normalize orientation, crop and re-encode. Discard metadata and original bytes.
            img = ImageOps.exif_transpose(source).convert("RGBA")
            edge = min(256, *img.size)
            square = ImageOps.fit(img, (edge, edge), method=Image.Resampling.LANCZOS)
            square.info.clear()
            output = io.BytesIO()
            square.save(output, format="WEBP", quality=90)
            return output.getvalue()
    except (OSError, ValueError, SyntaxError, binascii.Error, Image.DecompressionBombError, EOFError):
        raise error from None


def save_identity(
    session: Session,
    owner: Account,
    account_id: str,
    version: int,
    fields: dict,
) -> Account:
    conflict = AuthError(409, "identity_changed", "个人资料已更新，请重新载入。")
    if account_id != owner.id or version != owner.profile_version:
        raise conflict
    if not fields:
        raise AuthError(422, "no_changes", "没有要保存的资料。")
    name = (fields.get("displayName") or "").strip()
    if len(name) > 30 or any(unicodedata.category(c) in {"Cc", "Cs"} for c in name):
        raise AuthError(422, "invalid_name", "昵称最多 30 个字符，不含换行。")
    avatar = _thumbnail(fields["avatar"]) if fields.get("avatar") else None
    row = session.scalar(
        select(Account)
        .where(Account.id == owner.id)
        .with_for_update()
        .execution_options(populate_existing=True)
    )
    if row is None or row.profile_version != version:
        raise conflict
    if "displayName" in fields:
        row.display_name = name or None
    if "avatar" in fields:
        row.avatar = avatar
    row.profile_version += 1
    session.commit()
    return row
