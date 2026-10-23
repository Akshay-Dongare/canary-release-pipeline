"""Tests for scripts/canary_gate.py."""
import contextlib
import io
import json
import math
import os
import pathlib
import socket
import sys
import tempfile
import threading
import unittest
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from unittest import mock

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / "scripts"))

import canary_gate as gate  # noqa: E402

NAN = math.nan
LIMITS = gate.Thresholds()


def stats(requests=1200.0, error_ratio=0.0, p95=0.1):
    return gate.TrackStats(requests=requests, error_ratio=error_ratio, p95_seconds=p95)


class DecideTest(unittest.TestCase):
    def assert_decision(self, canary, stable, want, reason=None):
        code, reasons = gate.decide(canary, stable, LIMITS)
        self.assertEqual(code, want, reasons)
        if reason is None:
            self.assertEqual(reasons, [])
        else:
            self.assertTrue(any(reason in r for r in reasons), reasons)

    def test_canary_matching_stable_is_promoted(self):
        self.assert_decision(stats(), stats(), gate.PROMOTE)

    def test_error_ratio_above_ceiling_rolls_back(self):
        self.assert_decision(stats(error_ratio=0.2), stats(), gate.ROLLBACK, "ceiling")

    def test_error_ratio_increase_beyond_margin_rolls_back(self):
        self.assert_decision(stats(error_ratio=0.015), stats(), gate.ROLLBACK, "above stable")

    def test_error_ratio_increase_within_margin_is_promoted(self):
        self.assert_decision(stats(error_ratio=0.03), stats(error_ratio=0.025), gate.PROMOTE)

    def test_error_ratio_increase_at_margin_is_promoted(self):
        self.assert_decision(stats(error_ratio=0.01), stats(error_ratio=0.0), gate.PROMOTE)

    def test_p95_beyond_relative_margin_rolls_back(self):
        self.assert_decision(stats(p95=0.2), stats(p95=0.1), gate.ROLLBACK, "p95")

    def test_p95_within_relative_margin_is_promoted(self):
        self.assert_decision(stats(p95=0.14), stats(p95=0.1), gate.PROMOTE)

    def test_p95_above_ceiling_rolls_back_even_when_stable_is_as_slow(self):
        self.assert_decision(stats(p95=0.6), stats(p95=0.6), gate.ROLLBACK, "ceiling")

    def test_small_absolute_p95_differences_are_tolerated(self):
        self.assert_decision(stats(p95=0.02), stats(p95=0.002), gate.PROMOTE)

    def test_too_little_canary_traffic_rolls_back(self):
        self.assert_decision(stats(requests=50), stats(), gate.ROLLBACK, "traffic")

    def test_missing_canary_rolls_back(self):
        self.assert_decision(None, stats(), gate.ROLLBACK, "no canary")

    def test_nan_canary_error_ratio_rolls_back(self):
        self.assert_decision(stats(error_ratio=NAN), stats(), gate.ROLLBACK, "error ratio")

    def test_nan_canary_p95_rolls_back(self):
        self.assert_decision(stats(p95=NAN), stats(), gate.ROLLBACK, "p95")

    def test_missing_stable_cannot_decide(self):
        self.assert_decision(stats(), None, gate.UNDECIDED, "stable")

    def test_nan_stable_p95_cannot_decide(self):
        self.assert_decision(stats(), stats(p95=NAN), gate.UNDECIDED, "stable")


# Keys are matched against each query in order: 5xx counts, then p95, then request counts.
ERRORS, P95, REQUESTS = 'status=~"5.."', "_bucket", "_count"
HEALTHY = {
    ERRORS: {"stable": "0", "canary": "10"},
    P95: {"stable": "0.1", "canary": "0.11"},
    REQUESTS: {"stable": "6000", "canary": "5000"},
}
FAULTY = dict(HEALTHY, **{ERRORS: {"stable": "0", "canary": "1000"}})


class FakePrometheus:
    """Answers /api/v1/query with per-track values for the first key the query contains."""

    def __init__(self, values=None, status=200, body=None):
        self.values, self.status, self.body, self.queries = values or {}, status, body, []
        fake = self

        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                parsed = urllib.parse.urlparse(self.path)
                promql = urllib.parse.parse_qs(parsed.query).get("query", [""])[0]
                fake.queries.append(promql)
                payload = fake.body or fake.answer(promql)
                data = json.dumps(payload).encode()
                self.send_response(fake.status)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)

            def log_message(self, *args):
                pass

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.url = f"http://127.0.0.1:{self.server.server_address[1]}"
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def answer(self, promql):
        series = next((v for name, v in self.values.items() if name in promql), {})
        result = [{"metric": {"track": t}, "value": [0, v]} for t, v in series.items()]
        return {"status": "success", "data": {"resultType": "vector", "result": result}}

    def close(self):
        self.server.shutdown()
        self.server.server_close()


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


class CollectTest(unittest.TestCase):
    def test_collect_reads_each_track_over_the_window(self):
        fake = FakePrometheus(HEALTHY)
        self.addCleanup(fake.close)
        tracks = gate.collect(fake.url, "5m")
        self.assertEqual(tracks["stable"], gate.TrackStats(6000.0, 0.0, 0.1))
        self.assertEqual(tracks["canary"], gate.TrackStats(5000.0, 0.002, 0.11))
        self.assertEqual(len(fake.queries), 3)
        self.assertTrue(all("[5m]" in q for q in fake.queries), fake.queries)

    def test_queries_use_raw_counters_not_ratio_rules(self):
        fake = FakePrometheus(HEALTHY)
        self.addCleanup(fake.close)
        gate.collect(fake.url, "5m")
        self.assertTrue(all("http_request_duration_seconds_" in q for q in fake.queries), fake.queries)
        self.assertFalse(any("avg_over_time" in q or "track:" in q for q in fake.queries), fake.queries)

    def test_errors_over_requests_give_the_ratio(self):
        fake = FakePrometheus(FAULTY)
        self.addCleanup(fake.close)
        self.assertEqual(gate.collect(fake.url, "5m")["canary"].error_ratio, 0.2)

    def test_a_track_without_any_5xx_series_has_a_zero_ratio(self):
        values = dict(HEALTHY, **{ERRORS: {"canary": "10"}})
        fake = FakePrometheus(values)
        self.addCleanup(fake.close)
        self.assertEqual(gate.collect(fake.url, "5m")["stable"].error_ratio, 0.0)

    def test_a_track_with_no_requests_has_an_undefined_ratio(self):
        values = {ERRORS: {"stable": "0", "canary": "0"}, P95: {"stable": "0.1"}, REQUESTS: {"stable": "6000", "canary": "0"}}
        fake = FakePrometheus(values)
        self.addCleanup(fake.close)
        canary = gate.collect(fake.url, "5m")["canary"]
        self.assertEqual(canary.requests, 0.0)
        self.assertTrue(math.isnan(canary.error_ratio))
        self.assertTrue(math.isnan(canary.p95_seconds))

    def test_nan_values_parse_as_nan(self):
        values = dict(HEALTHY, **{P95: {"stable": "0.1", "canary": "NaN"}})
        fake = FakePrometheus(values)
        self.addCleanup(fake.close)
        self.assertTrue(math.isnan(gate.collect(fake.url, "5m")["canary"].p95_seconds))

    def test_a_track_without_traffic_is_absent(self):
        values = {k: {"stable": v["stable"]} for k, v in HEALTHY.items()}
        fake = FakePrometheus(values)
        self.addCleanup(fake.close)
        self.assertNotIn("canary", gate.collect(fake.url, "5m"))


class MainTest(unittest.TestCase):
    def run_main(self, *argv):
        with tempfile.TemporaryDirectory() as tmp:
            outputs, summary = pathlib.Path(tmp, "outputs"), pathlib.Path(tmp, "summary")
            env = {"GITHUB_OUTPUT": str(outputs), "GITHUB_STEP_SUMMARY": str(summary)}
            stdout, stderr = io.StringIO(), io.StringIO()
            with mock.patch.dict(os.environ, env), contextlib.redirect_stdout(stdout), \
                    contextlib.redirect_stderr(stderr):
                code = gate.main(list(argv))
            read = lambda p: p.read_text() if p.exists() else ""  # noqa: E731
            return code, read(outputs), read(summary), stdout.getvalue(), stderr.getvalue()

    def serve(self, values=None, **kwargs):
        fake = FakePrometheus(values, **kwargs)
        self.addCleanup(fake.close)
        return fake.url

    def test_healthy_canary_is_promoted(self):
        code, outputs, summary, stdout, _ = self.run_main("--prometheus", self.serve(HEALTHY))
        self.assertEqual(code, gate.PROMOTE)
        self.assertIn("decision=promote", outputs)
        self.assertIn("Decision: promote", summary)
        self.assertIn("canary: 5000 requests", stdout)

    def test_faulty_canary_is_rolled_back_with_reasons(self):
        code, outputs, summary, _, _ = self.run_main("--prometheus", self.serve(FAULTY))
        self.assertEqual(code, gate.ROLLBACK)
        self.assertIn("decision=rollback", outputs)
        self.assertIn("above the 5.00% ceiling", summary)

    def test_thresholds_come_from_flags(self):
        code, _, _, _, _ = self.run_main("--prometheus", self.serve(FAULTY), "--max-error-ratio", "0.5",
                                         "--max-error-ratio-increase", "0.5")
        self.assertEqual(code, gate.PROMOTE)

    def test_unreachable_prometheus_cannot_decide(self):
        url = f"http://127.0.0.1:{free_port()}"
        code, outputs, _, _, stderr = self.run_main("--prometheus", url)
        self.assertEqual(code, gate.UNDECIDED)
        self.assertIn("decision=undecided", outputs)
        self.assertIn(f"cannot reach Prometheus at {url}", stderr)

    def test_rejected_query_cannot_decide(self):
        url = self.serve(status=400, body={"status": "error", "error": "parse error at char 1"})
        code, _, _, _, stderr = self.run_main("--prometheus", url)
        self.assertEqual(code, gate.UNDECIDED)
        self.assertIn("parse error at char 1", stderr)

    def test_invalid_window_is_a_usage_error(self):
        with contextlib.redirect_stderr(io.StringIO()) as stderr, self.assertRaises(SystemExit) as exit_:
            gate.main(["--window", "5 minutes"])
        self.assertEqual(exit_.exception.code, 2)
        self.assertIn("such as 5m", stderr.getvalue())


if __name__ == "__main__":
    unittest.main()
