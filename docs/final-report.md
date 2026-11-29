# Final Report: Coffee App DevOps Pipeline

A DevOps project, Fall 2026

Repository: <https://github.com/Akshay-Dongare/canary-release-pipeline>

Team: Akshay Dongare, the team's one member. Area of depth: Robust Runtime
Monitoring.

## Summary of Project

This project is a CI/CD pipeline for a coffee ordering app, a small Express API on
port 3000 with `GET /coffees`, `POST /order`, and `GET /orders`. Every change goes through
lint, tests, and an image build. Every release goes through a staging deploy with smoke and
load tests, then reaches production as a canary beside the stable track, or as the only track
when production is empty. Prometheus metrics, not a person, decide whether the canary is
promoted to all traffic or rolled back. Grafana shows both tracks side by side, and
Alertmanager and the release jobs post to Discord.

The pipeline met the proposal's success criterion with the real app, with one difference: a
release slowed by 100 ms passed staging, the canary gate rolled it back with no manual step,
the dashboard showed the slow canary, and its fix was promoted. The rollback's notice was the
canary job's Discord post rather than an alert, since its p95 stayed under the alert threshold.
The same path took a bug fix in the app to production as release 0.1.3, and rolled back a second
slowed release, 0.1.4, before its revert was promoted ([Results](#results)).

## Area(s) of Depth

Robust Runtime Monitoring is the team's one area of depth. It is owned by Akshay Dongare, who did all of it. Piece by piece:

- **Instrumentation.** Added `/metrics` to the app: one request-duration histogram labelled by
  method, route template, and status. Unmatched paths share one route label, and `/metrics` and
  `/health` are answered before the timer starts, so scans and scrapes neither grow nor pollute
  the series ([#27], [#116]).
- **Metrics pipeline.** Set up Prometheus to scrape both tracks and take the track label from the
  scrape target, so one image runs on either, and wrote the recording rules that compute request
  rate, error ratio, and p95 latency per track for the dashboard and the alerts ([#43], [#45]).
- **Metrics-gated canary.** Wrote and tested the script that reads raw counters over the whole
  analysis window and decides each release: promote, roll back, or undecided, which the deploy
  job treats as a rollback. It compares the canary with stable and with absolute ceilings ([#47],
  [#48], [#57], [#58], [#31]).
- **Dashboard and alerts.** Provisioned the Grafana dashboard as code to show both tracks side by
  side, and wrote the three Prometheus alert rules that reach Discord through Alertmanager, with a
  test alert that proves the route end to end ([#29], [#30], [#44], [#46], [#60]).

The results are under [Results](#results): the gate rolled back both releases slowed by 100 ms,
0.1.1 and 0.1.4, and promoted their reverts and a bug fix in the app, 0.1.3. Before the coffee app
arrived, drills on production rolled a stand-in back on error ratio alone and on p95 alone.

## Link(s) to Commits

Every commit other than Dependabot's is by Akshay Dongare ([commits by Akshay-Dongare][commits]).
These six build the area of depth, Robust Runtime Monitoring, in the order the data flows: the app
measures each request, Prometheus aggregates it per track, the canary gate turns the numbers into
a decision, and alert rules watch the running release.

- [`98e2a66`][commit-metrics] "feat(app): record request durations and serve /metrics": one
  request-duration histogram labelled by method, route template, and status. A request no route
  handles is labelled `unmatched`, so random paths cannot grow the series count, and scrapes are
  not counted ([#116]).
- [`b82d874`][commit-rules] "feat(monitoring): add per-track recording rules": request rate, 5xx
  rate, error ratio, and p95 latency per track, and a track with traffic but no errors reports 0
  rather than no series. They feed the dashboard and the alert rules ([#45]).
- [`590ae21`][commit-decide] "feat(canary): decide promotion from canary and stable metrics": the
  gate rolls back when the canary's error ratio or p95 latency passes an absolute ceiling or a
  margin over stable, when it served too little traffic to judge, or when its data is missing
  ([#48]).
- [`03b1736`][commit-query] "feat(canary): query prometheus and report the decision": the gate
  queries Prometheus over the analysis window and writes each track's numbers and every rollback
  reason to the job summary. An unreachable Prometheus leaves the canary undecided, and the
  deploy job rolls back an undecided canary ([#48]).
- [`c528b3e`][commit-raw] "fix(canary): judge the window from raw counters, weighted by
  requests": averaging the one-minute ratios let a single quiet minute's 0/0 make the whole
  window undefined, so the gate now takes each track's request and 5xx counts as increases over
  the window, and p95 from the window's bucket rates ([#58]).
- [`07f5f05`][commit-alerts] "feat(monitoring): alert on error ratio, p95 latency, and a down
  stable target": a 5xx ratio above 5% for two minutes and an unreachable stable target for a
  minute are critical, and p95 above 500 ms for five minutes is a warning ([#46]).

The effort in the area of depth goes beyond these commits: the stack, the dashboard, and the
Discord route, described under Runtime monitoring below, complete it. Before the coffee app
arrived, drills on production with a stand-in that could fail or slow down on demand rolled the
canary back on error ratio alone ([run][run-drill-5xx]) and on p95 alone, and promoted healthy
releases ([#61], [#62], [#79], [#80]). With the app, the gate rolled back 0.1.1 and 0.1.4 on p95
and promoted 0.1.2, 0.1.3, and 0.1.5 ([#31], [#122], [#123], [#165], [#166], [#167]).

## The pipeline

![The pipeline as built: CI, release and staging, production canary, and runtime monitoring](pipeline.png)

The figure is drawn in draw.io; its source is [`pipeline.drawio`](pipeline.drawio). The
proposal's original design is kept in [`proposal-pipeline.png`](proposal-pipeline.png).

### CI

The [CI workflow](../.github/workflows/ci.yml) runs on every pull request into `dev` and
`release/*` and on every push to them, in three jobs that each wait for the one before:

- **Lint** runs actionlint on the workflows, ShellCheck on every tracked shell script, yamllint,
  and ansible-lint, each in a container pinned to the version used locally, then ESLint 10 on
  the app with security, unsanitized-DOM, and SonarJS rules.
- **Test** runs the app's Jest tests, then every pipeline suite: the release version rules, the
  release scripts, the Discord notifier, the GitHub API calls, the smoke test, a real k6 run,
  the canary gate's unit tests, the test alert script, the suite runner, the monitoring rules
  through promtool, and the canary routing test, which runs real nginx in front of stable and
  canary containers of the stand-in app and checks no request is dropped while the weights
  change. Each suite writes its result and output to the job summary, with pass and fail
  counts for every suite that prints them, which is all but the canary gate's unit tests and
  the monitoring check.
- **Build** builds the app's image and checks it: a two-stage Dockerfile, then, by running the
  image, a non-root user, a health check that fails while nothing listens and passes once the
  app runs, and no dev packages or tests inside.

Branch protection on `main`, `dev`, and `release/*` requires a pull request with all three
jobs passing on a branch that is up to date with its base, applies to administrators, and
blocks force pushes and deletion. Feature work follows issues: each issue gets a
`<type>/<issue>-<slug>` branch cut from `dev` and a pull request that merges with a merge
commit.

### Release and staging

Pushing `release/X.Y.Z` starts CI and the [release workflow](../.github/workflows/release.yml),
which reads the version from the branch name and fails on anything that is not
`MAJOR.MINOR.PATCH`. On the staging VM's runner it:

1. builds the app's image from the branch as `coffee-app:X.Y.Z`;
2. syncs nginx and the monitoring stack with Ansible;
3. deploys the image as the only track;
4. smoke-tests `GET /coffees` and `POST /order` through nginx;
5. load-tests both routes with k6 for 30 seconds against thresholds of under 1% failed
   requests, a p95 under 500 ms, and over 99% of checks passing.

A failure stops the release, posts to Discord, and leaves the results in the job summary. A
pass checks that the branch contains `main`, then opens a `chore(release): X.Y.Z` pull request
into `main`, which takes its required checks from CI on the push.

### Production canary

Merging that pull request starts the [canary workflow](../.github/workflows/canary.yml) on the
production VM's runner. It finds the release branch the merge brought in, builds the image
from the merge commit, and starts it as the canary beside the stable track. nginx's upstream
weights send it 10% of requests, and nginx runs one worker so the weighting holds exactly
across all requests. To change weights, the canary playbook reloads nginx and waits for the
old workers to exit, so no in-flight request is dropped. k6 then drives traffic for the
five-minute analysis window plus 30 seconds.

The [canary gate](../scripts/canary_gate.py) judges the window. For each track it reads the
request count, the 5xx count, and the latency histogram from Prometheus's raw counters over the
whole window, and rolls the canary back if any of these hold:

- fewer than 100 canary requests, a canary metric that cannot be computed, or no complete
  baseline from stable, so the gate cannot judge;
- a canary 5xx ratio above 5%, or more than 1 point above stable's;
- a canary p95 above 500 ms, or above stable's p95 plus 20% plus 25 ms.

A canary within every bound is promoted: nginx sends it all traffic, stable is recreated on the
canary's image, traffic returns to stable, and the canary is removed, so the switch drops no
requests. A rollback sends all traffic back to stable and removes the canary. If an earlier
step fails, the gate never decides and the canary is rolled back, so a release never promotes
without a decision. The outcome and the gate's reasons go to the job summary and to Discord,
and only a release that reached production is tagged `vX.Y.Z`. The first release on an empty
VM has nothing to compare against, so it deploys as the only track.

### Runtime monitoring, the area of depth

Each VM runs Prometheus, Grafana, and Alertmanager in containers beside the app, deployed by
Ansible from configuration in [`monitoring/`](../monitoring/):

- **Instrumentation.** The app serves `/metrics`: a request-duration histogram,
  `http_request_duration_seconds`, labelled by method, route template, and status. Unmatched
  paths share one route label, so a scan of random URLs cannot create unbounded series, and
  `/metrics` and `/health` are answered before the timer starts, so scrapes and health checks
  are never counted.
- **Prometheus** scrapes `app-stable:3000` and `app-canary:3000` and adds the `track` label from
  the scrape target, so the app never needs to know which track it is. Recording rules compute
  each track's request rate, error rate, error ratio, and p95 latency over one minute.
- **Grafana** is provisioned as code with one dashboard, stable against canary: requests per
  second, 5xx error ratio, p95 latency, whether each app target is up, and firing alerts.
- **Alerts.** Prometheus evaluates three alert rules: an error ratio above 5% for 2 minutes, a
  p95 above 500 ms for 5 minutes, and the stable target down for a minute. Alertmanager posts
  the alerts they fire to Discord, and the stack workflow can send a test alert that proves the
  route end to end.

The gate and the alerts cover different failures. The alerts use fixed limits that mean an
outage, while the gate compares the canary with stable, so it catches a regression of tens of
milliseconds that no alert would fire on.

### Infrastructure

The two VMs are short-lived reservations on a shared VM host, reimaged between reservations, whose firewall admits
only ports 22 and 3389. Each runs a self-hosted GitHub Actions runner that connects out to
GitHub, labelled `staging` or `production`, so no inbound port is opened for deploys. From the
control node, [`provision.yml`](../ansible/provision.yml) installs Docker with Compose and
buildx, creates the deploy user, and restricts nginx's published port 80 to the control node's
address in Docker's `DOCKER-USER` chain, and [`runners.yml`](../ansible/runners.yml) registers
the runners. The Discord webhook URL and the Grafana admin password are repository secrets,
read only through the `secrets` context.

The VMs are short-lived reservations by choice, not a persistent
VM. Ansible keeps the infrastructure as code: one playbook provisions a fresh pair, and
another registers its runners ([#20], [#21]), so a new pair is ready in minutes and no VM is ever
configured or repaired by hand. Treating servers as replaceable is a core DevOps practice, and a
short-lived pair exercises it on every reservation. The trade-off is that CI runs only while a
pair is up.

Dependabot opens weekly pull requests for the GitHub Actions, the Dockerfiles' base images, the
compose stack images, the lint tools, and the app's packages, and CI checks each like any other
change. The containers `ci.yml` runs (actionlint, ShellCheck, and Node), the k6 image, and the
runner version are bumped by hand.

## Results

Before the coffee app arrived, a stand-in app with switches for errors and latency rehearsed
every path. Release 0.0.4 carried a deliberate fault, and k6 stopped it on staging at 10%
errors ([run][run-0.0.4]). Release 0.0.6, slowed by 100 ms, passed staging, and the canary rolled
it back on p95 alone ([run][run-0.0.6]).

With the real app:

- **0.1.0** passed staging: 186,000 k6 requests, none failed, p95 1.01 ms
  ([run][run-0.1.0-staging]). Production was empty on that reservation, so it deployed as the
  only track and was tagged
  ([run][run-0.1.0-prod]).
- **0.1.1** added a 100 ms delay to every route. It passed staging, since its p95 of 102 ms
  was under the 500 ms threshold, with none of 1,192 requests failing ([run][run-0.1.1-staging]).
  On production the gate read stable at 103,473 requests with a p95 of 5 ms and the canary at
  11,495 requests with a p95 of 239 ms, no errors on either, and rolled it back: 239 ms was
  above the 31 ms allowed (stable's 5 ms plus 20%, plus 25 ms). The 239 ms is Prometheus's estimate
  within the app's 100 to 250 ms histogram bucket; each request was about 100 ms slower. The run is
  marked failed by design, since a rollback fails the job. It was never tagged
  ([run][run-0.1.1-canary]). The dashboard's p95
  panel showed the canary at 240 ms beside stable's 5 ms until the rollback, and Discord
  received the canary job's rollback post. No alert fired, since 239 ms is below the 500 ms
  alert threshold: this regression is the kind only the gate is meant to catch.
- **0.1.2** reverted the delay. It passed staging with 183,930 requests, none failed
  ([run][run-0.1.2-staging]), and the gate promoted it with both tracks at a p95 of 5 ms. It was
  tagged `v0.1.2` ([run][run-0.1.2-canary]).
- **0.1.3** brought the work merged into `dev` since 0.1.2 to production, including a bug fix in
  the app. `POST /order` had accepted an order with no quantity and answered 201 with a null
  total, and it now answers 400 `Invalid quantity` unless the quantity is a positive whole number
  ([#161]). It passed staging with 161,380 requests, none failed, and a p95 of 1.23 ms
  ([run][run-0.1.3-staging]). On production the gate read stable at 909,809 requests and the
  canary at 101,128, both with no errors and a p95 of 5 ms, and promoted it. It was tagged
  `v0.1.3` ([run][run-0.1.3-canary]).
- **0.1.4** deliberately repeated 0.1.1's 100 ms delay. It passed staging with a p95 of 102 ms
  and none of 1,184 requests failing ([run][run-0.1.4-staging]). On production the gate read
  stable at 100,928 requests with a p95 of 5 ms and the canary at 11,215 requests with a p95 of
  240 ms, no errors on either, and rolled it back, since 240 ms was above the 31 ms allowed.
  Discord received the canary job's rollback post, and the release was never tagged
  ([run][run-0.1.4-canary]).
- **0.1.5** reverted the delay, so its files are the same as 0.1.3's. It passed staging with
  159,732 requests, none failed, and a p95 of 1.16 ms ([run][run-0.1.5-staging]), and the gate
  promoted it with stable at 932,675 requests and the canary at 103,653, both with no errors and
  a p95 of 5 ms. It was tagged `v0.1.5` ([run][run-0.1.5-canary]).

## What changed from the proposal

- **Runners:** CI runs on the self-hosted VM runners, since GitHub-hosted runners are disabled
  for this repository's own workflows ([#42]).
- **No registry:** each VM builds the image from the release commit, since the organization's
  managed GitHub accounts cannot publish packages to their user namespace, which owns this repository
  ([#24]).
- **Secrets:** only the Discord webhook URL and the Grafana admin password, since there is no
  registry token and `gh` fetches each runner registration token when it registers ([#22]).
- **Versions:** `release/X.Y.Z` and `vX.Y.Z` instead of `x.y`, for full semantic versions, so each
  fix gets its own patch version, as 0.1.2 did after 0.1.1.
- **Release branches merge `main`:** each release reaches `main` as a merge commit `dev` never
  gets, so the release workflow stops a release branch that has not merged it ([#84], [#90]).
- **First release:** a VM with no stable track gets the release as its only track, ungated,
  since there is nothing to compare a canary with ([#86]).
- **Track label:** set by Prometheus's scrape target rather than the app, so one image runs on
  either track ([#45]).
- **Gate input:** raw counters over the window instead of the recording rules, since averaging
  one-minute ratios is undefined after any quiet minute ([#57]).
- **Firewall:** nginx's published port is restricted in `DOCKER-USER` instead of nftables
  `INPUT`, which Docker's published ports bypass ([#65]).
- **Notifications:** Discord. Alertmanager posts its alerts there, the canary job posts each
  outcome, since a rollback like 0.1.1's fires no alert, and the release workflow posts each failed
  staging run ([#75], [#100]).
- **CI triggers:** also on pushes to `dev` and on pull requests into and pushes to `release/*`.
  The `release/*` push gives each release pull request its checks, since a pull request opened
  by the workflow's token starts no workflow ([#81], [#105]).

## What the build taught

Most of the work beyond the plan came from failures the tests or rehearsals found:

- Removing a track right after an nginx reload dropped requests still held by old workers, until
  removal waited for them to exit ([#55]).
- One quiet minute in the window made the gate's ratio undefined, so it could never decide,
  until it judged the whole window from raw counters weighted by requests ([#57]).
- Docker's published ports skip nftables' `INPUT` chain, so the first firewall rule restricted
  nothing ([#65]).
- Grafana reads its provisioning only at start, so changed dashboards never loaded until the
  playbook restarted it on any change ([#63]), and it crash-looped until its container could
  read the dashboards directory ([#70]).
- k6 raced the containers it tested, and release pull requests recorded empty failed runs,
  until each was fixed at its cause ([#102], [#105]).
- GitHub refused every pull request Dependabot built for the lint image while it lived under
  `.github/`, and the 400 named no cause. Moving the image out of it was the experiment: the
  next run opened its pull request ([#111], [#125], [#128]). That pull request proposed Python 3.15,
  which ansible-lint could not run on at the time, so Python is held at its minor version ([#130],
  [#131]).

[#20]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/20
[#21]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/21
[#22]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/22
[#24]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/24
[#27]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/27
[#29]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/29
[#30]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/30
[#31]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/31
[#42]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/42
[#43]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/43
[#44]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/44
[#45]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/45
[#46]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/46
[#47]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/47
[#48]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/48
[#55]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/55
[#57]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/57
[#58]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/58
[#60]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/60
[#61]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/61
[#62]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/62
[#63]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/63
[#65]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/65
[#70]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/70
[#75]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/75
[#79]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/79
[#80]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/80
[#81]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/81
[#84]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/84
[#86]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/86
[#90]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/90
[#100]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/100
[#102]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/102
[#105]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/105
[#111]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/111
[#116]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/116
[#122]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/122
[#123]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/123
[#125]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/125
[#128]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/128
[#130]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/130
[#131]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/131
[#161]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/161
[#165]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/165
[#166]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/166
[#167]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/167
[run-0.0.4]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/docs/runs/40218306442.md
[run-0.0.6]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/docs/runs/40221775518.md
[run-0.1.0-prod]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/docs/runs/40622220349.md
[run-0.1.0-staging]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/docs/runs/40618435326.md
[run-0.1.1-canary]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/docs/runs/40623031097.md
[run-0.1.1-staging]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/docs/runs/40622619721.md
[run-0.1.2-canary]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/docs/runs/40626006711.md
[run-0.1.2-staging]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/docs/runs/40624571277.md
[run-0.1.3-canary]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/docs/runs/46201595195.md
[run-0.1.3-staging]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/docs/runs/46191981452.md
[run-0.1.4-canary]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/docs/runs/46203521136.md
[run-0.1.4-staging]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/docs/runs/46203096098.md
[run-0.1.5-canary]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/docs/runs/46205540536.md
[run-0.1.5-staging]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/docs/runs/46204752171.md
[run-drill-5xx]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/docs/runs/40038475088.md
[commits]: https://github.com/Akshay-Dongare/canary-release-pipeline/commits/dev?author=Akshay-Dongare
[commit-metrics]: https://github.com/Akshay-Dongare/canary-release-pipeline/commit/98e2a66bbd47e5c413e4448daf6436c5d1cd3739
[commit-rules]: https://github.com/Akshay-Dongare/canary-release-pipeline/commit/b82d8740ba71c78df6e7b8ebb8b8d7feb28d611f
[commit-decide]: https://github.com/Akshay-Dongare/canary-release-pipeline/commit/590ae213e9ddc64ec58e0a005657a58f031dec74
[commit-query]: https://github.com/Akshay-Dongare/canary-release-pipeline/commit/03b1736f372616a1732fd090a5a1089a93a52599
[commit-raw]: https://github.com/Akshay-Dongare/canary-release-pipeline/commit/c528b3e726642f81d927183820c65333bd21fe83
[commit-alerts]: https://github.com/Akshay-Dongare/canary-release-pipeline/commit/07f5f0556a73631f29c91c2905d3b93b9e87ad54
