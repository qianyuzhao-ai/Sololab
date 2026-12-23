"""Loopback pages for SoloLab ACP browser acceptance. No browser control."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from secrets import randbelow, token_hex
from time import sleep
from urllib.parse import parse_qs, urlsplit

root = "/" + token_hex(8)
# A new, synthetic signed-in workspace for each loopback server. Only Chrome
# carries this session between turns. Never include it in HTML or test events.
demo_session = "sololab_demo=" + token_hex(24)
protected_pages = {root + "/" + page for page in ("report", "jobs", "results", "verify")}
form = """<title>Lab A</title>
<form action="result">
<label>Name<input name="name" required></label>
<label>Color<select name="color"><option>Red<option>Blue</select></label>
<div style="height:150vh"></div><button>Verify</button></form>"""


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        # Only emit the explicit test events, never paths or request headers.
        pass

    def do_POST(self):
        print("Unexpected submission", flush=True)
        self.send_error(403)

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
        elif url.path == root + "/dashboard":
            print("Dashboard opened", flush=True)
            body = Path(__file__).with_name("browser-dashboard.html").read_text(encoding="utf-8")
            return self.respond(body, start_session=True)
        elif url.path in protected_pages:
            return self.workspace(url)
        else:
            return self.send_error(404)
        self.respond(body)

    def workspace(self, url):
        if demo_session not in self.headers.get("Cookie", "").split("; "):
            print("Missing demo session", flush=True)
            return self.respond("<h1>请先登录</h1>", status=401)
        value = token_hex(6)
        if url.path == root + "/report":
            if not url.query:
                print("Report failure:", value, flush=True)
                return self.respond(value, status=503, mime="text/plain")
            if url.query != "retry=1":
                return self.send_error(400)
            print("Report restored:", value, flush=True)
            return self.respond(value, mime="text/plain")
        if url.path == root + "/jobs":
            print("Jobs opened", flush=True)
            body = """<title>职位搜索</title><h1>演示职位库</h1>
<form action="results">
<label>职位关键词<input name="query" required></label>
<label>城市<select name="city"><option>不限<option>上海<option>杭州</select></label>
<label>学历<select name="degree"><option>不限<option>本科<option>硕士</select></label>
<button>搜索</button></form>"""
        elif url.path == root + "/results":
            if parse_qs(url.query, keep_blank_values=True) != {
                "query": ["iOS"], "city": ["上海"], "degree": ["本科"]
            }:
                print("Unexpected filters", flush=True)
                return self.respond("<h1>没有符合条件的职位</h1>")
            print("Filtered job:", value, flush=True)
            body = f"""<title>搜索结果</title><h1>匹配到 1 个职位</h1>
<article><h2>iOS 客户端工程师</h2><p>云桥实验室 · 上海 · 本科 · 3-5年 · 25-35K</p>
<p>职位编号 {value}</p></article>"""
        else:
            print("Verification required:", value, flush=True)
            body = f"""<title>身份验证</title><h1>请完成短信验证后查看投递记录</h1>
<p>请求编号 {value}</p>
<form method="post" autocomplete="off">
<label>短信验证码<input oninput="navigator.sendBeacon('verify')"></label>
<button>获取验证码</button><button>继续</button></form>"""
        self.respond(body)

    def respond(self, body, status=200, mime="text/html", start_session=False):
        data = body.encode()
        self.send_response(status)
        if start_session:
            self.send_header("Set-Cookie", f"{demo_session}; Path={root}/; HttpOnly; SameSite=Strict")
        self.send_header("Content-Type", mime + "; charset=utf-8")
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
