# Back up off-site (free Google Cloud VM)

This keeps a second copy of your backups on a free VM. It's append-only: your computer can add backups
but never delete them, so ransomware can't destroy them either. The VM also alerts your phone if
FinTrack or the backups stop.

Set up [Tailscale](tailscale.md) first.

1. **Create the VM.** In Google Cloud, go to **Compute Engine → Create instance** and choose:
   - Name: `backup-vm`
   - Region: `us-west1`, `us-central1` or `us-east1`
   - Machine type: `e2-micro`
   - Boot disk: Debian 12, **Standard persistent disk**, 30 GB. The default "Balanced" disk isn't free.
2. **Run the setup script.** Click **SSH** next to the VM, then **Upload file**, and upload
   `deploy/backup-vm/setup.sh` from this repo. Then run:

   ```bash
   sudo sh setup.sh
   ```

   Open the Tailscale link when it shows one. At the end, the script prints three lines for
   `backup.env`. Save the password in your password manager.
3. **Close the VM to the internet.**
   - In Google Cloud, go to **VPC network → Firewall** and delete `default-allow-ssh` and
     `default-allow-rdp`. From now on, connect with `tailscale ssh <user>@backup-vm`.
   - In the Tailscale admin console, choose **Disable key expiry** for `backup-vm`.
4. **Set up alerts.**
   - On your phone, install the **ntfy** app and subscribe to a long random topic name.
   - Open `https://backup-vm.<your-tailnet>.ts.net:8443` and create an admin account.
   - Go to **Settings → Notifications → Setup Notification**. Choose ntfy, enter your topic, and
     turn on **Default enabled**.
   - Add a **Push** monitor named "FinTrack backups" with a heartbeat interval of `7200`. Copy its
     push URL.
   - Add an **HTTP(s)** monitor for `https://fintrack.<your-tailnet>.ts.net/api/v1/health`.
5. **Connect FinTrack.** On the FinTrack computer, create a file named `backup.env` in the `FinTrack`
   folder. Put in it the three lines from step 2, plus:

   ```bash
   BACKUP_PING_URL=<the push URL>
   # Only if you don't also back up to a disk:
   RESTIC_REPO_SSD=
   ```

6. Start it:

   ```bash
   grep -q COMPOSE_PROFILES .env || echo "COMPOSE_PROFILES=backup" >> .env
   docker compose up -d
   docker compose exec backend fintrack show-keys     # save again: now includes the backup password
   ```

   `docker compose logs backup` should show `backed up to vm`.

## Test a restore

Do this every few months:

```bash
docker compose run --rm backup restore-test vm
```

To restore for real, follow the [disk guide's restore steps](backup-local.md#restore) with `vm` in
place of `ssd`.

## Upkeep

The VM never deletes old backups. About twice a year, check its free space with
`tailscale ssh <user>@backup-vm df -h /`. If it's getting full, trim old backups on the VM (it asks
for your backup password):

```bash
sudo docker run --rm -it -v /srv/fintrack-backup/rest-server/fintrack:/repo \
  restic/restic:0.20.0 -r /repo forget --keep-daily 60 --keep-monthly 60 --prune
```

## Optional: lock down Tailscale

Tag the two machines: in the admin console, use **⋯ → Edit ACL tags** on each one. Then, under
**Access controls**, allow only the traffic this setup needs:

```jsonc
{
  "tagOwners": {"tag:fintrack": ["autogroup:admin"], "tag:backup-vm": ["autogroup:admin"]},
  "grants": [
    {"src": ["autogroup:admin"],  "dst": ["*"],             "ip": ["*"]},
    {"src": ["autogroup:member"], "dst": ["tag:fintrack"],  "ip": ["tcp:443"]},
    {"src": ["tag:fintrack"],     "dst": ["tag:backup-vm"], "ip": ["tcp:443", "tcp:8443"]},
    {"src": ["tag:backup-vm"],    "dst": ["tag:fintrack"],  "ip": ["tcp:443"]}
  ],
  "ssh": [{"action": "check", "src": ["autogroup:admin"], "dst": ["tag:backup-vm"], "users": ["autogroup:nonroot", "root"]}]
}
```

## Problems

| In `docker compose logs backup` | Fix |
| --- | --- |
| `401 Unauthorized` | `RESTIC_REST_PASSWORD` is wrong. |
| `no such host` or a timeout | Run `tailscale status` on both machines. |
