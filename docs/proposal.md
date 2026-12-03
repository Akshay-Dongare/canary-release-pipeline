# Project Proposal: Coffee App DevOps Pipeline

This proposal records the plan as of October 23, 2026, before the build. The
[README](https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/README.md) describes
the pipeline as it runs now.

Repository: <https://github.com/Akshay-Dongare/canary-release-pipeline>

## Author

Akshay Dongare owns the whole project and its focus, runtime monitoring.

## Application

The pipeline builds, tests, and deploys a small coffee ordering app: a REST API
with tests, mocked data, and order tracking, served on port 3000. The app's source arrives on
October 26, and the lint and test tools are pinned to its stack then.

## Focus: runtime monitoring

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

## Initial pipeline design

![Pipeline design: CI, release and staging, production canary, and runtime monitoring](proposal-pipeline.png)

Drawn in draw.io. The source is
[`docs/proposal-pipeline.drawio`](https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/docs/proposal-pipeline.drawio).

1. **CI.** Every pull request into `dev` runs lint, unit tests, and a container image build
   on a GitHub-hosted runner. Branch protection blocks the merge until they pass, and a
   failure is reported on the pull request.
2. **Release and staging.** Pushing a `release/x.y` branch cut from `dev` triggers the release
   workflow. It pushes the image to GitHub Container Registry tagged `x.y`, applies the
   Ansible playbook that configures the staging VM, deploys with Docker Compose, and runs
   smoke tests and a k6 load test. A pass opens the pull request from the release branch into
   `main`. A failure stops the release and notifies.
3. **Production.** Merging into `main` starts the canary beside the stable container. nginx
   sends it 10% of traffic, the monitoring stack measures both tracks, and the job promotes or
   rolls back the canary, then tags the release `vx.y`.
4. **Runtime monitoring.** Prometheus scrapes both tracks, recording rules compute error rate
   and p95 latency per track, Grafana shows them, and Alertmanager sends notifications. The
   canary decision in step 3 reads these recording rules.

The VMs are short-lived reservations on a shared VM host, whose firewall admits SSH only from the address that
clicked Connect for the reservation. A GitHub-hosted runner cannot reach them, so each VM runs
a self-hosted runner that connects out to GitHub, and deploy jobs run there with no inbound
port opened. The Ansible control node bootstraps both VMs over SSH: it installs Docker, opens
the app ports in nftables, and registers the runners.

## What the pipeline covers

- **GitHub Actions:** CI, release, and deploy workflows.
- **A linting step** and **a testing step:** the CI workflow, on every pull request.
- **Secret management through GitHub:** the registry token, runner registration token,
  webhook URL, and Grafana admin password are GitHub secrets.
- **An Ansible playbook that configures the staging VM:** the same playbook configures
  production.
- **Branch protection rules:** `main`, `dev`, and `release/*` require a pull request and block
  force pushes and deletion. CI checks become required once the CI workflow exists.
- **A release branch trigger:** the release workflow runs on push to `release/*`.
- **A deployment strategy:** canary releasing, gated on metrics.
- **Deployment in a container:** Docker Compose on both VMs, with images from GitHub
  Container Registry.

## Tools

GitHub Actions, GitHub Container Registry, Ansible, Docker and Docker Compose, nginx,
Prometheus, Grafana, Alertmanager, k6.

## Risks

- **VM reservations are ephemeral.** Hosts are reimaged and change address between
  reservations, so the playbook provisions from a fresh image and the runners re-register
  each time.
- **Only ports 22 and 3389 are open.** Grafana and Prometheus are reached through an SSH
  tunnel rather than a public port.
- **The app's stack is unknown until October 26.** The design names the lint and test stages
  but not their tools until then.
- **GitHub-hosted runners.** If the GitHub enterprise does not provide them for this
  repository, CI moves to the self-hosted runners too.
