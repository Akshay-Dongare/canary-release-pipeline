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

## Discord webhook

The webhook URL is a secret, so it never sits in the repository:

1. In Discord, open Server Settings, then Integrations, then Webhooks, create a webhook for
   the alerts channel, and copy its URL.
2. Store it as a repository secret. `gh` prompts for the value, so it stays out of shell
   history:

   ```bash
   gh secret set DISCORD_WEBHOOK_URL
   ```

3. The deploy writes it to `/etc/alertmanager/secrets/discord-webhook-url` inside the
   Alertmanager container, which the config reads through `webhook_url_file`.

## Checks

```bash
scripts/check-monitoring.sh
```

It validates the Prometheus config, runs the rule unit tests in
[`prometheus/tests/`](prometheus/tests/), validates the Alertmanager config, and confirms that
critical canary alerts route to Discord. Everything runs inside the pinned `prom/prometheus` and
`prom/alertmanager` images, so local and CI runs use the same tools. Docker must be running.
