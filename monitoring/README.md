# Monitoring

Prometheus, Grafana, and Alertmanager watch the stable and canary tracks of the coffee app.
The canary gate reads the per-track recording rules defined here to promote or roll back a
release.

## Metric contract

The app exposes `/metrics` on port 3000 in the Prometheus text format, with one histogram:

- `http_request_duration_seconds`, labelled `method`, `route`, and `status`, with the
  Prometheus client default buckets: 0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5,
  and 10 seconds.

`route` is the matched route template, such as `/orders/:id`, never the raw path, so label
cardinality stays bounded. `status` is the numeric HTTP status code. Request counts come from
the histogram's `_count` series, so the app needs no separate counter.

The app does not know which track it runs as. Prometheus adds `track="stable"` or
`track="canary"` from the scrape target.

[`app/metrics.js`](../app/metrics.js) implements the contract for the coffee app. A request no
route handles is labelled `route="unmatched"`, as the stand-in does, and scrapes of `/metrics`
are not counted.

## Scrape config

[`prometheus/prometheus.yml`](prometheus/prometheus.yml) scrapes every 15 seconds. The `app`
job reads `app-stable:3000` and `app-canary:3000`, the container names on the deploy host's
Docker network.

## Recording rules

[`prometheus/rules/recording.yml`](prometheus/rules/recording.yml) records one series per
track over a 1-minute window:

- `track:http_requests:rate1m`: requests per second.
- `track:http_request_errors:rate1m`: 5xx responses per second. A track with traffic but no
  5xx reports 0 rather than no series, so the canary always has a baseline to compare with.
- `track:http_request_error_ratio:rate1m`: the 5xx share of requests. 4xx responses are the
  client's error and do not count.
- `track:http_request_duration_seconds:p95_1m`: 95th percentile latency, in seconds.

## Alerts

[`prometheus/rules/alerts.yml`](prometheus/rules/alerts.yml):

- `AppHighErrorRatio`, critical: a track's 5xx ratio stays above 5% for 2 minutes.
- `AppHighLatencyP95`, warning: a track's p95 latency stays above 500ms for 5 minutes.
- `AppStableTargetDown`, critical: Prometheus cannot scrape the stable app for 1 minute. The
  canary target is absent between releases, so only stable is watched here. The canary gate
  judges the canary.

[`alertmanager/alertmanager.yml`](alertmanager/alertmanager.yml) groups alerts by name and
track and sends them, with resolutions, to Discord.

## Canary gate

[`scripts/canary_gate.py`](../scripts/canary_gate.py) decides each release once the canary
has served traffic. Over the analysis window (5 minutes by default) it takes each track's
request count and 5xx count as increases of the histogram's `_count` series, and its p95 from
the window's bucket rates, so every figure is weighted by requests. The 1-minute recording rules
feed the dashboard and alerts, but averaging them would turn one quiet minute's 0/0 into a NaN
window. The gate rolls the canary back when any rule fails:

- The canary's error ratio is above 5%, or more than 1 percentage point above stable's.
- The canary's p95 latency is above 500ms, or above stable's p95 plus 20% plus 25ms. The
  25ms slack keeps millisecond noise on a fast app from failing a release.
- The canary served fewer than 100 requests in the window, or has no data.

It exits 0 to promote, 1 to roll back, and 2 when it cannot decide, because Prometheus is
unreachable or stable has no baseline. The deploy job rolls back on any non-zero exit, so a
missing measurement never promotes a release. The decision also goes to the `decision` step
output and the job summary. Thresholds and the window are flags; `--help` lists them with their
defaults. The script needs Python 3.9 or newer and only the standard library.

Every canary reports under the same `track="canary"` label, so the window must not reach back
before the current canary started, or a recently rolled-back canary's errors count against it.
The deploy job therefore starts the canary, waits at least one full window, and only then runs
the gate.

```bash
scripts/canary_gate.py --prometheus http://localhost:9090 --window 5m
```

## Discord webhook

The webhook URL is a secret, so it never sits in the repository:

1. In Discord, open Server Settings, then Integrations, then Webhooks, create a webhook for
   the alerts channel, and copy its URL.
2. Store it as a repository secret. `gh` prompts for the value, so it stays out of shell
   history:

   ```bash
   gh secret set DISCORD_WEBHOOK_URL
   ```

3. The stack workflow passes it to `ansible/stack.yml`, which records it in the deploy
   directory's `.env` (mode 600). The Alertmanager container writes it at start to
   `/tmp/discord-webhook-url`, readable only by the container user, and the config reads it
   through `webhook_url_file`.
4. Check the route end to end. This deploys the stack and has each VM post a two-minute
   `PipelineTestAlert`, which Discord shows after the 30-second group wait and later marks
   resolved:

   ```bash
   gh workflow run stack.yml -f target=both -f test_alert=true
   ```

   On a VM, `scripts/send-test-alert.sh` sends one directly. `TEST_ALERT_MINUTES` sets its
   lifetime, and `ALERTMANAGER_URL` points it elsewhere.

The [canary release workflow](../.github/workflows/canary.yml) uses the same webhook: after every
canary it posts the outcome, so a rollback reaches Discord at once rather than when
`AppHighErrorRatio` fires two minutes in.

## Running the stack

Prometheus, Alertmanager, and Grafana run beside the app tracks in
[`deploy/compose.yml`](../deploy/compose.yml), published on each VM's loopback only. Deploy or
update them on both VMs with the stack workflow, which runs `ansible/stack.yml` on the runners
with the secrets:

```bash
gh workflow run stack.yml -f target=both
```

`GRAFANA_ADMIN_PASSWORD` must be a repository secret. Grafana applies it when its data volume is
first created; after that, change the password inside Grafana. Reach the UIs through an SSH
tunnel from the control node:

```bash
ssh -N -L 3000:127.0.0.1:3000 -L 9090:127.0.0.1:9090 -L 9093:127.0.0.1:9093 <ssh-user>@<vm-address>
```

Then open Grafana at <http://localhost:3000>, Prometheus at <http://localhost:9090>, and
Alertmanager at <http://localhost:9093>. The data source is provisioned from
[`grafana/provisioning/`](grafana/provisioning/).

## Dashboard

Grafana loads every file in [`grafana/dashboards/`](grafana/dashboards/) into a read-only
Coffee folder at start, so the repository is the only source of a dashboard. "Coffee app:
stable vs canary" shows, per track, with stable in green and canary in orange:

- requests per second, from `track:http_requests:rate1m`
- the 5xx error ratio, with a red line at the 5% ceiling the gate and `AppHighErrorRatio` use
- p95 latency, with a red line at the 500ms ceiling the gate and `AppHighLatencyP95` use
- whether Prometheus can scrape each track, and the alerts firing now

To change it, edit the JSON and redeploy the stack; edits made in Grafana's UI are refused.

## Checks

```bash
scripts/check-monitoring.sh
```

It validates the Prometheus config, runs the rule unit tests in
[`prometheus/tests/`](prometheus/tests/), validates the Alertmanager config, confirms that
critical canary alerts route to Discord, and checks that every dashboard panel uses the
provisioned data source and queries only series that `recording.yml` records. The Prometheus and
Alertmanager tools run inside the `prom/prometheus` and `prom/alertmanager` images that
[`deploy/compose.yml`](../deploy/compose.yml) pins, so local runs, CI, and the VMs use the same
versions, and a version bump there moves all three. Docker must be running.

The canary gate has its own unit tests, including runs against a fake Prometheus server:

```bash
python3 -m unittest discover -s tests -p 'test_*.py'
```
