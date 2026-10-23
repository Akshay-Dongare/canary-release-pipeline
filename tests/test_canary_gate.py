"""Tests for scripts/canary_gate.py."""
import math
import pathlib
import sys
import unittest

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


if __name__ == "__main__":
    unittest.main()
