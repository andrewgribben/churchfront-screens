#!/bin/zsh
# Builds Connector/CueScreens.mcpb, the one-click Claude desktop extension, from source every time:
# a fresh cuescreens-mcp relay, and a manifest whose tools list and version come from the app itself.
# Usage: Tools/make_mcpb.sh [<CueScreens binary>]   (Tools/make_app.sh passes the one it just built;
# without it, a debug CueScreens is built to read the tools from). FAST=1 builds the relay for this Mac only.
set -e
cd "${0:A:h}/.."
if [[ -z "$FAST" && $(xcode-select -p) == *.app/* ]]; then
  swift build -c release --arch arm64 --arch x86_64 --product cuescreens-mcp
  # Xcode 26 and earlier put this in .build/apple, newer Xcode in .build/out; ask instead of guessing.
  BIN=$(swift build -c release --arch arm64 --arch x86_64 --product cuescreens-mcp --show-bin-path)/cuescreens-mcp
else
  # Command Line Tools only, or FAST=1: this Mac's architecture.
  swift build -c release --product cuescreens-mcp
  BIN=$(swift build -c release --show-bin-path)/cuescreens-mcp
fi
APPBIN=${1:-}
if [[ -z "$APPBIN" ]]; then
  swift build --product CueScreens
  APPBIN=$(swift build --show-bin-path)/CueScreens
fi
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/server"
cp "$BIN" "$STAGE/server/cuescreens-mcp"
# Tools/build_release.sh sets MCPB_IDENTITY to the Developer ID, so the
# server inside the app passes notarization; ad hoc otherwise.
if [[ -n ${MCPB_IDENTITY:-} ]]; then
  codesign --force --options runtime --timestamp --sign "$MCPB_IDENTITY" "$STAGE/server/cuescreens-mcp"
else
  codesign --force --sign - "$STAGE/server/cuescreens-mcp"
fi
cp Design/Logo/mark-icon-1024.png "$STAGE/icon.png" && sips -Z 512 "$STAGE/icon.png" >/dev/null
# Connector/manifest.json holds everything but the tools and the version: the tools are the ones the app serves
# (`CueScreens --connector-tools`), the version is the app's, so neither can fall behind.
"$APPBIN" --connector-tools > "$STAGE/tools.json"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)
python3 - Connector/manifest.json "$STAGE/tools.json" "$VERSION" "$STAGE/manifest.json" <<'PY'
import json, sys
template, tools, version, out = sys.argv[1:]
m = json.load(open(template))
t = json.load(open(tools))
if not t: sys.exit("The app listed no connector tools.")
m["version"] = version
m["tools"] = t
json.dump(m, open(out, "w"), indent=2, ensure_ascii=False)
PY
rm "$STAGE/tools.json"
# The license and notices go with the connector too (Apache 2.0, section 4).
cp LICENSE "$STAGE/LICENSE"
cp NOTICE "$STAGE/NOTICE"
rm -f Connector/CueScreens.mcpb
(cd "$STAGE" && zip -qr -X "$OLDPWD/Connector/CueScreens.mcpb" manifest.json icon.png server LICENSE NOTICE)
Tools/check_mcpb.sh Connector/CueScreens.mcpb "$APPBIN" "$BIN"
echo "Built Connector/CueScreens.mcpb"
