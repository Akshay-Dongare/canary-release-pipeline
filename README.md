# Coffee App DevOps Pipeline

A CI/CD pipeline for a coffee ordering app, a small REST service with tests,
mocked data, and order tracking. GitHub Actions lints and tests every change, an Ansible
playbook configures the staging environment, and the app ships as a container through canary
releases that Prometheus metrics promote or roll back.

## Team

- Akshay Dongare

## Area of depth

Robust runtime monitoring. Prometheus, Grafana, and Alertmanager measure every canary
release, and the deploy job promotes or rolls back the canary from those metrics. The
[project proposal](docs/proposal.md) has the full plan, and
[`docs/proposal.pdf`](docs/proposal.pdf) is its PDF copy.

The monitoring configuration lives in [`monitoring/`](monitoring/). Its
[README](monitoring/README.md) defines the metric contract the app must meet and the
per-track series the canary gate reads. The canary itself runs from [`deploy/`](deploy/): its
[README](deploy/README.md) covers the stable and canary tracks behind nginx and the playbook
that starts, promotes, and rolls back a canary.

## Pipeline design

![Pipeline design: CI, release and staging, production canary, and runtime monitoring](docs/pipeline.png)

The source is [`docs/pipeline.drawio`](docs/pipeline.drawio). After editing it in draw.io,
re-export the PNG with the diagram embedded:

```bash
drawio --export --format png --scale 2 --border 20 --embed-diagram --output docs/pipeline.png docs/pipeline.drawio
```

## Required pipeline elements

- [x] GitHub Actions
- [x] A linting step
- [x] A testing step
- [x] Secret management through GitHub
- [x] An Ansible playbook to configure a staging / test environment
- [x] Branch protection rules
- [x] A release branch trigger
- [x] A deployment strategy (canary releasing or "big flip"): canary releasing, gated on metrics
- [x] Deployment in a container

## Infrastructure

Two Linux VMs, staging and production, run the app. [`ansible/provision.yml`](ansible/provision.yml)
configures both; [`ansible/README.md`](ansible/README.md) covers the steps for each reservation.

GitHub-hosted runners are disabled for this repository, so every workflow runs on self-hosted
runners on the two VMs, registered by [`ansible/runners.yml`](ansible/runners.yml) with the
labels `vm` plus `staging` or `production`. Workflows run only while a reservation is up.

## Checks

The [CI workflow](.github/workflows/ci.yml) runs on every pull request into `dev`, `main`, and
`release/*`, and on every push to `dev` or a `release/*` branch. The release workflow opens a
release's pull request into `main` with `GITHUB_TOKEN`, which starts no workflows, so that pull
request takes its checks from the push to the release branch:

- **Lint**: actionlint, ShellCheck on every tracked shell script, yamllint, and ansible-lint,
  each in a container pinned to the version used locally.
- **Test**: the release version rules, the release script and notification tests, the canary
  gate unit tests, the test alert script tests, the monitoring config and rule tests, and the
  canary routing test against stand-in containers.

The same checks run locally from the repository root, with Docker running:

```bash
tests/resolve-release-version.test.sh && tests/release-scripts.test.sh && tests/notify-discord.test.sh && tests/send-test-alert.test.sh && python3 -m unittest discover -s tests -p 'test_*.py' && scripts/check-monitoring.sh && tests/canary-routing.test.sh
```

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

- A pull request is required before merging. It needs no approving review, since the team
  has one member.
- Conversations must be resolved before merging.
- Force pushes and branch deletion are blocked.
- The rules apply to administrators.
- The CI workflow's `Lint` and `Test` jobs must pass, on a branch that is up to date with its
  base. CI runs on the VM runners, so a pull request can merge only while a reservation is
  up. The container build check joins these when the app's image build exists.

## Cutting a release

Pushing a `release/*` branch starts the [release workflow](.github/workflows/release.yml).
Its first job reads the version from the branch name and fails unless the branch is named
`release/MAJOR.MINOR.PATCH`, for example `release/1.2.0`.

Branch protection blocks deleting release branches, so check the version with a dry run on
`dev` before cutting one:

```bash
gh workflow run release.yml --ref dev -f version=1.2.0
```

Then cut the release branch from an up-to-date `dev` and push it:

```bash
git switch dev && git pull --ff-only && git switch -c release/1.2.0 && git push -u origin release/1.2.0
```

`tests/resolve-release-version.test.sh` covers the version rules.

## License

Original work in this repository is under the [MIT License](LICENSE).
