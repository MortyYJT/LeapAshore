"""Swap two complete, verified LeapAshore bundles on the same volume."""

import ctypes, os, plistlib, sys
from pathlib import Path
app, target = map(Path, sys.argv[1:])
if target.is_symlink():
    sys.exit("Refusing to replace a symlink")
if target.exists():
    info = plistlib.loads((target/'Contents/Info.plist').read_bytes())
    if info.get('CFBundleIdentifier') != 'site.mortyyjt.leapashore.desktop':
        sys.exit("Another application occupies this location")
    libc = ctypes.CDLL(None, use_errno=True)
    # Darwin renamex_np(..., RENAME_SWAP).
    if libc.renamex_np(os.fsencode(app), os.fsencode(target), 2):
        raise OSError(ctypes.get_errno(), "Cannot swap app bundles")
else:
    app.rename(target)
print(target)
