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
 ["metube", {"action": "download", "url": "file:///etc/passwd"}],
 ["metube", {"action": "download", "url": "https://www.youtube.com/watch?v=seenOnServr"}],
 ["metube", {"action": "download", "url": "https://youtu.be/archivedVid"}],
 ["metube", {"action": "download", "url": "https://www.youtube.com/watch?v=archivedVid&t=10s"}],
 ["metube", {"action": "download", "url": "https://www.youtube.com/watch?v=nopresetVid"}],
 ["metube", {"action": "list"}]]
JSON
mkdir "$WORK/library"
# A first run makes the starter library, so the test can name one of its playlists.
echo '[]' > "$WORK/first.json"
# Its own bridge file and engine folder, so the run never takes the installed app's connector or screens engine.
export CUESCREENS_BRIDGE_FILE="$WORK/bridge.json" CUESCREENS_ENGINE_DIR="$WORK/engine"
CUESCREENS_LIBRARY="$WORK/library" CUESCREENS_TOOLTEST="$WORK/first.json" "$BIN" >/dev/null 2>&1
python3 - "$WORK" "$BIN" <<'PY'
import json, os, subprocess, sys, urllib.request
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
yt = show.get("youtube", [])
ytdir = lib + "/Media/YouTube/"
last = show["playlists"][0]["items"][-1]
adds = json.load(urllib.request.urlopen("http://127.0.0.1:57191/adds"))["count"]
checks = {
    "status": not out[0]["error"] and "mock" in out[0]["result"],
    "wrongPlaylistNoDownload": out[1]["error"] and "No playlist" in out[1]["result"],
    "downloaded": not out[2]["error"] and os.path.exists(ytdir + "Test Clip.mp4"),
    # Downloads live in the YouTube tab, not the media bin.
    "inYouTubeOnce": sum(v["media"]["path"].endswith("/YouTube/Test Clip.mp4") for v in yt) == 1,
    "notInBin": not any("/Media/YouTube/" in p for p in media),
    "playsOnce": all(v["media"].get("loop") is False for v in yt),
    # Into the service as a one-slide presentation (a slide carries cues), never a bare media item.
    "inPlaylistAsSlide": "presentation" in last["kind"] and any(
        "Test Clip.mp4" in json.dumps(json.load(open(lib + "/Presentations/" + f)))
        and json.load(open(lib + "/Presentations/" + f))["id"] == last["kind"]["presentation"]["_0"]
        for f in os.listdir(lib + "/Presentations") if f.endswith(".json")),
    "refused": out[3]["error"] and "Unsupported link" in out[3]["result"],
    "failed": out[4]["error"] and "Video unavailable" in out[4]["result"],
    "nameStaysInFolder": not out[5]["error"] and os.path.exists(ytdir + "Escaped Clip.mp4") and not os.path.exists(work + "/Escaped Clip.mp4"),
    "notAWebLink": out[6]["error"] and "web link" in out[6]["result"],
    # A video MeTube already lists as finished is brought in from there, not added again.
    "fromHistory": not out[7]["error"] and os.path.exists(ytdir + "Seen Clip.mp4") and any(v["videoID"] == "seenOnServr" for v in yt),
    # yt-dlp's archive lists it but the file is gone: asked again once with the redownload preset.
    "archivedRedownloaded": not out[8]["error"] and os.path.exists(ytdir + "Archived Clip.mp4"),
    # The same video by another form of its link is found, not downloaded again.
    "alreadyFound": not out[9]["error"] and "Already downloaded" in out[9]["result"]
                    and sum(v["videoID"] == "archivedVid" for v in yt) == 1,
    "noPresetOneLine": out[10]["error"] and "redownload" in out[10]["result"] and "\n" not in out[10]["result"],
    "listed": not out[11]["error"] and "Seen Clip [seenOnServr]" in out[11]["result"],
    # Adds sent: the first clip, the failing one, the escaping one and the archived one (with the preset).
    "addsOnlyWhenNeeded": adds == 4,
}
bad = [k for k, v in checks.items() if not v]
print(f"METUBE: {len(checks) - len(bad)} of {len(checks)} passed" + (f"; failed: {', '.join(bad)}" if bad else ""))
if bad: print(json.dumps(out, indent=1), "adds", adds)
sys.exit(1 if bad else 0)
PY
