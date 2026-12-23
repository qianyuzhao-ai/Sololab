"""Loopback pages for SoloLab ACP browser acceptance. No browser control."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from secrets import randbelow, token_hex
from time import sleep
from urllib.parse import parse_qs, urlsplit

root = "/" + token_hex(8)
form = """<title>Lab A</title>
<form action="result">
<label>Name<input name="name" required></label>
<label>Color<select name="color"><option>Red<option>Blue</select></label>
<div style="height:150vh"></div><button>Verify</button></form>"""


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        url = urlsplit(self.path)
        if url.path == "/favicon.ico":
            self.send_response(204)
            self.end_headers()
            return
        if url.path == root + "/a":
            print("Opened: a", flush=True)
            body = form
        elif url.path == root + "/result":
            if parse_qs(url.query) != {"name": ["Solo"], "color": ["Blue"]}:
                return self.send_error(400)
            value = token_hex(5)
            print("Form passed:", value, flush=True)
            body = f"<title>Lab Result</title><h1>{value}</h1>"
        elif url.path == root + "/b":
            value = f"{randbelow(1000000):06d}"
            print("Canvas:", value, flush=True)
            body = f"""<title>Lab B</title><canvas width="500" height="200"></canvas>
<script>const ctx=document.querySelector('canvas').getContext('2d');
ctx.font='bold 90px monospace';ctx.fillText('{value}',30,120)</script>"""
        elif url.path in (root + "/slow", root + "/hold"):
            label = url.query if url.query in ("stop", "exit", "revoke") else url.path.split("/")[-1]
            print("Started:", label, flush=True)
            # Cancelling ACP detaches the tool. Chrome may still finish the
            # navigation before it accepts the next connection.
            sleep({"slow": 6, "stop": 12}.get(label, 60))
            body = "<title>Late response</title>"
        elif url.path == root + "/redirect":
            self.send_response(302)
            self.send_header("Location", root + "/dialog")
            self.end_headers()
            return
        elif url.path == root + "/dialog":
            body = """<title>Lab Dialog</title>
<button onclick="if(confirm('Continue local test?')) location.href='confirmed'">Continue</button>"""
        elif url.path == root + "/confirmed":
            value = token_hex(5)
            print("Confirmed:", value, flush=True)
            body = f"<title>Lab Confirmed</title><h1>{value}</h1>"
        elif url.path == root + "/revoked":
            print("WARNING: received request after revocation", flush=True)
            body = "<title>Unexpected access</title>"
        else:
            return self.send_error(404)
        data = body.encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        try:
            self.wfile.write(data)
        except (BrokenPipeError, ConnectionResetError):
            # The timeout and stop scenarios intentionally abandon a request.
            pass


if __name__ == "__main__":
    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        print(f"http://127.0.0.1:{server.server_port}{root}", flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass
