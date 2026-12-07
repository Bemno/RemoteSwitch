"""Builds dist/RemoteSwitch-<version>.zip for Nexus: extract into the game folder (the one with Voyage/)."""
import re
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
