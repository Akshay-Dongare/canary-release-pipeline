# Project Proposal: Coffee App DevOps Pipeline

A DevOps project, Fall 2026

Team: Akshay Dongare, a team of one

## Application

The pipeline builds, tests, and deploys a small coffee ordering app: a REST API
with tests, mocked data, and order tracking, served on port 3000. The app's source arrives on
October 26, and the lint and test tools are pinned to its stack then.

## Area of depth: robust runtime monitoring

Production releases go out as canaries, and runtime metrics decide whether each canary is
promoted or rolled back.

- **Instrumentation.** The app exposes a Prometheus `/metrics` endpoint with request counts
  and latency histograms, labelled by route, status code, and deployment track (`stable` or
  `canary`).
- **Monitoring stack.** Prometheus, Grafana, and Alertmanager run as containers beside the app
  on both VMs. Ansible deploys them, and their configuration is versioned in this repository:
  scrape targets, recording rules, alert rules, the Grafana data source, and dashboards.
- **Dashboards.** A provisioned Grafana dashboard compares stable and canary traffic, error
  rate, and p95 latency side by side.
- **Alerting.** Alert rules on error rate, p95 latency, and scrape target health route through
  Alertmanager to a webhook. The webhook URL is a GitHub secret.
- **Metrics-gated canary.** While nginx sends 10% of production traffic to the canary, a k6
  script drives load and the deploy job queries Prometheus over an analysis window. A canary
  whose error rate or p95 latency exceeds the stable track's by more than a set threshold is
  rolled back automatically. A canary within bounds is promoted to all traffic.

Success criterion: a deliberately faulty release is rolled back with no manual step, and the
rollback shows on the dashboard and as an alert.
