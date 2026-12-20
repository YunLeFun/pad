"""Rebuild the offline name index from the newest installed iOS simulator."""
import json
import plistlib
import subprocess
from pathlib import Path

runtimes = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "runtimes", "-j"]))["runtimes"]
ios = [r for r in runtimes if r["isAvailable"] and r["name"].startswith("iOS ")]
runtime = max(ios, key=lambda r: tuple(map(int, r["version"].split("."))))
source = Path(runtime["runtimeRoot"]) / "System/Library/CoreServices/CoreGlyphs.bundle/name_availability.plist"
availability = plistlib.loads(source.read_bytes())
# Ship only system image identifiers and their minimum iOS versions.
groups = {}
for name, year in sorted(availability["symbols"].items()):
    release = availability["year_to_release"][year].get("iOS")
    if release:
        groups.setdefault(release, []).append(name)
target = Path(__file__).resolve().parents[1] / "apps/ios/Resources/SymbolNames.json"
target.write_text(json.dumps(groups, sort_keys=True, indent=2) + "\n")
print(runtime["name"], sum(map(len, groups.values())), target)
