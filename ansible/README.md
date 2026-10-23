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
   mkdir -p ~/.cache/coffee-pipeline && ssh -fNM -o ControlPersist=10h -o ControlPath=~/.cache/coffee-pipeline/cm-%C -o UserKnownHostsFile=~/.cache/coffee-pipeline/known_hosts -o StrictHostKeyChecking=accept-new <ssh-user>@<vm-address>
   ```

   Host keys go to `~/.cache/coffee-pipeline/known_hosts`, never `~/.ssh/known_hosts`. Delete it when a
   new reservation reuses an address with a new key.
3. Provision both VMs:

   ```bash
   ansible-playbook ansible/provision.yml
   ```

   The VM host gives the reserving user passwordless sudo. Elsewhere, add `--ask-become-pass`.

## provision.yml

[`provision.yml`](provision.yml) configures the staging and production VMs the same way:

- Installs `docker.io`, `docker-compose-v2`, `ansible-core`, `python3`, and `curl`. nginx runs
  as a container in the [compose stack](../deploy/README.md).
- Creates `gh-runner`, a local system user that may run Docker and owns `/opt/coffee`. The VM host
  resolves directory accounts through sssd, so a plain name such as `runner` can be a real person's
  user name. The hyphen rules that out, and the playbook refuses any deploy user that resolves
  from the directory instead of `/etc/passwd`.
- Opens port 80 in nftables ahead of the VM image's reject rule, only to the control node's address as
  the VM sees it. The rule carries the comment `coffee-app`, so a re-run never adds it twice.
  The VM host rebuilds its rules each reservation, so the playbook runs again for each one.

A second run reports `changed=0`.

## canary.yml

[`canary.yml`](canary.yml) shifts traffic between the stable and canary tracks on a VM. See
[`deploy/README.md`](../deploy/README.md).
