#!/bin/sh
# Sets up FinTrack's off-site backup VM (Debian or Ubuntu): swap, automatic security updates,
# Docker, Tailscale and an append-only restic rest-server, published on your tailnet over HTTPS
# and reachable from nowhere else. Guide: docs/backup-google-vm.md.
#
# Run on the VM: sudo sh setup.sh      (safe to run again)
#
# The VM only ever stores restic-encrypted data: it never gets FinTrack's keys, the backup
# password or a readable database. The image is pinned by digest (bump the tag and digest together).
set -eu

DIR=/srv/fintrack-backup

[ "$(id -u)" -eq 0 ] || { echo "Run it with sudo: sudo sh setup.sh" >&2; exit 1; }
step() { printf '\n==> %s\n' "$*"; }

step "Swap (an e2-micro has only 1 GB of RAM)"
if ! grep -q '^/swapfile ' /etc/fstab; then
    fallocate -l 1G /swapfile
    chmod 600 /swapfile
    mkswap /swapfile >/dev/null
    echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi
swapon /swapfile 2>/dev/null || true

step "Automatic security updates"
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq unattended-upgrades curl >/dev/null

step "Docker"
command -v docker >/dev/null || curl -fsSL https://get.docker.com | sh

step "Tailscale"
command -v tailscale >/dev/null || curl -fsSL https://tailscale.com/install.sh | sh
if ! tailscale status >/dev/null 2>&1; then
    echo "Open the link below to add this VM to your tailnet:"
    tailscale up --ssh --hostname=backup-vm
fi

step "Backup server (append-only)"
mkdir -p "$DIR"
cd "$DIR"
cat > docker-compose.yml <<'YAML'
# Written by FinTrack's deploy/backup-vm/setup.sh. Listens on 127.0.0.1 only;
# `tailscale serve` publishes it on the tailnet.
services:
  rest-server:
    image: restic/rest-server:0.15.0@sha256:5922067eb6f1ed8a632bc56101677ab4968a3b88a28806423e95ebb5eeecdebb
    environment:
      # --append-only: FinTrack can add backups but never delete or change them, so ransomware
      #   or an intruder on the FinTrack computer can't destroy this copy.
      # --private-repos: each login only reaches its own folder (/fintrack/).
      OPTIONS: "--append-only --private-repos"
    volumes:
      - ./rest-server:/data
    ports:
      - "127.0.0.1:8000:8000"
    security_opt: ["no-new-privileges:true"]
    restart: unless-stopped
YAML
docker compose up -d --quiet-pull --remove-orphans

password=""
if [ ! -s rest-server/.htpasswd ]; then
    sleep 3  # let rest-server create its (empty) user file
    password=$(head -c 18 /dev/urandom | base64 | tr -d '/+=')
    docker compose exec -T rest-server create_user fintrack "$password" >/dev/null 2>&1
    docker compose restart rest-server >/dev/null 2>&1
fi

step "Publishing on your tailnet over HTTPS"
tailscale serve --bg --https=443 http://127.0.0.1:8000 >/dev/null
name=$(tailscale status --json | sed -n 's/.*"DNSName": *"\([^"]*\)\.".*/\1/p' | head -n 1)

echo
echo "Done. Add this line to backend/.env on your FinTrack computer:"
echo
if [ -n "$password" ]; then
    echo "  RESTIC_REPO_VM=rest:https://fintrack:$password@$name/fintrack/"
else
    echo "  (already set up earlier: use the RESTIC_REPO_VM line you saved then)"
fi
echo
echo "Then, in the Tailscale admin console, choose Disable key expiry for backup-vm."
