"""Serve one PDF to a browser pane, and pass messages between it and Neovim."""
import json, mimetypes, os, queue, sys, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE, PDFJS = os.path.dirname(os.path.abspath(__file__)), sys.argv[1]
PORT, KEY = int(sys.argv[2]), sys.argv[3]
clients, latest, pdf = [], {}, b""


def say(**event):
    sys.stdout.write(json.dumps(event) + "\n")
    sys.stdout.flush()


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def reply(self, body, kind):
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def path_after_key(self):
        parts = self.path.split("?")[0].split("/", 2)
        return parts[2] if len(parts) == 3 and parts[1] == KEY else None

    def do_GET(self):
        path = self.path_after_key()
        if path == "":
            with open(os.path.join(HERE, "viewer.html"), "rb") as f:
                return self.reply(f.read(), "text/html; charset=utf-8")
        if path == "pdf":
            return self.reply(pdf, "application/pdf")
        if path == "events":
            return self.events()
        file = os.path.realpath(os.path.join(PDFJS, (path or "")[6:]))
        if path and path.startswith("pdfjs/") and file.startswith(PDFJS + os.sep) and os.path.isfile(file):
            kind = "text/javascript" if file.endswith("mjs") else "application/wasm" if file.endswith("wasm") else mimetypes.guess_type(file)[0]
            with open(file, "rb") as f:
                return self.reply(f.read(), kind or "application/octet-stream")
        self.send_error(404)

    def do_POST(self):
        if self.path_after_key() != "say":
            return self.send_error(404)
        event = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if "at" in event:
            latest["at"] = event
        say(**event)
        self.reply(b"", "text/plain")

    def events(self):
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        self.wfile.write(b"retry: 300\n\n")
        mine = queue.Queue()
        for event in latest.values():
            mine.put(event)
        clients.append(mine)
        say(panes=len(clients))
        try:
            while True:
                try:
                    event = json.dumps(mine.get(timeout=1))
                except queue.Empty:
                    event = "{}"
                self.wfile.write(f"data: {event}\n\n".encode())
                self.wfile.flush()
        except OSError:
            clients.remove(mine)
            say(panes=len(clients))


server = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
server.daemon_threads = True
threading.Thread(target=server.serve_forever, daemon=True).start()
for line in sys.stdin:
    event = json.loads(line)
    if "pdf" in event:
        with open(event["pdf"], "rb") as f:
            pdf = f.read()
        event = {"load": event["pdf"]}
    if "goto" not in event and "trace" not in event:
        latest[next(iter(event))] = event
    for each in list(clients):
        each.put(event)
