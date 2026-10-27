"""Stand-in for the coffee app that honours the monitoring metric contract.

X-Served-By carries STANDIN_NAME, or the container hostname, and X-Version the image's
STANDIN_VERSION. FAIL_RATIO makes that share of /coffees requests return 500, and
LATENCY_SECONDS delays every response. Like an app without graceful shutdown, it exits at
once on SIGTERM, dropping requests still in flight.
"""
import json
import os
import signal
import socket
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

NAME = os.environ.get("STANDIN_NAME") or socket.gethostname()
VERSION = os.environ.get("STANDIN_VERSION", "0.0.0")
FAIL_RATIO = float(os.environ.get("FAIL_RATIO", "0"))
LATENCY_SECONDS = float(os.environ.get("LATENCY_SECONDS", "0"))
BUCKETS = (0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10)
COFFEES = [{"id": 1, "name": "Latte", "price": 5}, {"id": 2, "name": "Espresso", "price": 3},
           {"id": 3, "name": "Cappuccino", "price": 4}]

lock = threading.Lock()
served = 0
series = {}  # (method, route, status) -> [per-bucket counts, sum, count]


def observe(method, route, status, seconds):
    with lock:
        entry = series.setdefault((method, route, str(status)), [[0] * len(BUCKETS), 0.0, 0])
        for i, bound in enumerate(BUCKETS):
            if seconds <= bound:
                entry[0][i] += 1
        entry[1] += seconds
        entry[2] += 1


def should_fail():
    """Fail an exact FAIL_RATIO share of requests, spread evenly."""
    global served
    with lock:
        served += 1
        return int(served * FAIL_RATIO) > int((served - 1) * FAIL_RATIO)


def metrics_text():
    lines = ["# HELP http_request_duration_seconds HTTP request latency.",
             "# TYPE http_request_duration_seconds histogram"]
    with lock:
        for (method, route, status), (buckets, total, count) in sorted(series.items()):
            labels = f'method="{method}",route="{route}",status="{status}"'
            for bound, n in zip(BUCKETS, buckets):
                lines.append(f'http_request_duration_seconds_bucket{{{labels},le="{bound}"}} {n}')
            lines.append(f'http_request_duration_seconds_bucket{{{labels},le="+Inf"}} {count}')
            lines.append(f"http_request_duration_seconds_sum{{{labels}}} {total}")
            lines.append(f"http_request_duration_seconds_count{{{labels}}} {count}")
    return "\n".join(lines) + "\n"


class Handler(BaseHTTPRequestHandler):
    def reply(self, status, body, content_type="application/json"):
        data = body.encode()
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("X-Served-By", NAME)
        self.send_header("X-Version", VERSION)
        self.end_headers()
        self.wfile.write(data)

    def handle_app(self, method):
        start = time.monotonic()
        time.sleep(LATENCY_SECONDS)
        if method == "GET" and self.path == "/coffees":
            route = "/coffees"
            status, body = (500, '{"error":"injected failure"}') if should_fail() else (200, json.dumps(COFFEES))
        elif method == "POST" and self.path == "/order":
            route = "/order"
            status, body = self.order()
        else:
            route, status, body = "unmatched", 404, '{"error":"not found"}'
        self.reply(status, body)
        observe(method, route, status, time.monotonic() - start)

    # Like the app's POST /order: a known coffeeId is placed, anything else is refused.
    def order(self):
        length = int(self.headers.get("Content-Length") or 0)
        try:
            request = json.loads(self.rfile.read(length) or b"{}")
        except ValueError:
            request = {}
        coffee = next((c for c in COFFEES if c["id"] == request.get("coffeeId")), None)
        if coffee is None:
            return 400, '{"error":"Invalid coffee ID"}'
        quantity = request.get("quantity")
        return 201, json.dumps({"coffeeName": coffee["name"], "quantity": quantity,
                                "total": coffee["price"] * quantity if isinstance(quantity, int) else None})

    def do_GET(self):
        if self.path == "/metrics":
            self.reply(200, metrics_text(), "text/plain; version=0.0.4")
        elif self.path == "/health":
            self.reply(200, '{"status":"ok"}')
        else:
            self.handle_app("GET")

    def do_POST(self):
        self.handle_app("POST")

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, lambda *_: os._exit(0))
    ThreadingHTTPServer(("0.0.0.0", 3000), Handler).serve_forever()
