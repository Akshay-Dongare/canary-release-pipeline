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
