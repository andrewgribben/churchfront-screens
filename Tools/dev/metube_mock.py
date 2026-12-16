#!/usr/bin/env python3
"""A stand-in MeTube server for testing the app's download from a link.

  python3 Tools/dev/metube_mock.py            # serves on 127.0.0.1:57191
  <app> -metubeAddress http://127.0.0.1:57191

Answers the requests the app makes (add, history, version, download/<file>) in MeTube's JSON shapes. A download
is listed as queued on the first history request after it is added and as done from the second. A link with
"refuse" in it is turned down by add; one with "fail" finishes with an error; one with "escape" finishes with a
file name that points outside the download folder. One with "fullwidth" has a title with fullwidth bars (as
yt-dlp writes a title's "|" in a file name) inside a channel folder. One with "silent" is taken ("ok") but never
listed. The "video" is a few placeholder bytes.

Like a MeTube whose yt-dlp options set a download_archive: the YouTube ids archivedVid and nopresetVid are in the
archive, so add answers with MeTube's "Already recorded in the download archive" message unless the request
names the "redownload" preset. Links with "nopreset" act as if the server has no such preset (MeTube's 400).
seenOnServr is already listed as a finished download, so the app can bring it in without adding it.
GET /adds says how many adds were accepted, so a test can check that a known video wasn't sent again.

Audio (download_type "audio"): browse answers for a link with list=PLtest as a playlist titled
"Test Carols: Public Domain" with Track One, Track Two (and Track One again) and Broken Track, which fails; from
the second browse on it also has Track Four, so a test can check that downloading it again adds only that. A
single video's audio is an .m4a; audioOpus01 comes back as an .opus. list=PLarchived lists nothing unless asked
with the redownload preset, like a MeTube whose download archive has every video in it; with "nopreset" in the
link too, the preset is refused.
"""
import json, time
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import urlparse, parse_qs, unquote

ARCHIVE = {"archivedVid", "nopresetVid"}
ADDS = [0]
BROWSES = [0]
AUDIO_TITLES = {"audioTrack1": "Track One", "audioTrack2": "Track Two", "audioFail03": "Broken Track",
                "audioTrack4": "Track Four", "singleAudio": "Single Hymn", "audioOpus01": "Opus Track"}
ITEMS = [{"polls": 1, "info": {"id": "seenOnServr", "url": "https://www.youtube.com/watch?v=seenOnServr", "title": "Seen Clip",
          "timestamp": 1, "status": "finished", "msg": None, "filename": "Sub Folder/Seen Clip.mp4", "format": "ios"}}]

def video_id(url):
    u = urlparse(url)
    if u.netloc.endswith("youtu.be"): return u.path.strip("/")
    return (parse_qs(u.query).get("v") or [""])[0]

class H(BaseHTTPRequestHandler):
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
        url = body.get("url", "")
        presets = body.get("ytdl_options_presets") or []
        if presets and "nopreset" in url:
            return self.text(400, "400: ytdl_options_presets must only contain configured preset names")
        if self.path == "/browse":
            if "list=PLarchived" in url:
                # Like MeTube with a download archive that lists every video: nothing unless the archive is turned off.
                if "redownload" not in presets: return self.send(200, {"status": "error", "msg": "No entries found at this URL."})
                return self.send(200, {"status": "ok", "title": "Archived Carols", "entries": [{"url": "https://www.youtube.com/watch?v=singleAudio", "title": "Single Hymn"}]})
            if "list=PLtest" not in url: return self.send(200, {"status": "error", "msg": "This URL is a single video, not a playlist or channel."})
            BROWSES[0] += 1
            ids = ["audioTrack1", "audioTrack2", "audioTrack1", "audioFail03"] + (["audioTrack4"] if BROWSES[0] > 1 else [])
            return self.send(200, {"status": "ok", "title": "Test Carols: Public Domain",
                                   "entries": [{"url": "https://www.youtube.com/watch?v=" + i, "title": AUDIO_TITLES[i], "duration": 60} for i in ids]})
        if self.path != "/add": return self.send(404, {})
        if body.get("download_type") == "audio":
            vid = video_id(url)
            ADDS[0] += 1
            fail = vid == "audioFail03"
            title = AUDIO_TITLES.get(vid, "Audio Clip")
            ext = "opus" if vid == "audioOpus01" else body.get("format")
            ITEMS.append({"polls": 0, "info": {"id": vid, "url": url, "title": title, "timestamp": time.time_ns(),
                          "status": "error" if fail else "finished", "msg": "Video unavailable" if fail else None,
                          "filename": None if fail else f"Channel/NA/{title} - [{vid}].{ext}", "download_type": "audio", "format": body.get("format")}})
            return self.send(200, {"status": "ok"})
        presets = body.get("ytdl_options_presets") or []
        if presets and "nopreset" in url:
            return self.text(400, "400: ytdl_options_presets must only contain configured preset names")
        if "refuse" in url: return self.send(200, {"status": "error", "msg": "Unsupported link"})
        if "silent" in url: return self.send(200, {"status": "ok"})
        vid = video_id(url)
        if vid in ARCHIVE and "redownload" not in presets:
            return self.send(200, {"status": "error", "msg": 'Already recorded in the download archive, so yt-dlp skipped it. '
                                   'To download it again, use a preset or override with "download_archive": null.'})
        ADDS[0] += 1
        fail = "fail" in url
        name = "../../Escaped Clip.mp4" if "escape" in url else ("Archived Clip.mp4" if vid in ARCHIVE else "Sub Folder/Test Clip.mp4")
        title = "Archived Clip" if vid in ARCHIVE else "Test Clip"
        if "fullwidth" in url:
            title = "Joy in a Troubled World | 13 December 2026 | Test"
            name = "Church, Somewhere/NA/Joy in a Troubled World \uff5c 13 December 2026 \uff5c Test - [fullwidthVd].mp4"
        ITEMS.append({"polls": 0, "info": {"id": vid or str(len(ITEMS)), "url": url, "title": title,
                      "timestamp": time.time_ns(), "status": "error" if fail else "finished", "msg": "Video unavailable" if fail else None,
                      "filename": None if fail else name, "download_type": "video", "format": body.get("format")}})
        self.send(200, {"status": "ok"})
    def do_GET(self):
        p = self.path.split("?")[0]
        if p == "/version": return self.send(200, {"version": "mock"})
        if p == "/adds": return self.send(200, {"count": ADDS[0]})
        if p == "/history":
            h = {"queue": [], "pending": [], "done": []}
            for i in ITEMS:
                h["done" if i["polls"] else "queue"].append(i["info"] if i["polls"] else {**i["info"], "status": "downloading", "filename": None})
                i["polls"] += 1
            return self.send(200, h)
        files = {"/download/" + i["info"]["filename"] for i in ITEMS if i["info"].get("filename")}
        if p == "/browses": return self.send(200, {"count": BROWSES[0]})
        if unquote(p) in files or p.endswith("/Escaped%20Clip.mp4"):
            b = b"placeholder video"; self.send_response(200); self.send_header("Content-Length", str(len(b))); self.end_headers(); return self.wfile.write(b)
        self.send(404, {"error": "Not found"})
    def send(self, code, obj):
        b = json.dumps(obj).encode(); self.send_response(code)
        self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def text(self, code, s):
        b = s.encode(); self.send_response(code)
        self.send_header("Content-Type", "text/plain"); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def log_message(self, *a): pass

HTTPServer(("127.0.0.1", 57191), H).serve_forever()
