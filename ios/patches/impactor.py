"""Patches plumesign's source before it is built. Run from the Impactor checkout.

1. Apple's sign-in server (gsa.apple.com) has answered HTTP 503 since 2026-11-20 when the
client info names the OS "macOS;", which is what the anisette server returns.
Naming it "Mac OS X;" works, as SideStore and Poki found:
https://github.com/SideStore/SideStore/issues/1745

2. `--udid` was compared with usbmuxd's small connection number instead of the iPhone's UDID,
so `plumesign sign --udid <UDID>` always failed with "Device ID <UDID> not found".
It now matches the UDID (the connection number still works).
"""
from pathlib import Path

path = Path("3rdparty/omnisette/src/remote_anisette_v3.rs")
text = path.read_text()
old = "        Ok(AnisetteClient { client_info, url })"
new = ('        let mut client_info = client_info;\n'
       '        client_info.client_info = client_info.client_info.replace("<macOS;", "<Mac OS X;");\n'
       '        Ok(AnisetteClient { client_info, url })')
assert text.count(old) == 1, "plumesign changed: update ios/patches/impactor.py"
path.write_text(text.replace(old, new))
print("Patched", path)

path = Path("crates/plume_utils/src/device.rs")
text = path.read_text()
old = "        .find(|d| d.device_id.to_string() == device_id)"
new = "        .find(|d| d.udid == device_id || d.device_id.to_string() == device_id)"
assert text.count(old) == 1, "plumesign changed: update ios/patches/impactor.py"
path.write_text(text.replace(old, new))
print("Patched", path)
