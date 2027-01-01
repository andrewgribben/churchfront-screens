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
 ["metube", {"action": "list"}],
 ["metube", {"action": "download", "url": "https://www.youtube.com/watch?v=fullwidthVd"}],
 ["metube", {"action": "download", "url": "https://video.example/silent"}],
 ["metube", {"action": "download", "url": "https://www.youtube.com/playlist?list=PLtest", "audio_only": true}],
 ["metube", {"action": "download", "url": "https://www.youtube.com/watch?v=audioTrack1&list=PLtest", "audio_only": true}],
 ["metube", {"action": "download", "url": "https://youtu.be/singleAudio", "audio_only": true}],
 ["metube", {"action": "download", "url": "https://www.youtube.com/watch?v=singleAudio", "audio_only": true}],
 ["metube", {"action": "download", "url": "https://youtu.be/singleAudio", "audio_only": true, "playlist": "PLAYLIST"}],
 ["metube", {"action": "download", "url": "https://youtu.be/audioOpus01", "audio_only": true}],
 ["metube", {"action": "download", "url": "https://www.youtube.com/playlist?list=PLarchived", "audio_only": true}],
 ["metube", {"action": "download", "url": "https://www.youtube.com/playlist?list=PLarchivednopreset", "audio_only": true}],
 ["metube", {"action": "download", "url": "https://video.example/gapone"}],
 ["metube", {"action": "download", "url": "https://video.example/gapmany"}],
 ["metube", {"action": "download", "url": "https://video.example/vanish"}],
 ["metube", {"action": "download", "url": "https://video.example/pairgap"}],
 ["metube", {"action": "download", "url": "https://video.example/pairvanish"}],
 ["metube", {"action": "download", "url": "https://youtu.be/audioGapLng", "audio_only": true}],
 ["metube", {"action": "download", "url": "https://audio.example/gapone", "audio_only": true}],
 ["metube", {"action": "download", "url": "https://youtu.be/audioVanish1", "audio_only": true}]]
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
subprocess.run([bin, "-metubeAddress", "http://127.0.0.1:57191"], capture_output=True, timeout=600, env=env)
out = [r for r in json.load(open(work + "/calls.json.out")) if r.get("tool") == "metube"]
show = json.load(open(lib + "/show.json"))
media = [m["path"] for m in show["media"]]
yt = show.get("youtube", [])
ytdir = lib + "/Media/YouTube/"
last = show["playlists"][0]["items"][-1]
adds = json.load(urllib.request.urlopen("http://127.0.0.1:57191/adds"))["count"]
music = lib + "/Media/Music/"
pls = {p["name"]: p for p in show.get("audioPlaylists", [])}
carols = pls.get("Test Carols: Public Domain", {})
single = pls.get("YouTube Audio", {})
def tracks(p): return [t["path"] for t in p.get("tracks", [])]
# YouTube Audio also gets the tracks of the later checks, so the single is counted by its file.
hymns = sum(t.endswith("/Single Hymn.m4a") for t in tracks(single))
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
    # A title with fullwidth bars in its file name, inside a channel folder on the server.
    "fullwidthTitle": not out[12]["error"] and os.path.exists(ytdir + "Joy in a Troubled World \uff5c 13 December 2026 \uff5c Test - [fullwidthVd].mp4")
                      and any(v["videoID"] == "fullwidthVd" and v["title"] == "Joy in a Troubled World | 13 December 2026 | Test" for v in yt),
    "noHiddenLeftovers": not any(f.startswith(".download-") for f in os.listdir(ytdir)),
    # Taken but never listed: a full sentence, not a message that stops short.
    "silentSaysWhy": out[13]["error"] and "didn't start a download" in out[13]["result"] and out[13]["result"].endswith("."),
    # Adds sent: the first clip, the failing one, the escaping one, the archived one (with the preset) and the fullwidth one.
    # Audio only, a playlist link: every video once, into a music playlist named after it, shuffled and looping with
    # a 3 second crossfade, files in Media/Music/<title>; the broken track is reported without stopping the rest.
    "audioPlaylist": not out[14]["error"] and "Added 2 tracks" in out[14]["result"] and "Broken Track" in out[14]["result"]
                     and carols.get("shuffle") is True and carols.get("loop") is True and carols.get("crossfade") == 3,
    # Named by the video's title, not the server's file name.
    "audioFiles": all(os.path.exists(music + "Test Carols- Public Domain/" + t + ".m4a") for t in ["Track One", "Track Two", "Track Four"]),
    "audioTracksAreAudio": all(t["kind"] == "audio" and t["path"].startswith(music) for p in pls.values() for t in p["tracks"]),
    # The same playlist again (from a video in it): only the new video is added, nothing twice.
    "audioRerunOnlyNew": not out[15]["error"] and "Added 1 track to" in out[15]["result"] and "2 already" in out[15]["result"]
                         and len(tracks(carols)) == 3 and len(set(tracks(carols))) == 3
                         and set(carols.get("youtubeTracks", {})) == {"audioTrack1", "audioTrack2", "audioTrack4"}
                         and carols.get("youtubeList") == "PLtest",
    # A single video goes into YouTube Audio, once.
    "audioSingle": not out[16]["error"] and hymns == 1 and os.path.exists(music + "YouTube Audio/Single Hymn.m4a"),
    "audioSingleAgain": not out[17]["error"] and "1 already" in out[17]["result"] and hymns == 1,
    "audioNoServicePlaylist": out[18]["error"] and "playlist is for videos" in out[18]["result"],
    "audioOpusRefused": out[19]["error"] and "isn't audio this app plays" in out[19]["result"],
    # A playlist MeTube's archive already has every video of is still listed (asked with the redownload preset);
    # the video already downloaded is brought in from MeTube, not sent again.
    "audioArchivedListed": not out[20]["error"] and "Added 1 track to Archived Carols" in out[20]["result"]
                           and len(tracks(pls.get("Archived Carols", {}))) == 1,
    "audioNoPresetSaysWhy": out[21]["error"] and "redownload" in out[21]["result"] and ".." not in out[21]["result"],
    # Not in the YouTube tab or the media bin.
    "audioNotInYouTubeTab": not any("/Media/Music/" in v["media"]["path"] for v in yt) and not any("/Media/Music/" in p for p in media),
    # Adds sent: the first clip, the failing one, the escaping one, the archived one (with the preset) and the fullwidth
    # one; then audio: Track One, Track Two and Broken Track; Track Four and Broken Track again; the single; the opus one.
    # Then the downloads that go missing from MeTube's lists: five videos and three audio.
    "addsOnlyWhenNeeded": adds == 20,
    # MeTube lists a download nowhere for a moment between its queue and its done list: for one poll, and for
    # several, it is still followed and brought in.
    "gapOnePoll": not out[22]["error"] and os.path.exists(ytdir + "Gap One.mp4"),
    "gapSeveralPolls": not out[23]["error"] and os.path.exists(ytdir + "Gap Many.mp4"),
    # Really removed on the server: a clear message in whole sentences, and nothing brought in.
    "removedSaysSo": out[24]["error"] and "stopped listing Vanished Clip" in out[24]["result"] and "removed" in out[24]["result"]
                     and out[24]["result"].rstrip().endswith(".") and not os.path.exists(ytdir + "Vanished Clip.mp4"),
    # Two downloads for one link (a playlist): the one between lists while the other has finished isn't dropped.
    "gapInPlaylist": not out[25]["error"] and os.path.exists(ytdir + "Pair One.mp4") and os.path.exists(ytdir + "Pair Two.mp4"),
    # One of a playlist really removed: the other still comes in.
    "removedFromPlaylist": os.path.exists(ytdir + "Solo One.mp4") and not os.path.exists(ytdir + "Solo Two.mp4"),
    # The same for audio: a gap longer than the wait for a download to start, a link with no YouTube id, and one removed.
    "audioGapSeveralPolls": not out[27]["error"] and "Added 1 track" in out[27]["result"] and os.path.exists(music + "YouTube Audio/Gap Hymn.m4a"),
    "audioGapNoID": not out[28]["error"] and "Added 1 track" in out[28]["result"] and os.path.exists(music + "YouTube Audio/Plain Gap.m4a"),
    "audioRemovedSaysSo": "stopped listing Vanished Hymn" in out[29]["result"] and not os.path.exists(music + "YouTube Audio/Vanished Hymn.m4a"),
}
bad = [k for k, v in checks.items() if not v]
print(f"METUBE: {len(checks) - len(bad)} of {len(checks)} passed" + (f"; failed: {', '.join(bad)}" if bad else ""))
if bad: print(json.dumps(out, indent=1), "adds", adds)
sys.exit(1 if bad else 0)
PY
