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

- Installs `docker.io`, `docker-compose-v2`, `docker-buildx`, `nftables`, `ansible-core`,
  `python3`, and `curl`. Without buildx, `docker build` falls back to the deprecated legacy
  builder. nginx runs as a container in the [compose stack](../deploy/README.md).
- Creates `gh-runner`, a local system user that may run Docker and owns `/opt/coffee`. The VM host
  resolves directory accounts through sssd, so a plain name such as `runner` can be a real person's
  user name. The hyphen rules that out, and the playbook refuses any deploy user that resolves
  from the directory instead of `/etc/passwd`.
- Lets one outside address reach the app port, as [The app port](#the-app-port) describes.

A second run reports `changed=0`.

### The app port

The app port takes outside connections from one address only: the control node's, as the VM
sees it, or `-e app_allowed_source=<address>`. It must be an IPv4 address, because the port
listens on IPv4 only ([`deploy/compose.yml`](../deploy/compose.yml)).

Docker DNATs a published port in `PREROUTING` and routes it through `FORWARD`, so an `INPUT`
rule never sees that traffic. [`coffee-app-firewall.sh`](files/coffee-app-firewall.sh) loads an
nftables table of its own, `coffee-app`, whose chain sees forwarded traffic just before Docker's
chains do (`priority filter - 1`). A drop there is final. Its one rule drops each connection that
Docker forwards to the app port (`ct status dnat`). Connections from the allowed address, and
connections that arrive on Docker's bridges (`docker0`, `br-*`), pass, so containers and the
app's replies still get through.

The rule stays out of Docker's `DOCKER-USER` chain. Docker's iptables cannot read native nft
rules in that chain. So after each Docker restart, Docker leaves its own accept rules above the
chain, and every address gets in.

A reboot clears the rule, so [`coffee-app-firewall.service`](files/coffee-app-firewall.service)
loads it again whenever Docker starts. The service runs before Docker, so the port is never open
while a container publishes it. Each run of the playbook checks the rule with
`coffee-app-firewall --check` and restarts the service when the rule is missing or names another
address. To see the rule, and how many connections it dropped, run
`sudo nft list table ip coffee-app` on a VM.

## runners.yml

CI runs on GitHub's hosted runners, and the release, canary, and stack workflows run on the VMs.
[`runners.yml`](runners.yml) installs the GitHub Actions runner on each one:

- The pinned runner release is checked against its published SHA-256 before it is unpacked.
- The runner runs as `gh-runner` under systemd, labelled `staging` or `production` plus `vm`,
  on top of GitHub's `self-hosted`, `Linux`, and `X64`.
- The one-hour registration token comes from the control node's `gh` inside the run, with
  logging off, so it never appears in output. Logging off also hides `gh`'s errors, so the
  playbook first makes sure that `gh` is an admin of the repository, and says why when it is not.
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
