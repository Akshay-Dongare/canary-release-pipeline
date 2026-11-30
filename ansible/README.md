# Ansible

Playbooks for the VMs. Run them from the repository root, where
[`ansible.cfg`](../ansible.cfg) points at the local inventory and the SSH settings.

## Each reservation

VM reservations get new addresses and host keys every time, so these steps repeat per
reservation.

1. Copy [`inventory.example.ini`](inventory.example.ini) to `ansible/inventory.ini`, which git
   ignores, and fill in the staging and production addresses and your SSH user name.
2. Open one SSH session per VM. Ansible reuses it for 10 hours, so the login password is typed
   once per VM. Type it within two minutes; the VM drops a login that waits longer.

   ```bash
   mkdir -p ~/.cache/coffee-pipeline && ssh -fNM -o ControlPersist=10h -o ServerAliveInterval=60 -o ControlPath=~/.cache/coffee-pipeline/cm-%C -o UserKnownHostsFile=~/.cache/coffee-pipeline/known_hosts -o StrictHostKeyChecking=accept-new <ssh-user>@<vm-address>
   ```

   The keepalive every 60 seconds stops the network dropping the idle session; without it, one
   died four hours in. Host keys go to `~/.cache/coffee-pipeline/known_hosts`, never `~/.ssh/known_hosts`.
   Delete it when a new reservation reuses an address with a new key.
3. Provision both VMs:

   ```bash
   ansible-playbook ansible/provision.yml
   ```

   The VM host gives the reserving user passwordless sudo. Elsewhere, add `--ask-become-pass`.
4. Register the GitHub Actions runners, with `gh` logged in as the repository admin
   (`gh auth switch -u Akshay-Dongare`):

   ```bash
   ansible-playbook ansible/runners.yml
   ```

## provision.yml

[`provision.yml`](provision.yml) configures the staging and production VMs the same way:

- Installs `docker.io`, `docker-compose-v2`, `docker-buildx`, `ansible-core`, `python3`, and
  `curl`. Without buildx, `docker build` falls back to the deprecated legacy builder. nginx runs
  as a container in the [compose stack](../deploy/README.md).
- Creates `gh-runner`, a local system user that may run Docker and owns `/opt/coffee`. The VM host
  resolves directory accounts through sssd, so a plain name such as `runner` can be a real person's
  user name. The hyphen rules that out, and the playbook refuses any deploy user that resolves
  from the directory instead of `/etc/passwd`.
- Restricts the app port to one address, the control node's as the VM sees it, or
  `-e app_allowed_source=<address>`. Docker DNATs a published port and routes it through
  `FORWARD`, past the VM image's `INPUT` reject, so the rules go in Docker's `DOCKER-USER` chain: an
  accept for that address above a drop for every other address on `eth*`. Both match only DNAT'd
  connections (`ct status dnat`), so containers' outbound traffic and its replies pass. The
  playbook rewrites both when either is missing or names another address. The VM host and Docker rebuild
  these chains, so the playbook runs again for each reservation.

A second run reports `changed=0`.

## runners.yml

CI runs on GitHub's hosted runners, and the release, canary, and stack workflows run on the VMs.
[`runners.yml`](runners.yml) installs the GitHub Actions runner on each one:

- The pinned runner release is checked against its published SHA-256 before it is unpacked.
- The runner runs as `gh-runner` under systemd, labelled `staging` or `production` plus `vm`,
  on top of GitHub's `self-hosted`, `Linux`, and `X64`.
- The one-hour registration token comes from the control node's `gh` inside the run, with
  logging off, so it never appears in output.
- The VM image's sudo rule covers root only and the runner's `config.sh` refuses root, so root
  registers the runner through `runuser`.
- `--replace` re-registers a reimaged VM under its old name. A re-run on a registered VM
  changes nothing.

Those workflows reach the runners only while a reservation is up.

## stack.yml

[`stack.yml`](stack.yml) runs on a VM's runner from the stack workflow. It copies the compose
file, nginx config, and monitoring config into `/opt/coffee`, records `GRAFANA_ADMIN_PASSWORD`
and `DISCORD_WEBHOOK_URL` from the workflow's secrets in `.env` with logging off, and starts
Prometheus, Alertmanager, and Grafana. It reloads Prometheus and Alertmanager when their config
changes and restarts Grafana whenever its provisioning or dashboards are newer than the running
Grafana, since Grafana reads those only at start; comparing with Grafana's start time also
catches files an earlier or failed run copied. It refuses to run without a Grafana password, and a second run changes
nothing.

## canary.yml

[`canary.yml`](canary.yml) shifts traffic between the stable and canary tracks on a VM. See
[`deploy/README.md`](../deploy/README.md).
