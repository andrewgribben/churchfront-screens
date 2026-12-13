#!/bin/zsh
# Checks the download from a link against the stand-in MeTube server (metube_mock.py), on a throwaway library.
set -e
cd "${0:A:h}/../.."
swift build
BIN=$(swift build --show-bin-path)/CueScreens
WORK=$(mktemp -d -t screens-metube)
python3 Tools/dev/metube_mock.py & mock=$!
trap "kill $mock" EXIT
sleep 1
cat > "$WORK/calls.json" <<'JSON'
[["metube", {"action": "status"}],
 ["metube", {"action": "download", "url": "https://video.example/watch?v=1", "playlist": "No Such Service"}],
 ["metube", {"action": "download", "url": "https://video.example/watch?v=1", "playlist": "PLAYLIST"}],
 ["metube", {"action": "download", "url": "https://video.example/refuse"}],
 ["metube", {"action": "download", "url": "https://video.example/fail"}],
 ["metube", {"action": "download", "url": "https://video.example/escape"}],
 ["metube", {"action": "download", "url": "file:///etc/passwd"}]]
JSON
mkdir "$WORK/library"
# A first run makes the starter library, so the test can name one of its playlists.
echo '[]' > "$WORK/first.json"
CUESCREENS_LIBRARY="$WORK/library" CUESCREENS_TOOLTEST="$WORK/first.json" "$BIN" >/dev/null 2>&1
python3 - "$WORK" "$BIN" <<'PY'
import json, os, subprocess, sys
work, bin = sys.argv[1], sys.argv[2]
lib = work + "/library"
name = json.load(open(lib + "/show.json"))["playlists"][0]["name"]
calls = open(work + "/calls.json").read().replace("PLAYLIST", name)
open(work + "/calls.json", "w").write(calls)
env = {**os.environ, "CUESCREENS_LIBRARY": lib, "CUESCREENS_TOOLTEST": work + "/calls.json"}
subprocess.run([bin, "-metubeAddress", "http://127.0.0.1:57191"], capture_output=True, timeout=120, env=env)
out = [r for r in json.load(open(work + "/calls.json.out")) if r.get("tool") == "metube"]
show = json.load(open(lib + "/show.json"))
media = [m["path"] for m in show["media"]]
last = show["playlists"][0]["items"][-1]
checks = {
    "status": not out[0]["error"] and "mock" in out[0]["result"],
    "wrongPlaylistNoDownload": out[1]["error"] and "No playlist" in out[1]["result"],
    "downloaded": not out[2]["error"] and os.path.exists(lib + "/Media/Test Clip.mp4"),
    "inBinOnce": sum(p.endswith("/Media/Test Clip.mp4") for p in media) == 1,
    # Into the service as a one-slide presentation (a slide carries cues), never a bare media item.
    "inPlaylistAsSlide": "presentation" in last["kind"] and any(
        "Test Clip.mp4" in json.dumps(json.load(open(lib + "/Presentations/" + f)))
        and json.load(open(lib + "/Presentations/" + f))["id"] == last["kind"]["presentation"]["_0"]
        for f in os.listdir(lib + "/Presentations") if f.endswith(".json")),
    "refused": out[3]["error"] and "Unsupported link" in out[3]["result"],
    "failed": out[4]["error"] and "Video unavailable" in out[4]["result"],
    "nameStaysInMedia": not out[5]["error"] and os.path.exists(lib + "/Media/Escaped Clip.mp4") and not os.path.exists(work + "/Escaped Clip.mp4"),
    "notAWebLink": out[6]["error"] and "web link" in out[6]["result"],
}
bad = [k for k, v in checks.items() if not v]
print(f"METUBE: {len(checks) - len(bad)} of {len(checks)} passed" + (f"; failed: {', '.join(bad)}" if bad else ""))
if bad: print(json.dumps(out, indent=1))
sys.exit(1 if bad else 0)
PY
