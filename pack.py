"""Builds dist/RemoteSwitch-<version>.zip for Nexus (extract into the game folder, the one with Voyage/)
and dist/RemoteSwitch-Setup-<version>.exe with Inno Setup."""
import os
import re
import subprocess
import sys
import zipfile
from pathlib import Path

root = Path(__file__).parent
main = root / "RemoteSwitch" / "Scripts" / "main.lua"
version = re.search(r'local VERSION = "([^"]+)"', main.read_text(encoding="utf-8")).group(1)
base = "Voyage/Binaries/Win64/ue4ss/Mods/RemoteSwitch/"
out = root / "dist" / f"RemoteSwitch-{version}.zip"
out.parent.mkdir(exist_ok=True)
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    z.write(main, base + "Scripts/main.lua")
    z.writestr(base + "enabled.txt", "")
print(out)

ISCC = [
    r"C:\Program Files (x86)\Inno Setup 6\ISCC.exe",
    r"C:\Program Files\Inno Setup 6\ISCC.exe",
    os.path.join(os.environ.get("LOCALAPPDATA", ""), "Programs", "Inno Setup 6", "ISCC.exe"),
]
iscc = next((p for p in ISCC if os.path.exists(p)), None)
# The installer adds UE4SS when the game has none: a folder with dwmapi.dll and ue4ss/.
ue4ss = os.environ.get("UE4SS_DIR") or str(root.parent / "Last Caretaker Multiplayer" / "installer" / "ue4ss")
if not iscc or not os.path.exists(os.path.join(ue4ss, "dwmapi.dll")):
    sys.exit("installer skipped: Inno Setup or UE4SS_DIR missing")
subprocess.run([iscc, "/Q", f"/DAppVersion={version}", f"/DUe4ssDir={ue4ss}",
                str(root / "installer" / "remoteswitch.iss")], check=True)
print(root / "dist" / f"RemoteSwitch-Setup-{version}.exe")
