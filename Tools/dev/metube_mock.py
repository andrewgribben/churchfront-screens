#!/usr/bin/env python3
"""A stand-in MeTube server for testing the app's download from a link.

  python3 Tools/dev/metube_mock.py            # serves on 127.0.0.1:57191
  <app> -metubeAddress http://127.0.0.1:57191

Answers the requests the app makes (add, history, version, download/<file>) in MeTube's JSON shapes. A download
is listed as queued on the first history request after it is added and as done from the second. A link with
"refuse" in it is turned down by add; one with "fail" finishes with an error; one with "escape" finishes with a
file name that points outside the download folder. The "video" is a few placeholder bytes.
"""
import json, time
from http.server import BaseHTTPRequestHandler, HTTPServer

ITEMS = []   # each: {"info": {...}, "polls": n}

class H(BaseHTTPRequestHandler):
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
        url = body.get("url", "")
        if self.path != "/add": return self.send(404, {})
        if "refuse" in url: return self.send(200, {"status": "error", "msg": "Unsupported link"})
        fail = "fail" in url
        name = "../../Escaped Clip.mp4" if "escape" in url else "Sub Folder/Test Clip.mp4"
        ITEMS.append({"polls": 0, "info": {"url": url, "title": "Test Clip", "timestamp": time.time_ns(),
                      "status": "error" if fail else "finished", "msg": "Video unavailable" if fail else None,
                      "filename": None if fail else name, "format": body.get("format")}})
        self.send(200, {"status": "ok"})
    def do_GET(self):
        p = self.path.split("?")[0]
        if p == "/version": return self.send(200, {"version": "mock"})
        if p == "/history":
            h = {"queue": [], "pending": [], "done": []}
            for i in ITEMS:
                h["done" if i["polls"] else "queue"].append(i["info"] if i["polls"] else {**i["info"], "status": "downloading", "filename": None})
                i["polls"] += 1
            return self.send(200, h)
        if p == "/download/Sub%20Folder/Test%20Clip.mp4" or p.endswith("/Escaped%20Clip.mp4"):
            b = b"placeholder video"; self.send_response(200); self.send_header("Content-Length", str(len(b))); self.end_headers(); return self.wfile.write(b)
        self.send(404, {"error": "Not found"})
    def send(self, code, obj):
        b = json.dumps(obj).encode(); self.send_response(code)
        self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def log_message(self, *a): pass

HTTPServer(("127.0.0.1", 57191), H).serve_forever()
