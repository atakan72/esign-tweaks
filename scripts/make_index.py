"""Writes out/tweaks.json (tweak catalog) and out/apps.json (AltStore source) from what the build jobs left in out/."""
import json, os, sys
from pathlib import Path

REPO = os.environ.get("GITHUB_REPOSITORY", "atakan72/esign-tweaks")
SHA = os.environ.get("GITHUB_SHA", "local")[:7]
BASE = f"https://github.com/{REPO}/releases/download/latest"
root = Path(__file__).resolve().parent.parent
out = root / "out"

catalog = json.loads((root / "tweaks" / "catalog.json").read_text(encoding="utf-8"))
tweaks = [dict(t, url=f"{BASE}/{t['id']}.dylib", version=SHA, size=(out / f"{t['id']}.dylib").stat().st_size)
          for t in catalog if (out / f"{t['id']}.dylib").exists()]
(out / "tweaks.json").write_text(json.dumps({"name": "esign-tweaks", "tweaks": tweaks}, ensure_ascii=False, indent=1), encoding="utf-8")

apps = []
for meta in sorted(out.glob("*.json")):
    if meta.name in ("tweaks.json", "apps.json"):
        continue
    m = json.loads(meta.read_text())
    ipa = out / f"{m['slug']}.ipa"
    if ipa.exists():
        apps.append({"name": m["name"], "bundleIdentifier": m["bundle"], "developerName": m["repo"].split("/")[-2],
                     "subtitle": "Aus dem Quellcode gebaut", "version": m["version"], "downloadURL": f"{BASE}/{ipa.name}",
                     "size": ipa.stat().st_size, "versions": [{"version": m["version"], "downloadURL": f"{BASE}/{ipa.name}",
                                                               "size": ipa.stat().st_size}]})
(out / "apps.json").write_text(json.dumps({"name": "Selbst gebaut", "apps": apps}, ensure_ascii=False, indent=1), encoding="utf-8")
print(len(tweaks), "tweaks,", len(apps), "apps")
if not tweaks:
    sys.exit("no tweaks built")
