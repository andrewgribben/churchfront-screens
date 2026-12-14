#!/bin/zsh
# Checks a packaged Claude connector against the build it should come from, and fails if it has fallen behind:
# its manifest's tools must be exactly the ones the app serves (`CueScreens --connector-tools`), its version the
# app's, and its relay the cuescreens-mcp that was just built (same Mach-O UUIDs; signing leaves those alone).
# Usage: Tools/check_mcpb.sh <CueScreens.mcpb> <CueScreens binary> <cuescreens-mcp binary>
set -e
cd "${0:A:h}/.."
MCPB=$1 APPBIN=$2 RELAY=$3
[[ -f "$MCPB" && -x "$APPBIN" && -x "$RELAY" ]] || { echo "usage: Tools/check_mcpb.sh <mcpb> <CueScreens> <cuescreens-mcp>" >&2; exit 2; }
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
unzip -q "$MCPB" manifest.json server/cuescreens-mcp -d "$W"
"$APPBIN" --connector-tools > "$W/served.json"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)
python3 - "$W/manifest.json" "$W/served.json" "$VERSION" <<'PY'
import json, sys
m = json.load(open(sys.argv[1])); served = json.load(open(sys.argv[2])); version = sys.argv[3]
bad = []
listed = [t.get("name") for t in m.get("tools", [])]
names = [t["name"] for t in served]
if listed != names:
    missing = sorted(set(names) - set(listed)); extra = sorted(set(listed) - set(names))
    bad.append(f"tools differ from the app's: missing {missing or 'none'}, not served {extra or 'none'}" + ("" if missing or extra else ", order differs"))
elif m.get("tools") != served:
    bad.append("tool descriptions differ from the app's")
if m.get("version") != version:
    bad.append(f"version {m.get('version')} is not the app's {version}")
if bad:
    sys.exit("Connector manifest is stale: " + "; ".join(bad))
PY
uuids() { dwarfdump --uuid "$1" | awk '{print $2}' | sort }
if [[ "$(uuids "$W/server/cuescreens-mcp")" != "$(uuids "$RELAY")" ]]; then
  echo "Connector relay is stale: the bundled server/cuescreens-mcp is not the cuescreens-mcp just built ($RELAY)." >&2
  exit 1
fi
echo "Connector checked: $(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))["tools"]))' "$W/manifest.json") tools, version $VERSION, relay matches the build."
