# Status Report: Coffee App DevOps Pipeline

Author: Akshay Dongare. Focus: runtime monitoring.

This report records the project as of November 17, 2026. The [README] describes the pipeline as
it runs now.

Repository: <https://github.com/Akshay-Dongare/canary-release-pipeline>

- **[Progress](#progress):** every box in the proposal's pipeline figure is built, some
  differently, and the pipeline runs end to end with the coffee app. The demo video and the final
  report remain.
- **[Commits](#commits):** six commits that build runtime monitoring, from the app's metrics to
  the canary gate's decision and the alert rules.
- **[Blockers](#blockers):** none. The VMs are temporary reservations by choice, rebuilt from
  Ansible playbooks whenever one ends, instead of a persistent VM.
- **[Changes from the proposal](#changes-from-the-proposal):** eleven changes to the design, each
  with its reason. The focus, runtime monitoring, is unchanged.

## Progress

![The proposal's pipeline figure: CI, release and staging, production canary, and runtime monitoring](docs/proposal-pipeline.png)

As the pipeline figure from the [proposal] shows, a pull request into `dev` is
linted, tested, and has its container image built and checked. Pushing a `release/X.Y.Z` branch
deploys it to the staging VM, then smoke-tests and load-tests it. Merging its pull request into
`main` starts a canary on the production VM, and Prometheus metrics decide whether the canary is
promoted or rolled back. Every box in the figure's four columns and the three along its bottom is
built, and the pipeline runs end to end with the coffee app. Where a box was built
differently, [Changes from the proposal](#changes-from-the-proposal) gives the change and its
reason. What remains is the demo video and the final report.

The proposal's success criterion is met, with one difference. Release 0.1.1, slowed by 100 ms
on purpose, passed staging, and the canary gate rolled it back with no manual step: its p95
latency was 239 ms against the 31 ms allowed (stable's 5 ms plus 20%, plus 25 ms), with no
errors on either track ([run][run-0.1.1], marked failed by design, since a rollback fails the
job). The 239 ms is Prometheus's estimate within the app's 100 to 250 ms histogram bucket; each
request was about 100 ms slower. The dashboard's p95 panel showed the canary at about 240 ms
beside stable's 5 ms until the rollback. The one difference is the notice: the canary job's
Discord post rather than an Alertmanager alert, since 239 ms is below the 500 ms alert threshold.
0.1.1's revert, 0.1.2, was promoted and tagged `v0.1.2` ([run][run-0.1.2]).

Akshay Dongare did all of this. The evidence is the
[commit history][commits], the issues and pull requests linked from each item, and the code
linked from each column. The sections below follow the figure from left to right.

### CI · GitHub Actions: done

Code: [`ci.yml`][ci.yml], [`run-suite.sh`][suite-runner], and the suites in [`tests/`][tests].

- **Lint:** actionlint, ShellCheck on every tracked shell script, yamllint, and ansible-lint,
  each in a pinned container, then ESLint 10 on the app ([#53], [#54], [#77], [#78], [#16],
  [#112]).
- **Test:** the app's Jest tests and every pipeline suite, each writing its result and output
  to the job summary, with pass and fail counts for every suite that prints them, which is all
  but the canary gate's unit tests and the monitoring check ([#17], [#113], [#99]). A start-up
  race in the k6 suite was fixed at its cause ([#102], [#103]).
- **Build:** a two-stage app image that runs as a non-root user with a health check, built and
  checked once the tests pass ([#18], [#117]).
- **Runners:** every workflow in `.github/workflows` runs on self-hosted runners on the two VMs, which Ansible registers. Only GitHub's own Dependabot jobs run on GitHub-hosted runners
  ([#42], [#52], [#21], [#51]).

### Release & Staging: done

Code: [`release.yml`][release.yml] and [`scripts/release/`][release-scripts].

- **Trigger:** a push to `release/X.Y.Z` starts CI and the release workflow, which reads the
  version from the branch name ([#23], [#41], [#81], [#82]).
- **Staging:** the staging VM builds the release's image, deploys it as the only track,
  smoke-tests `GET /coffees` and `POST /order`, and load-tests both with k6 against error and
  latency thresholds. A failure stops the release and posts to Discord ([#25], [#100], [#32],
  [#101]).
- **Into `main`:** a release that passes, and contains `main`, opens its own pull request into
  `main` ([#83], [#84], [#88], [#89], [#105], [#106]).
- **The app:** releases build the app from `app/`, and the smoke and k6 tests use its real
  routes ([#118], [#119]).

### Production · Canary Release: done

Code: [`canary.yml`][canary.yml], the [canary playbook][ansible-canary],
[`canary_gate.py`][canary_gate.py], and [`deploy/`][deploy].

- **Routing:** nginx sends 10% of traffic to the canary beside the stable track, and the canary
  playbook waits for nginx's old workers to exit before removing a track, so no in-flight
  request is dropped ([#26], [#49], [#55], [#56]).
- **Workflow:** merging a release into `main` starts the canary on production and drives k6
  traffic through both tracks for the analysis window. A release that reaches production is
  tagged `vX.Y.Z`, and a rolled-back one never is ([#61], [#62], [#85], [#86]).
- **Gate:** a tested script compares the canary's 5xx ratio and p95 latency with stable's over
  the window, from Prometheus's raw counters ([#47], [#48], [#57], [#58], [#31]).
- **Notifications:** each outcome is posted to Discord with the gate's report, and a rollback's
  annotation names the decision and points to the job summary, which lists the reasons ([#75],
  [#76], [#68], [#69]).

### Runtime Monitoring · Focus: done

Code: [`monitoring/`][monitoring], the stack [workflow][stack.yml] and
[playbook][ansible-stack], and the app's [`metrics.js`][metrics.js].

- **Instrumentation:** the app exposes `/metrics`, a request-duration histogram labelled by
  method, route, and status. Prometheus adds the track from the scrape target ([#27], [#116]).
- **Prometheus:** it scrapes both tracks, and recording rules compute error rate and p95
  latency per track ([#43], [#45]).
- **Stack:** Ansible deploys Prometheus, Grafana, and Alertmanager on both VMs ([#28], [#59],
  [#63], [#64], [#67], [#70], [#71]).
- **Dashboard:** Grafana shows stable and canary side by side from a dashboard provisioned as
  code ([#29], [#60]).
- **Alerting:** Prometheus alert rules on error rate, p95 latency, and the stable scrape target
  route through Alertmanager to Discord, and a test alert proves the route ([#30], [#44], [#46],
  [#73], [#74]).

### GitHub Secrets, Branch protection, Ansible control node: done

Code: [`provision.yml`][provision.yml] and [`runners.yml`][runners.yml].

- **GitHub Secrets:** the Discord webhook URL and the Grafana admin password are repository
  secrets, read only through the `secrets` context ([#22]).
- **Branch protection:** `main`, `dev`, and `release/*` require a pull request with Lint, Test,
  and Build passing on an up-to-date branch, and block force pushes and deletion ([#6], [#12],
  [#38], [#72], [#19], [#120]).
- **Ansible control node:** one playbook configures both VMs: Docker with Compose and buildx, a
  deploy user, and nginx's published port restricted to the control node's address in Docker's
  `DOCKER-USER` chain. The control node's SSH sessions send keepalives, so they last a whole
  reservation ([#20], [#50], [#65], [#66], [#92], [#93], [#97], [#98]).

### Outside the figure: done

Code: [`app/`][app] and [`dependabot.yml`][dependabot.yml].

- **The app:** added in `app/` with every dependency current except chai, held on 4
  because chai 5 and later load only as ES modules, and `npm ci` runs without warnings ([#15],
  [#110], [#114], [#115]).
- **Dependencies:** Dependabot opens weekly pull requests for the GitHub Actions, the base
  images, the stack images, the lint tools, and the app's packages, and CI checks each like any
  other change ([#94], [#95], [#96], [#124], [#127], [#129], [#134], [#143], [#145],
  [#146], [#147]). The containers `ci.yml` runs are bumped by hand to match ([#132], [#133]).
- **Dependabot fixes:** GitHub refused the base-image entry's pull requests while the lint
  image lived under `.github/`. Moving it to `scripts/ci/lint/` let the next run open its pull
  request ([#128]), which confirmed the cause ([#111], [#125]). That pull request proposed Python
  3.15, which ansible-lint could not run on at the time, so the entry now holds Python at its minor
  version ([#130], [#131]).
- **Repository:** the license, README, `.gitignore`, issue and pull request templates, and the
  proposal with its figure ([#1], [#2], [#3], [#4], [#5], [#7], [#8], [#9], [#10], [#11],
  [#13], [#14], [#36], [#37], [#39], [#40]).
- **Reports:** this status report ([#33]) and the final report; the status report's figure, code
  links, move to `status_report.md` in four sections, and corrections; and a README that maps the
  repository ([#135], [#136], [#137], [#138], [#139], [#140], [#141], [#142], [#148], [#149],
  [#150], [#151]).

### Releases through the pipeline

The [tags] mark each release that reached production.

- **Rehearsals with a stand-in app,** before the coffee app arrived: 0.0.1 deployed to an empty
  production and was tagged. 0.0.2 showed the guard that a release branch contains `main`.
  0.0.3 and 0.0.5 passed staging and the canary. 0.0.4 carried a deliberate fault, and k6
  stopped it on staging at 10% errors before any pull request. 0.0.6, slowed by 100 ms, passed
  staging, and the canary rolled it back on p95, untagged. 0.0.7 reverted it ([#32], [#87],
  [#90], [#91], [#104], [#107], [#108], [#109]). Canary drills with a stand-in that could fail or
  slow down on demand rolled back on error ratio alone ([#61], [#62]) and on p95 alone ([#79],
  [#80]), and promoted healthy releases.
- **The coffee app:** 0.1.0 passed staging and deployed to production. 0.1.1 and 0.1.2 are the
  faulty release and its fix above ([#121], [#122], [#123]).

### Remaining

- **The demo video** ([#35]): a pull request through CI, a release through staging, and a
  canary to production, then a faulty canary rolled back on metrics, with the dashboard and
  the Discord notice.
- **The final report** ([#34]): drafted and merged ([#136]), with the pipeline figure redrawn to
  show the pipeline as built ([#126]). After the recording it gets links to the demo's runs, and
  the plan is to finish it by November 30.

## Commits

Every commit other than Dependabot's is by Akshay Dongare ([commits by Akshay-Dongare][commits]).
These six build the project's focus, runtime monitoring, in the
order the data flows: the app measures each request, Prometheus aggregates it per track, the
canary gate turns the numbers into a decision, and alert rules watch the running release.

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

The effort in runtime monitoring goes beyond these commits: the stack, the dashboard, and the
Discord route under Runtime Monitoring above complete it. Before the coffee app arrived, drills
on production with a stand-in that could fail or slow down on demand rolled the canary back on
error ratio alone ([run][run-drill-5xx]) and on p95 alone, and promoted healthy releases ([#61],
[#62], [#79], [#80]).
With the app, the gate rolled back 0.1.1 on p95 and promoted 0.1.2.

## Blockers

None. Nothing is holding back the remaining work.

The staging and production VMs are temporary reservations by choice, not a persistent
VM. Ansible keeps the infrastructure as code: one playbook provisions a
fresh pair, another registers its runners ([#20], [#21]), and a dispatch of the canary workflow
redeploys the last release to production. When a reservation ends, the next pair is rebuilt from
the same code in minutes, so no VM is ever configured or repaired by hand. Treating servers as
replaceable is a core DevOps practice, and short-lived machines put it to the test on every
reservation. The trade-off is that CI runs only while a pair is up, so a pull request opened
between reservations waits for the next one for its checks.

Two constraints were worked around, and [Changes from the proposal](#changes-from-the-proposal)
covers them: GitHub-hosted runners are disabled for this repository's own workflows ([#42]), and the
organization's managed GitHub accounts cannot publish packages to their user namespace ([#24]).

## Changes from the proposal

The focus is unchanged: runtime monitoring. The design changed in the eleven
places below, each for a reason, and the final report explains each. The figure is the
proposal's, updated to show the pipeline as built ([#126]).

![The pipeline as built: CI, release and staging, production canary, and runtime monitoring](docs/pipeline.png)

- **Runners:** CI runs on the self-hosted VM runners, because GitHub-hosted runners are
  disabled for this repository's own workflows ([#42]), a case the proposal's risks section
  planned for.
- **No registry:** the organization's managed GitHub accounts cannot publish packages to their user
  namespace, which owns this repository ([#24]), so each VM builds the image from the release
  commit.
- **Secrets:** only the Discord webhook URL and the Grafana admin password are secrets. There
  is no registry token, and the control node's `gh` fetches each runner registration token when
  it registers the runner ([#22], [#51]).
- **Versions:** release branches are `release/X.Y.Z` and tags `vX.Y.Z`, full semantic versions
  rather than `x.y`, so each fix gets its own patch version, as 0.1.2 did after 0.1.1.
- **Release branches merge `main`:** each release reaches `main` as a merge commit that `dev`
  never gets, so a release branch must merge `main` in, and the release workflow stops one that
  has not ([#84], [#90]).
- **First release:** a VM with no stable track gets the release as its only track, with no
  gate, since there is nothing to compare a canary with ([#86]).
- **Track label:** the track comes from Prometheus's scrape target rather than the app, so the
  same image runs on either track ([#45]).
- **Gate input:** the gate reads raw counters over the window rather than the recording rules,
  because averaging one-minute ratios leaves the result undefined after any quiet minute
  ([#57]).
- **Firewall:** nginx's published port is restricted in Docker's `DOCKER-USER` chain, because
  Docker's published ports bypass the nftables `INPUT` chain ([#65]).
- **Notifications:** the webhook is Discord. Besides Alertmanager's alerts, the release
  workflows post each canary outcome and each failed staging run there, since a rollback like
  0.1.1's fires no alert ([#75], [#100]).
- **CI triggers:** CI also runs on pushes to `dev` and on pull requests into and pushes to
  `release/*`, not only on pull requests into `dev`. The `release/*` push gives each release
  pull request its checks, because a pull request opened by the workflow's token starts no
  workflow ([#81], [#105]).

[#1]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/1
[#2]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/2
[#3]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/3
[#4]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/4
[#5]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/5
[#6]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/6
[#7]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/7
[#8]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/8
[#9]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/9
[#10]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/10
[#11]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/11
[#12]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/12
[#13]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/13
[#14]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/14
[#15]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/15
[#16]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/16
[#17]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/17
[#18]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/18
[#19]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/19
[#20]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/20
[#21]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/21
[#22]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/22
[#23]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/23
[#24]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/24
[#25]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/25
[#26]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/26
[#27]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/27
[#28]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/28
[#29]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/29
[#30]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/30
[#31]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/31
[#32]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/32
[#33]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/33
[#34]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/34
[#35]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/35
[#36]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/36
[#37]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/37
[#38]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/38
[#39]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/39
[#40]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/40
[#41]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/41
[#42]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/42
[#43]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/43
[#44]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/44
[#45]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/45
[#46]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/46
[#47]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/47
[#48]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/48
[#49]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/49
[#50]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/50
[#51]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/51
[#52]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/52
[#53]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/53
[#54]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/54
[#55]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/55
[#56]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/56
[#57]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/57
[#58]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/58
[#59]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/59
[#60]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/60
[#61]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/61
[#62]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/62
[#63]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/63
[#64]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/64
[#65]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/65
[#66]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/66
[#67]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/67
[#68]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/68
[#69]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/69
[#70]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/70
[#71]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/71
[#72]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/72
[#73]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/73
[#74]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/74
[#75]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/75
[#76]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/76
[#77]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/77
[#78]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/78
[#79]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/79
[#80]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/80
[#81]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/81
[#82]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/82
[#83]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/83
[#84]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/84
[#85]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/85
[#86]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/86
[#87]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/87
[#88]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/88
[#89]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/89
[#90]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/90
[#91]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/91
[#92]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/92
[#93]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/93
[#94]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/94
[#95]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/95
[#96]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/96
[#97]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/97
[#98]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/98
[#99]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/99
[#100]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/100
[#101]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/101
[#102]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/102
[#103]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/103
[#104]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/104
[#105]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/105
[#106]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/106
[#107]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/107
[#108]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/108
[#109]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/109
[#110]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/110
[#111]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/111
[#112]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/112
[#113]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/113
[#114]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/114
[#115]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/115
[#116]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/116
[#117]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/117
[#118]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/118
[#119]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/119
[#120]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/120
[#121]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/121
[#122]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/122
[#123]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/123
[#124]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/124
[#125]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/125
[#126]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/126
[#127]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/127
[#128]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/128
[#129]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/129
[#130]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/130
[#131]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/131
[#132]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/132
[#133]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/133
[#134]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/134
[#135]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/135
[#136]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/136
[#137]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/137
[#138]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/138
[#139]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/139
[#140]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/140
[#141]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/141
[#142]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/142
[#143]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/143
[#145]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/145
[#146]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/146
[#147]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/147
[#148]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/148
[#149]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/149
[#150]: https://github.com/Akshay-Dongare/canary-release-pipeline/issues/150
[#151]: https://github.com/Akshay-Dongare/canary-release-pipeline/pull/151
[run-0.1.1]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/docs/runs/40623031097.md
[run-0.1.2]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/docs/runs/40626006711.md
[run-drill-5xx]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/docs/runs/40038475088.md
[README]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/README.md
[proposal]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/docs/proposal.md
[commits]: https://github.com/Akshay-Dongare/canary-release-pipeline/commits/dev?author=Akshay-Dongare
[tags]: https://github.com/Akshay-Dongare/canary-release-pipeline/tags
[ci.yml]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/.github/workflows/ci.yml
[suite-runner]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/scripts/ci/run-suite.sh
[tests]: https://github.com/Akshay-Dongare/canary-release-pipeline/tree/dev/tests
[release.yml]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/.github/workflows/release.yml
[release-scripts]: https://github.com/Akshay-Dongare/canary-release-pipeline/tree/dev/scripts/release
[canary.yml]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/.github/workflows/canary.yml
[ansible-canary]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/ansible/canary.yml
[canary_gate.py]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/scripts/canary_gate.py
[deploy]: https://github.com/Akshay-Dongare/canary-release-pipeline/tree/dev/deploy
[monitoring]: https://github.com/Akshay-Dongare/canary-release-pipeline/tree/dev/monitoring
[stack.yml]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/.github/workflows/stack.yml
[ansible-stack]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/ansible/stack.yml
[metrics.js]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/app/metrics.js
[provision.yml]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/ansible/provision.yml
[runners.yml]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/ansible/runners.yml
[dependabot.yml]: https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/.github/dependabot.yml
[app]: https://github.com/Akshay-Dongare/canary-release-pipeline/tree/dev/app
[commit-metrics]: https://github.com/Akshay-Dongare/canary-release-pipeline/commit/98e2a66bbd47e5c413e4448daf6436c5d1cd3739
[commit-rules]: https://github.com/Akshay-Dongare/canary-release-pipeline/commit/b82d8740ba71c78df6e7b8ebb8b8d7feb28d611f
[commit-decide]: https://github.com/Akshay-Dongare/canary-release-pipeline/commit/590ae213e9ddc64ec58e0a005657a58f031dec74
[commit-query]: https://github.com/Akshay-Dongare/canary-release-pipeline/commit/03b1736f372616a1732fd090a5a1089a93a52599
[commit-raw]: https://github.com/Akshay-Dongare/canary-release-pipeline/commit/c528b3e726642f81d927183820c65333bd21fe83
[commit-alerts]: https://github.com/Akshay-Dongare/canary-release-pipeline/commit/07f5f0556a73631f29c91c2905d3b93b9e87ad54
