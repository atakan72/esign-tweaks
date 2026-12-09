"""Writes apps/signieren/Blocker/blockerList.json (Safari content-blocker rules) from the trackerblock tweak's domains."""
import json, re
from pathlib import Path

root = Path(__file__).resolve().parent.parent
src = (root / "tweaks" / "trackerblock" / "Tweak.m").read_text(encoding="utf-8")
domains = re.findall(r'@"([a-z0-9-]+(?:\.[a-z0-9-]+)+)"', src)
rules = [{"trigger": {"url-filter": "^https?://+([^:/]+\\.)?" + re.escape(d) + "[:/]"}, "action": {"type": "block"}} for d in domains]
(root / "apps" / "signieren" / "Blocker" / "blockerList.json").write_text(json.dumps(rules, indent=1), encoding="utf-8", newline="\n")
print(len(rules), "rules")
