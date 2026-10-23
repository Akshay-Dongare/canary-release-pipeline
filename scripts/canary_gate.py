"""Decide whether a canary release is promoted or rolled back from Prometheus metrics.

Exit codes: 0 promote, 1 roll back, 2 cannot decide. The deploy job rolls back on any non-zero.
"""
from __future__ import annotations

import math
from dataclasses import dataclass

PROMOTE, ROLLBACK, UNDECIDED = 0, 1, 2


@dataclass(frozen=True)
class Thresholds:
    max_error_ratio: float = 0.05
    max_error_ratio_increase: float = 0.01
    max_p95_seconds: float = 0.5
    max_p95_increase: float = 0.2
    p95_slack_seconds: float = 0.025
    min_requests: float = 100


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
