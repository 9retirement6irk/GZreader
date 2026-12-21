# A stand-in for the report feed: python3 feed.py <port> <log file> [seconds to wait before each answer] [part to refuse]
# (the last two for report_bar.lua: a slow feed shows the bar's parts; a refused part, what it says then)
import http.server, sys, json, time, re
WAIT = float(sys.argv[3]) if len(sys.argv) > 3 else 0
REFUSE = sys.argv[4] if len(sys.argv) > 4 else None
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        n = int(self.headers.get("Content-Length", 0)); b = self.rfile.read(n)
        try: d = json.loads(b)
        except Exception: d = {"raw": b[:200].decode("utf8", "replace")}
        with open(sys.argv[2], "a") as f:
            f.write("%s %s %s\n%s\n----\n" % (time.strftime("%H:%M:%S"), self.path, d.get("eventName"), d.get("eventContent")))
        if WAIT: time.sleep(WAIT)
        part = re.search(r"\((\d+)/\d+\)", str(d.get("eventName") or ""))
        if REFUSE and part and part.group(1) == REFUSE:
            self.send_response(403); self.send_header("Content-Type", "application/json"); self.end_headers(); self.wfile.write(b'{"ok":false}')
            return
        self.send_response(200); self.send_header("Content-Type", "application/json"); self.end_headers(); self.wfile.write(b'{"ok":true}')
    def log_message(self, *a): pass
http.server.HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
