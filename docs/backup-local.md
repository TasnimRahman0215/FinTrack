# Back up to an external disk

FinTrack backs up to a USB disk or SSD every hour. Backups are encrypted, and only changes take up
space. The disk keeps two days of hourly backups, then daily, weekly and monthly ones.

1. Plug in a disk named **`FinTrackBackup`**. On a Mac, use Disk Utility → Erase → APFS. On Linux or
   Windows, also do [this first](#not-on-a-mac).
2. In the `FinTrack` folder:

   ```bash
   echo "COMPOSE_PROFILES=backup" >> .env
   docker compose up -d
   ```

3. Save the keys again: they now include the backup password.

   ```bash
   docker compose exec backend fintrack show-keys
   ```

To check it's working, run `docker compose logs backup`. You should see `backed up to ssd`.

## Test a restore

Do this every few months. It checks the latest backup and changes nothing:

```bash
docker compose run --rm backup restore-test ssd
```

## Restore

```bash
docker compose stop backend frontend backup
docker compose run --rm --no-deps backup restore ssd latest
docker compose up -d
```

To go back further, list the backups with `docker compose run --rm backup snapshots` and use an ID
instead of `latest`.

**On a new computer:** clone the repo, paste your saved `show-keys` output into `backend/.env`, do
step 2's `echo` line, then run the restore commands above.

## Not on a Mac?

- **Linux:** mount the disk at `/media/<you>/FinTrackBackup`, add `BACKUP_DISKS_PATH=/media/<you>`
  to `.env`, then run `sudo install -d -o 10001 /media/$USER/FinTrackBackup/fintrack-restic`.
- **Windows:** add `BACKUP_DISKS_PATH=E:/` (your drive) to `.env`, and add
  `RESTIC_REPO_SSD=/disks/fintrack-restic` to `backup.env`.

## Problems

| In `docker compose logs backup` | Fix |
| --- | --- |
| `the backup disk isn't connected` | Plug the disk in. It must be named `FinTrackBackup`. |
| `wrong password` | Put the `RESTIC_PASSWORD` from your saved keys in `backend/.env`. |

To get an email when backups fail, see
[the off-site guide](backup-google-vm.md#optional-get-an-email-if-backups-stop) (works without the VM).
