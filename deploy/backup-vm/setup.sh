#!/bin/sh
# Sets up FinTrack's off-site backup VM (Debian or Ubuntu): swap, automatic security updates,
# Docker, Tailscale, an append-only restic rest-server and Uptime Kuma, both published on your
# tailnet over HTTPS and listening nowhere else. Guide: docs/backup-google-vm.md.
#
# Run on the VM: sudo sh setup.sh      (safe to run again)
#
# The VM only ever stores restic-encrypted data: it never gets FinTrack's keys, the backup
# password or a readable database. Images are pinned by digest (bump the tag and digest together).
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

step "rest-server (append-only) and Uptime Kuma"
mkdir -p "$DIR"
cd "$DIR"
cat > docker-compose.yml <<'YAML'
# Written by FinTrack's deploy/backup-vm/setup.sh. Both services listen on 127.0.0.1 only;
# `tailscale serve` publishes them on the tailnet.
services:
  rest-server:
    image: restic/rest-server:0.15.0@sha256:5922067eb6f1ed8a632bc56101677ab4968a3b88a28806423e95ebb5eeecdebb
    environment:
      # --append-only: clients can add backups but never delete or change them, so ransomware or
      #   an intruder on the FinTrack computer can't destroy this copy.
      # --private-repos: each login only reaches its own folder (/fintrack/).
      OPTIONS: "--append-only --private-repos"
    volumes:
      - ./rest-server:/data
    ports:
      - "127.0.0.1:8000:8000"
    security_opt: ["no-new-privileges:true"]
    restart: unless-stopped

  uptime-kuma:
    image: louislam/uptime-kuma:2.5.13@sha256:d4cc60d8f4f2b103425ae4206ddbb2f2cc8f01b3280c7b9f9b4f1a5dc9eb279e
    volumes:
      - ./uptime-kuma:/app/data
    ports:
      - "127.0.0.1:3001:3001"
    security_opt: ["no-new-privileges:true"]
    restart: unless-stopped
YAML
docker compose up -d --quiet-pull

password=""
if [ ! -s rest-server/.htpasswd ]; then
    sleep 3  # let rest-server create its (empty) user file
    password=$(head -c 18 /dev/urandom | base64 | tr -d '/+=')
    docker compose exec -T rest-server create_user fintrack "$password" >/dev/null
    docker compose restart rest-server >/dev/null
fi

step "Publishing on your tailnet over HTTPS"
tailscale serve --bg --https=443 http://127.0.0.1:8000 >/dev/null
tailscale serve --bg --https=8443 http://127.0.0.1:3001 >/dev/null
name=$(tailscale status --json | sed -n 's/.*"DNSName": *"\([^"]*\)\.".*/\1/p' | head -n 1)

cat <<EOF

Done.

1. Put these lines in backup.env on your FinTrack computer:

     RESTIC_REPO_VM=rest:https://$name/fintrack/
     RESTIC_REST_USERNAME=fintrack
EOF
if [ -n "$password" ]; then
    echo "     RESTIC_REST_PASSWORD=$password"
    echo
    echo "   Save that password in your password manager: it isn't shown again."
else
    echo "     RESTIC_REST_PASSWORD=<the password you saved the first time>"
fi
cat <<EOF

2. Set up alerts in Uptime Kuma: https://$name:8443

3. Close the VM to the internet: in Google Cloud, VPC network -> Firewall, delete
   default-allow-ssh and default-allow-rdp. From now on: tailscale ssh <user>@backup-vm
EOF
