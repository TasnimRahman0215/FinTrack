# Back up off-site (free Google Cloud VM)

This keeps a copy of your backups on a free Google Cloud VM, reached only through Tailscale. It's
append-only: FinTrack can add backups but never delete them, so ransomware can't destroy them either.

Set up [Tailscale](tailscale.md) first.

1. **Create the VM.** In Google Cloud, go to **Compute Engine → Create instance** and choose:
   - Name: `backup-vm`
   - Region: `us-west1`, `us-central1` or `us-east1`
   - Machine type: `e2-micro`
   - Boot disk: Debian 12, **Standard persistent disk**, 30 GB. The default "Balanced" disk isn't free.
2. **Set it up.** Click **SSH** next to the VM, then **Upload file**, and upload
   `deploy/backup-vm/setup.sh` from this repo. Then run `sudo sh setup.sh` and open the Tailscale link
   when it shows one.

   At the end it prints one line, `RESTIC_REPO_VM=...`. In the Tailscale admin console, choose
   **Disable key expiry** for `backup-vm`.
3. **Connect FinTrack.** On the FinTrack computer, add that line to `backend/.env`, then:

   ```bash
   grep -q COMPOSE_PROFILES .env || echo "COMPOSE_PROFILES=backup" >> .env
   docker compose up -d
   docker compose exec backend fintrack show-keys     # save in your password manager
   ```

To check it's working, run `docker compose logs backup`. You should see `backed up to vm`.

## Test a restore

Do this every few months:

```bash
docker compose run --rm backup restore-test vm
```

To restore for real, follow the [disk guide's restore steps](backup-local.md#restore) with `vm` in
place of `ssd`.

## Optional: get an email if backups stop

1. Create a free check at [healthchecks.io](https://healthchecks.io) with a period of 1 hour.
2. Add its ping URL to `backend/.env`:

   ```bash
   BACKUP_PING_URL=https://hc-ping.com/...
   ```

3. Run `docker compose up -d`.

## Upkeep

The VM never deletes old backups. About once a year, check its free space with
`tailscale ssh <user>@backup-vm df -h /`. If it's getting full, trim old backups on the VM (it asks for
your `RESTIC_PASSWORD`):

```bash
sudo docker run --rm -it -v /srv/fintrack-backup/rest-server/fintrack:/repo \
  restic/restic:0.20.0 -r /repo forget --keep-daily 60 --keep-monthly 60 --prune
```

## Problems

| In `docker compose logs backup` | Fix |
| --- | --- |
| `401 Unauthorized` | The `RESTIC_REPO_VM` line was copied wrong. |
| `no such host` or a timeout | Run `tailscale status` on both machines. |
