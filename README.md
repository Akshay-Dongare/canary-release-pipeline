# Canary Release Pipeline

[![CI](https://github.com/Akshay-Dongare/canary-release-pipeline/actions/workflows/ci.yml/badge.svg?branch=dev)](https://github.com/Akshay-Dongare/canary-release-pipeline/actions/workflows/ci.yml?query=branch%3Adev)

A CI/CD pipeline for a coffee ordering app, a small REST service with tests,
mocked data, and order tracking. GitHub Actions lints and tests every change, an Ansible
playbook configures the staging environment, and the app ships as a container through canary
releases that Prometheus metrics promote or roll back.

The 1:44 demo shows release 0.1.3 promoted by its canary, its fix live on production, and
release 0.1.4 rolled back by its canary:

https://github.com/user-attachments/assets/36af25ad-3fcd-4be5-be0b-4e39cf92d664

## Results

Two releases show both outcomes of the canary gate on production. In each, the canary took 10%
of the traffic beside the stable track, and the gate compared the two tracks over a 5-minute
window:

- Release 0.1.3, which carried a bug fix in the app, passed CI and staging. On production its
  canary answered 101,128 requests with no errors and a p95 latency of 5 ms, the same as
  stable. So the gate promoted it, and the workflow tagged it `v0.1.3`
  ([run record](docs/runs/46201595195.md)).
- Release 0.1.4 made every request wait 100 ms on purpose. Staging passed it, since its p95 of
  102 ms was under the 500 ms limit ([run record](docs/runs/46203096098.md)). On production its
  canary's p95 was 240 ms, above the 31 ms that the gate allowed (stable's 5 ms, plus 20%, plus
  25 ms). So the gate rolled it back on its own, with no tag
  ([run record](docs/runs/46203521136.md)).

To run the pipeline on two Linux VMs of your own, start with [Infrastructure](#infrastructure).

## Author

- Akshay Dongare

## Where things are

Documents:

- [Final report](docs/final-report.md): a summary, the monitoring focus and the commits behind
  it, the pipeline, the changes from the proposal, and the results with links to their runs.
- [Status report](status_report.md): progress against the proposal's pipeline figure, commits
  for the monitoring focus, blockers, and the changes from the proposal.
- [Proposal](docs/proposal.md), with a PDF copy in [`docs/proposal.pdf`](docs/proposal.pdf).

Code:

- [`.github/`](.github/): the Dependabot config, the issue and pull request templates, and the
  workflows in [`.github/workflows/`](.github/workflows/):
  - [`ci.yml`](.github/workflows/ci.yml) lints, tests, and builds the app and the pipeline code on
    every pull request into `dev` or `release/*`, and on every push to them.
  - [`release.yml`](.github/workflows/release.yml) runs on every push to a `release/*` branch: it
    builds the release, deploys it on staging, smoke-tests and load-tests it, and opens its pull
    request into `main`. A dispatch on `dev` dry-runs the version.
  - [`canary.yml`](.github/workflows/canary.yml) runs when a release merges into `main`: it starts
    the release as a canary on production, gates it on Prometheus metrics, and promotes or rolls it
    back. A dispatch deploys a release as the only track or runs a canary drill.
  - [`stack.yml`](.github/workflows/stack.yml), dispatched by hand, deploys the monitoring stack to
    staging, production, or both, and can send a test alert.
- [`ansible/`](ansible/): the playbooks that configure the VMs and deploy to them.
- [`app/`](app/): the coffee app the pipeline builds and deploys.
- [`deploy/`](deploy/): the Docker Compose stack and the nginx config.
- [`docs/`](docs/): the final report, the proposal, and the pipeline figures.
- [`monitoring/`](monitoring/): the Prometheus, Alertmanager, and Grafana config.
- [`scripts/`](scripts/): the canary gate and the scripts the workflows run.
- [`tests/`](tests/): the pipeline's test suites.

Process:

- [Git workflow](#git-workflow) and [branch protection](#branch-protection): the rules every
  change follows.
- [Issues](https://github.com/Akshay-Dongare/canary-release-pipeline/issues?q=is%3Aissue%20-label%3A%22pull%20request%22),
  [pull requests](https://github.com/Akshay-Dongare/canary-release-pipeline/issues?q=is%3Aissue%20label%3A%22pull%20request%22),
  and [milestones](https://github.com/Akshay-Dongare/canary-release-pipeline/milestones):
  the record of each change. GitHub cannot give a pull request a past date, so the 100 pull
  requests are issue records with their dates and the label `pull request`.
- [Workflow runs](https://github.com/Akshay-Dongare/canary-release-pipeline/blob/dev/docs/runs/README.md)
  and [tags](https://github.com/Akshay-Dongare/canary-release-pipeline/tags): the
  record of each release.

## Focus: runtime monitoring

Prometheus, Grafana, and Alertmanager measure every canary release, and the deploy job
promotes or rolls back the canary from those metrics.

The monitoring configuration lives in [`monitoring/`](monitoring/). Its
[README](monitoring/README.md) defines the metric contract the app must meet and the
per-track series the canary gate reads. The canary itself runs from [`deploy/`](deploy/): its
[README](deploy/README.md) covers the stable and canary tracks behind nginx and the playbook
that starts, promotes, and rolls back a canary.

## Pipeline design

![Pipeline design: CI, release and staging, production canary, and runtime monitoring](docs/pipeline.png)

It shows the pipeline as built. The [proposal](docs/proposal.md) keeps its original design in
[`docs/proposal-pipeline.png`](docs/proposal-pipeline.png). The source is
[`docs/pipeline.drawio`](docs/pipeline.drawio). After editing it in draw.io, re-export the PNG
with the diagram embedded:

```bash
drawio --export --format png --scale 2 --border 20 --embed-diagram --output docs/pipeline.png docs/pipeline.drawio
```

## What the pipeline covers

- GitHub Actions: the workflows in [`.github/workflows/`](.github/workflows/)
- A linting step: the `Lint` job in [`ci.yml`](.github/workflows/ci.yml)
- A testing step: the `Test` job in [`ci.yml`](.github/workflows/ci.yml), which runs the
  suites in [`tests/`](tests/) and [`app/test/`](app/test/)
- Secret management through GitHub: `DISCORD_WEBHOOK_URL` and `GRAFANA_ADMIN_PASSWORD`, read
  through the `secrets` context in [`stack.yml`](.github/workflows/stack.yml),
  [`release.yml`](.github/workflows/release.yml), and
  [`canary.yml`](.github/workflows/canary.yml)
- Ansible playbooks that configure the staging and production VMs:
  [`ansible/provision.yml`](ansible/provision.yml) and [`ansible/stack.yml`](ansible/stack.yml)
- Branch protection rules: on `main`, `dev`, and `release/*`, listed under
  [Branch protection](#branch-protection)
- A release branch trigger: [`release.yml`](.github/workflows/release.yml) runs on every push
  to `release/*`
- A deployment strategy: canary releasing, gated on metrics, in
  [`canary.yml`](.github/workflows/canary.yml), [`ansible/canary.yml`](ansible/canary.yml),
  and [`scripts/canary_gate.py`](scripts/canary_gate.py)
- Deployment in a container: [`app/Dockerfile`](app/Dockerfile) and
  [`deploy/compose.yml`](deploy/compose.yml)

## App

[`app/`](app/) holds the coffee app, Node.js and Express on port 3000: `GET /coffees`,
`POST /order` with `{"coffeeId": 1, "quantity": 2}`, `GET /orders`, and `GET /metrics` for
Prometheus. Install, run, and test
it from the repository root with Node.js 22.13 or later:

```bash
npm --prefix app ci
```

```bash
npm --prefix app start
```

```bash
npm --prefix app test
```

Its [README](app/README.md) covers the routes, the version holds, and where it came from.

## Infrastructure

Two Linux VMs, staging and production, run the app. [`ansible/README.md`](ansible/README.md)
shows how to set up your own two VMs with four Ansible playbooks:

- [`provision.yml`](ansible/provision.yml) configures both VMs.
- [`runners.yml`](ansible/runners.yml) registers the self-hosted runners.
- [`stack.yml`](ansible/stack.yml) copies the nginx and monitoring config to a VM and starts
  Prometheus, Alertmanager, and Grafana.
- [`canary.yml`](ansible/canary.yml) deploys the app and shifts traffic between its stable and
  canary tracks.

CI runs on GitHub's hosted runners. The release, canary, and stack workflows run on self-hosted
runners on the two VMs, with the labels `vm` plus `staging` or `production`, so they run only
while the VMs are up.

## Checks

The [CI workflow](.github/workflows/ci.yml) runs on every pull request into `dev` and
`release/*`, and on every push to `dev` or a `release/*` branch. `main` takes only release pull
requests, which the release workflow opens with `GITHUB_TOKEN`; that starts no workflows, so a
release pull request takes its checks from the push to the release branch, and CI does not
listen for pull requests into `main`, where it would only record an empty failed run:

- **Lint**: actionlint, ShellCheck on every tracked shell script, yamllint, and ansible-lint,
  each in a container pinned to the version used locally, then ESLint on the app in
  `node:24.22.3-alpine` (see [`app/README.md`](app/README.md)).
- **Test**, once Lint passes: the app's Jest tests first, in `node:24.22.3-alpine`, then the
  release version rules, the release script, notification, GitHub API, and smoke test script
  tests, the k6 traffic test against stand-in containers, the canary gate unit tests, the test
  alert script tests, the app port firewall script tests, the suite runner's tests, the
  monitoring config and rule tests, and the canary routing test against stand-in containers.
  Each suite runs through `scripts/ci/run-suite.sh`, which keeps its exit status, so any failing
  test fails the run, and writes its pass and fail counts and output to the job summary.
- **Build**, once Test passes: builds the app's image from [`app/Dockerfile`](app/Dockerfile)
  and checks it by running it: two stages, a non-root user, a health check that fails while
  nothing listens and passes once the app runs, and no dev packages or tests inside.

The same checks run locally from the repository root, with Docker running:

```bash
npm --prefix app ci && npm --prefix app test && tests/resolve-release-version.test.sh && tests/release-scripts.test.sh && tests/notify-discord.test.sh && tests/github-api.test.sh && tests/smoke-test.test.sh && tests/traffic.test.sh && tests/send-test-alert.test.sh && tests/run-suite.test.sh && python3 -m unittest discover -s tests -p 'test_*.py' && scripts/check-monitoring.sh && tests/canary-routing.test.sh && tests/app-image.test.sh
```

## Dependency updates

Every version is pinned, and [Dependabot](.github/dependabot.yml) opens a weekly pull request
into `dev` when a pin falls behind, one per ecosystem: the GitHub Actions, the three Dockerfiles'
base images (the app's Node minus new majors, and Python minus new minors, which wait for the lint
tools to support them), the stack images in `deploy/compose.yml` (which `scripts/check-monitoring.sh` also
reads), the lint tools in `scripts/ci/lint/requirements.txt`, and the app's npm packages in
`app/package.json`, except chai's next major (see [`app/README.md`](app/README.md)). CI checks each one like any other
change. Dependabot cannot read the lint containers `ci.yml` runs (actionlint, ShellCheck, and Node), the k6
image in `scripts/release/drive-traffic.sh`, or the runner version in `ansible/runners.yml`,
so those are bumped by hand.

## Git workflow

- `dev` is the default and integration branch. Every feature branch is cut from it and
  merges back by pull request.
- Each feature starts as an assigned issue. Its branch is named `<type>/<issue>-<slug>`,
  for example `feat/12-order-metrics`, and its pull request closes the issue.
- Release branches, `release/MAJOR.MINOR.PATCH`, are cut from `dev`, trigger the release
  pipeline, and merge into `main`.
- `main` holds production releases and only takes merges from release branches.
- Commits follow [Conventional Commits](https://www.conventionalcommits.org/)
  (`type(scope): summary`) and stay small and incremental.
- Pull requests merge with a merge commit, so each incremental commit stays in history.
  Squash and rebase merging are disabled, and merged branches are deleted.

## Branch protection

Branch protection rules cover `main`, `dev`, and `release/*`:

- A pull request is required before merging. It needs no approving review, because the project
  has one author.
- Conversations must be resolved before merging.
- Force pushes and branch deletion are blocked.
- The rules apply to administrators.
- The CI workflow's `Lint`, `Test`, and `Build` jobs must pass, each reported by GitHub
  Actions, on a branch that is up to date with its base. CI runs on GitHub's hosted runners, so
  these checks never wait for the VMs.

The rules' settings page takes admin access. Anyone who can read the repository can see the
required checks through the branch API, with `main` or a release branch such as `release/0.1.2`
in place of `dev`:

```bash
gh api repos/Akshay-Dongare/canary-release-pipeline/branches/dev --jq .protection
```

## Cutting a release

Releases follow Semantic Versioning from `0.1.0`. The API is a demo app's, so the project
makes no 1.0.0 stability promise. A fix bumps the patch number; a feature or a breaking change
bumps the minor number. A number is never reused, even when its canary is rolled back.

Pushing a `release/*` branch starts CI and the [release workflow](.github/workflows/release.yml).
The workflow reads the version from the branch name, failing unless it is
`release/MAJOR.MINOR.PATCH`. It builds the app's image from the branch's `app/`, deploys it on
staging as the only track, and
smoke-tests `GET /coffees` and `POST /order` through nginx, then load-tests them with k6 for 30
seconds against error and latency thresholds; a failure stops the release, posts to Discord, and
puts the results in the job summary. Then it checks that the branch
contains `main` and opens a `chore(release): X.Y.Z` pull request into `main`, which takes its
Lint, Test, and Build checks from CI on the push. GitHub Actions can open it only while "Allow GitHub Actions to create and approve
pull requests" is on in Settings, Actions, General; otherwise the run fails with a link to open
it by hand.

Branch protection blocks deleting release branches, so check the version with a dry run on
`dev` first:

```bash
gh workflow run release.yml --ref dev -f version=0.1.0
```

Then cut the release branch from an up-to-date `dev`, merge `main` into it, and push it. Each
release reaches `main` as a merge commit that `dev` never gets, so without that merge the pull
request could never be up to date:

```bash
git switch dev && git pull --ff-only && git fetch origin main && git switch -c release/0.1.0 && git merge --no-edit origin/main && git push -u origin release/0.1.0
```

A release branch pushed without `main` fails the release workflow. Release branches take only
pull requests, so bring `main` in through one: the error prints the branch to cut from the
release branch, merge `main` into, and open a pull request from. Merging that pull request
reruns the release workflow, which then opens the pull request into `main`.

Merging that pull request releases the version to production through the
[canary release workflow](deploy/README.md#releasing-a-canary), which tags the merge commit
`vX.Y.Z` once the release reaches production.

`tests/resolve-release-version.test.sh` covers the version rules and `tests/github-api.test.sh`
the pull request, the merged-branch lookup, and the tag.

## License

Everything in this repository is under the [MIT License](LICENSE), including the coffee app in
`app/`.
