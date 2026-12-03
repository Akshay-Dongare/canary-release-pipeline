# Deploy

[`compose.yml`](compose.yml) runs the app as two tracks behind nginx on each VM:

- `app-stable` serves every request outside a release.
- `app-canary` runs only during a release, under the `canary` profile.
- `nginx` listens on `HTTP_PORT` (80 by default), on IPv4 only, and splits requests between the
  tracks. It takes outside connections from one address only (see
  [The app port](../ansible/README.md#the-app-port)).
- `prometheus`, `alertmanager`, and `grafana` watch both tracks, on loopback only. See
  [`monitoring/README.md`](../monitoring/README.md).

[`ansible/stack.yml`](../ansible/stack.yml) syncs this file, [`nginx/nginx.conf`](nginx/nginx.conf),
and the monitoring config into the deploy directory on the VM, `/opt/coffee`. Ansible also writes
`.env`, with `STABLE_IMAGE`, `CANARY_IMAGE`, `HTTP_PORT`, and the monitoring secrets, and
`nginx/conf.d/upstream.conf` with the current split.

## Shifting traffic

[`ansible/canary.yml`](../ansible/canary.yml) takes `canary_action`:

- `deploy` with `image`: the image becomes the only track.
- `start` with `image` and `canary_weight` (a whole number from 1 to 99, 10 by default): the
  image starts beside stable and takes that share of requests.
- `promote`: all traffic moves to the canary, stable is recreated on the canary's image,
  traffic moves back to stable, and the canary is removed.
- `rollback`: all traffic returns to stable and the canary is removed.

The deploy jobs run it on the VM itself:

```bash
ansible-playbook -i localhost, -c local ansible/canary.yml -e canary_action=start -e image=<image> -e canary_weight=10
```

`deploy_dir` (`/opt/coffee`), `compose_project` (`coffee`), and `http_port` (80) override the
defaults.

Three details keep the split exact and requests safe:

- nginx runs one worker, so weighted round-robin sends exactly 10 of every 100 requests to a
  10% canary.
- nginx mounts the `conf.d` directory rather than the file. Ansible replaces `upstream.conf`
  atomically, and a single-file mount would keep the old copy.
- Each reload waits until every worker on the old config has exited, which nginx allows only
  once that worker's requests finish. Requests still in flight on the old split complete before
  a track is removed, even for an app that exits at once on SIGTERM.

## Reaching the app

nginx publishes port 80, and [`ansible/provision.yml`](../ansible/provision.yml) lets one outside
address reach it, the control node's by default (see
[The app port](../ansible/README.md#the-app-port)). The provider's network also drops port 80
from outside before it reaches a VM, so from outside the provider's network reach the app through
an SSH tunnel:

```bash
ssh -N -L 8080:127.0.0.1:80 <ssh-user>@<vm-address>
```

Then open <http://localhost:8080/coffees>.

## Releasing a canary

The [Canary release workflow](../.github/workflows/canary.yml) runs a whole release on the
staging or production runner:

1. It syncs the stack with `ansible/stack.yml`.
2. With `action=canary`, it starts the image as a canary at `canary_weight` (10% by default).
3. It drives `GET /coffees` and `POST /order` through nginx with k6
   ([`scripts/release/traffic.js`](../scripts/release/traffic.js)) for the analysis window (`window`,
   5 minutes by default) plus 30 seconds, so the gate's window holds only this canary.
4. It runs the [canary gate](../monitoring/README.md#canary-gate) over the window, promotes on
   `promote`, and otherwise rolls back and fails the run. A canary that fails to start or serve
   is rolled back too.
5. It posts the outcome to Discord, promoted in green or rolled back in red, with the VM, the
   image, the gate's report, and a link to the run. A failed post never changes the outcome.

Merging a release's pull request into `main` starts it on production with the defaults. It finds
the `release/X.Y.Z` branch the push merged and releases that version as a canary, or as the only
track when production has no stable track yet, as on a fresh reservation. A release that
reaches production tags the merge commit `vX.Y.Z`; a rolled-back one is never tagged. The image
is the app, built from that commit's `app/` as `coffee-app:X.Y.Z`.

`action=deploy` makes the image the only track, with no canary. Without an `image`, a
dispatched run builds the app from the dispatched commit, tagged with `version`. With
`-f source=standin` it builds the stand-in instead, which takes `standin_fail_ratio` and
`standin_latency` (seconds added to every response), so a rollback can be drilled without a
release branch; the app refuses both, since a faulty app release is a change on its branch:

```bash
gh workflow run canary.yml -f action=deploy -f source=standin -f version=1.0.0
```

```bash
gh workflow run canary.yml -f action=canary -f source=standin -f version=2.0.0 -f standin_fail_ratio=0.2
```

```bash
gh workflow run canary.yml -f action=canary -f source=standin -f version=2.1.0 -f standin_latency=0.1
```

The first deploys a stable track. The second releases a canary that fails 20% of
`GET /coffees`, and the third one that answers 100ms slower; the gate rolls back both, on error
ratio and on p95 latency. `-f target=staging` releases on staging, and `-f image=<image>`
releases an image that already exists on the VM.

## Staging

Every push to a `release/*` branch deploys that version on staging as the only track, through
the same `ansible/canary.yml`, and runs [`scripts/release/smoke-test.sh`](../scripts/release/smoke-test.sh)
through nginx: `GET /coffees` must answer 200 with a JSON list and `POST /order` with
`{"coffeeId": 1, "quantity": 1}` 201, each
retried while the release warms up. Then k6 drives both routes for 30 seconds and fails the
release if more than 1% of requests fail or p95 latency passes 500ms. A canary window runs the
same script without thresholds, since the gate judges the canary. A failure stops the release
before its pull request into `main` opens and posts it to Discord in red.
The staging job shares the canary workflow's `release-staging` group, so they never deploy at
once. On a VM, `scripts/release/smoke-test.sh http://127.0.0.1` runs the same checks.

## Tests

```bash
tests/canary-routing.test.sh
```

It builds the stand-in app in [`tests/standin/`](../tests/standin/) as three versions and drives
the playbook through a deploy, a 10% canary, a promotion, and a rollback, with four clients
sending `GET /coffees` and `POST /order` throughout. It needs Docker and Ansible, and takes
about two minutes. If a case fails and the playbook also failed, the case prints the last five
lines of the playbook's log.
