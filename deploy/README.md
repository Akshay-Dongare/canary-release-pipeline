# Deploy

[`compose.yml`](compose.yml) runs the app as two tracks behind nginx on each VM:

- `app-stable` serves every request outside a release.
- `app-canary` runs only during a release, under the `canary` profile.
- `nginx` listens on `HTTP_PORT` (80 by default) and splits requests between the tracks.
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

## Tests

```bash
tests/canary-routing.test.sh
```

It builds the stand-in app in [`tests/standin/`](../tests/standin/) as three versions and drives
the playbook through a deploy, a 10% canary, a promotion, and a rollback, with four clients
sending `GET /coffees` and `POST /orders` throughout. It needs Docker and Ansible, and takes
about two minutes.
