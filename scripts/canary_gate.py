#!/usr/bin/env python3
"""Decide whether a canary release is promoted or rolled back from Prometheus metrics.

Exit codes: 0 promote, 1 roll back, 2 cannot decide. The deploy job rolls back on any non-zero.
"""
from __future__ import annotations

import argparse
import json
import math
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass, fields

PROMOTE, ROLLBACK, UNDECIDED = 0, 1, 2
DECISIONS = {PROMOTE: "promote", ROLLBACK: "rollback", UNDECIDED: "undecided"}
WINDOW = re.compile(r"^([1-9][0-9]*)([smh])$")
UNIT_SECONDS = {"s": 1, "m": 60, "h": 3600}


@dataclass(frozen=True)
class Thresholds:
    max_error_ratio: float = 0.05
    max_error_ratio_increase: float = 0.01
    max_p95_seconds: float = 0.5
    max_p95_increase: float = 0.2
    p95_slack_seconds: float = 0.025
    min_requests: float = 100


THRESHOLD_HELP = {
    "max_error_ratio": "canary 5xx ratio ceiling",
    "max_error_ratio_increase": "largest allowed rise in 5xx ratio over stable, as a ratio",
    "max_p95_seconds": "canary p95 latency ceiling, in seconds",
    "max_p95_increase": "largest allowed rise in p95 latency over stable, as a fraction",
    "p95_slack_seconds": "extra p95 latency tolerated over stable, in seconds",
    "min_requests": "fewest canary requests in the window that can be judged",
}


@dataclass(frozen=True)
class TrackStats:
    requests: float
    error_ratio: float
    p95_seconds: float

    def complete(self) -> bool:
        return not any(math.isnan(v) for v in (self.requests, self.error_ratio, self.p95_seconds))


def pct(ratio: float) -> str:
    return f"{ratio:.2%}"


def points(ratio: float) -> str:
    return f"{ratio * 100:.2f}"


def ms(seconds: float) -> str:
    return f"{seconds * 1000:.0f}ms"


def decide(canary: TrackStats | None, stable: TrackStats | None, limits: Thresholds) -> tuple[int, list[str]]:
    """Return the exit code and the reasons behind a rollback or an undecided result."""
    if stable is None or not stable.complete():
        return UNDECIDED, ["stable has no complete baseline in the window, so the canary cannot be judged"]
    if canary is None:
        return ROLLBACK, ["no canary traffic was recorded in the window"]

    reasons = []
    if math.isnan(canary.requests) or canary.requests < limits.min_requests:
        reasons.append(
            f"canary served {canary.requests:.0f} requests, below the {limits.min_requests:.0f} needed to judge its traffic"
        )

    if math.isnan(canary.error_ratio):
        reasons.append("canary error ratio is undefined")
    else:
        if canary.error_ratio > limits.max_error_ratio:
            reasons.append(
                f"canary error ratio {pct(canary.error_ratio)} is above the {pct(limits.max_error_ratio)} ceiling"
            )
        increase = canary.error_ratio - stable.error_ratio
        if increase > limits.max_error_ratio_increase:
            reasons.append(
                f"canary error ratio is {points(increase)} points above stable, "
                f"more than the {points(limits.max_error_ratio_increase)} allowed"
            )

    if math.isnan(canary.p95_seconds):
        reasons.append("canary p95 latency is undefined")
    else:
        if canary.p95_seconds > limits.max_p95_seconds:
            reasons.append(
                f"canary p95 latency {ms(canary.p95_seconds)} is above the {ms(limits.max_p95_seconds)} ceiling"
            )
        allowed = stable.p95_seconds * (1 + limits.max_p95_increase) + limits.p95_slack_seconds
        if canary.p95_seconds > allowed:
            reasons.append(
                f"canary p95 latency {ms(canary.p95_seconds)} is above the {ms(allowed)} "
                f"allowed from stable's {ms(stable.p95_seconds)}"
            )

    return (ROLLBACK if reasons else PROMOTE), reasons


class PrometheusError(Exception):
    pass


def window_seconds(window: str) -> int:
    match = WINDOW.match(window)
    if not match:
        raise argparse.ArgumentTypeError(f"window '{window}' is not a Prometheus duration such as 5m")
    return int(match.group(1)) * UNIT_SECONDS[match.group(2)]


def query(base_url: str, promql: str, timeout: float = 10.0) -> dict[str, float]:
    """Run an instant query and map each result's track label to its value."""
    url = f"{base_url.rstrip('/')}/api/v1/query?{urllib.parse.urlencode({'query': promql})}"
    try:
        with urllib.request.urlopen(url, timeout=timeout) as response:
            body = json.load(response)
    except urllib.error.HTTPError as err:
        try:
            body = json.load(err)
        except ValueError:
            raise PrometheusError(f"Prometheus at {base_url} answered HTTP {err.code}") from err
    except (urllib.error.URLError, OSError, ValueError) as err:
        raise PrometheusError(f"cannot reach Prometheus at {base_url}: {err}") from err
    if body.get("status") != "success":
        raise PrometheusError(f"Prometheus rejected {promql!r}: {body.get('error', 'no error given')}")
    return {s["metric"].get("track", ""): float(s["value"][1]) for s in body["data"]["result"]}


COUNT = 'http_request_duration_seconds_count{{job="app"{extra}}}[{window}]'
REQUESTS_QUERY = "sum by (track) (increase(" + COUNT + "))"
# A track with no 5xx series is absent here and counts as 0 errors in collect().
ERRORS_QUERY = "sum by (track) (increase(" + COUNT.replace("{extra}", ', status=~"5.."') + "))"
P95_QUERY = (
    'histogram_quantile(0.95, sum by (track, le) '
    '(rate(http_request_duration_seconds_bucket{{job="app"}}[{window}])))'
)


def collect(base_url: str, window: str) -> dict[str, TrackStats]:
    """Judge each track over the whole window from the raw counters, weighted by requests.

    Averaging the 1-minute ratio rules would turn one quiet minute's 0/0 into a NaN window.
    """
    window_seconds(window)
    requests = query(base_url, REQUESTS_QUERY.format(extra="", window=window))
    errors = query(base_url, ERRORS_QUERY.format(window=window))
    p95 = query(base_url, P95_QUERY.format(window=window))
    return {
        track: TrackStats(n, errors.get(track, 0.0) / n if n > 0 else math.nan, p95.get(track, math.nan))
        for track, n in requests.items()
        if track in ("stable", "canary")
    }


def report(window: str, tracks: dict[str, TrackStats], code: int, reasons: list[str]) -> str:
    lines = [f"Canary analysis over {window}"]
    for track in ("stable", "canary"):
        s = tracks.get(track)
        detail = "no data" if s is None else (
            f"{s.requests:.0f} requests, error ratio {pct(s.error_ratio)}, p95 {ms(s.p95_seconds)}"
        )
        lines.append(f"- {track}: {detail}")
    lines.append(f"Decision: {DECISIONS[code]}")
    lines.extend(f"- {reason}" for reason in reasons)
    return "\n".join(lines)


def append(variable: str, text: str) -> None:
    path = os.environ.get(variable)
    if path:
        with open(path, "a", encoding="utf-8") as f:
            f.write(text + "\n")


def parse_args(argv: list[str] | None) -> argparse.Namespace:
    defaults = Thresholds()
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0], epilog=__doc__.splitlines()[2])
    parser.add_argument("--prometheus", default=os.environ.get("PROMETHEUS_URL", "http://localhost:9090"),
                        help="Prometheus base URL, or PROMETHEUS_URL (default: %(default)s)")
    parser.add_argument("--window", default="5m", type=lambda w: window_seconds(w) and w,
                        help="analysis window as a Prometheus duration (default: %(default)s)")
    for field in fields(Thresholds):
        parser.add_argument(f"--{field.name.replace('_seconds', '').replace('_', '-')}",
                            dest=field.name, type=float, default=getattr(defaults, field.name),
                            metavar="N", help=f"{THRESHOLD_HELP[field.name]} (default: %(default)s)")
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    limits = Thresholds(**{f.name: getattr(args, f.name) for f in fields(Thresholds)})
    try:
        tracks = collect(args.prometheus, args.window)
    except PrometheusError as err:
        print(f"::error::{err}. The canary is undecided, so the deploy job rolls it back.", file=sys.stderr)
        append("GITHUB_OUTPUT", f"decision={DECISIONS[UNDECIDED]}")
        return UNDECIDED
    code, reasons = decide(tracks.get("canary"), tracks.get("stable"), limits)
    text = report(args.window, tracks, code, reasons)
    print(text)
    append("GITHUB_OUTPUT", f"decision={DECISIONS[code]}")
    append("GITHUB_STEP_SUMMARY", text)
    return code


if __name__ == "__main__":
    sys.exit(main())
