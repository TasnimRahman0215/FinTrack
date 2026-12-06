# FinTrack

A simple, self-hosted personal finance tracker for a household.
Connect bank, credit card and brokerage accounts through [SimpleFIN Bridge](https://beta-bridge.simplefin.org),
then see **your own** finances, **another member's** shared finances, or the **whole household** together.

- Runs anywhere Docker runs (home server, Raspberry Pi, a free cloud VM); your data stays on your machine
- Works on phone and desktop in the browser
- Read-only: FinTrack can never move money
- The only cost is SimpleFIN Bridge ($15/year)

## Quick start
Install [Docker](https://docs.docker.com/get-docker/) (on a Mac, [OrbStack](https://orbstack.dev)
works too), then:

```bash
git clone https://github.com/TasnimRahman0215/FinTrack.git
cd FinTrack
docker compose up -d --build
```
Open <http://localhost:3000> and create your account. Then connect your banks: set up
[SimpleFIN Bridge](docs/simplefin.md) ($15/year), and paste its setup token into
**Settings → Add SimpleFIN connection**.

That's all the setup there is. On first start FinTrack generates its two keys (`SECRET_KEY` and
`ENCRYPTION_KEY`) and keeps them with your data. Copy them into your password manager. You'll need them
to move FinTrack to another computer:

```bash
docker compose exec backend fintrack show-keys
```

Once backups are on, this also prints the backup password. On a new computer, paste the whole output
into `backend/.env`.

## Highly recommended next steps

- **[Connect your banks with SimpleFIN Bridge](docs/simplefin.md):** getting a setup token, how
  syncing works, and trying it with demo data.
- **[Use it from other devices with Tailscale](docs/tailscale.md):** a private HTTPS address like
  `https://fintrack.<your-tailnet>.ts.net`.
- **[Back up to an external disk](docs/backup-local.md):** encrypted hourly backups.
- **[Back up off-site to a free Google Cloud VM](docs/backup-google-vm.md):** append-only backups
  that ransomware can't delete, and alerts on your phone if FinTrack or the backups stop.


## Status

Phase 1 (foundation) is done:

- Sign up and log in from the web UI. Each signup creates a household with that person as owner.
- SimpleFIN connections with automatic background sync (every 6 hours) and a "Sync now" button
- Accounts grouped by type. Each account has an owner (a person or joint), a visibility (shared or private), and can be hidden.
- Manual accounts (cash, Venmo...) and manual transactions
- Dashboard: net worth, assets vs liabilities, breakdown by person and by account type, recent transactions
- Transactions list with search, account filter and infinite scroll
- A **Me / member / Household** switcher on every page

Next up: family invites (reader/contributor), categories, date ranges, charts, investments,
and CSV import. See [docs/architecture.md](docs/architecture.md#roadmap).

## Good to know

- FinTrack only listens on this computer (`localhost`) until you set up Tailscale or another HTTPS
  proxy.
- Data lives in the `fintrack-data` Docker volume (SQLite). Run it on an **encrypted disk**
  (FileVault, BitLocker, LUKS): the database itself isn't encrypted.
- Optional settings go in `backend/.env` (copy `backend/.env.example`; every line has a default).
  Apply changes with `docker compose up -d`.
- Once everyone in your household has signed up, set `ALLOW_SIGNUP=false` in `backend/.env`.
  Until then, anyone who can reach the server can create an account.
- Newly synced accounts are private to whoever connected them. Share them from the **Accounts** page.
- Forgot a password? `docker compose run --rm backend fintrack reset-password you@example.com`.
- One-off encrypted backup: `docker compose exec backend fintrack backup` (restore with
  `fintrack restore-backup <file> --to <path>`).
- To use Postgres in Docker, set `DATABASE_URL` in the `.env` next to `docker-compose.yml`
  (see `.env.example`); a `DATABASE_URL` in `backend/.env` is ignored there.
- `SECRET_KEY` and `ENCRYPTION_KEY` are **not** from SimpleFIN. The only SimpleFIN value is the
  **setup token**, and you paste it into the app (see [docs/simplefin.md](docs/simplefin.md)).

## Local development (no Docker)

Requirements: Python 3.12+ with [uv](https://docs.astral.sh/uv/), Node 20.19+.

```bash
# Backend: http://localhost:8000 (API docs at /api/docs)
cd backend
uv venv .venv && source .venv/bin/activate
uv sync --active                  # installs everything into backend/.venv
cp .env.example .env              # optional; keys are generated into data/keys.env on first start
alembic upgrade head
uvicorn app.main:app --reload

# Frontend: http://localhost:5173 (forwards /api to the backend)
cd frontend
npm install
npm run dev
```

The Vite dev server listens on your network too, so you can open `http://<your-computer-ip>:5173` on your phone.

Tests and lint:

```bash
cd backend && pytest && ruff check . && ruff format --check .
cd frontend && npm run lint && npm run build
```

## How it fits together

```text
Browser ──► frontend (nginx / Vite) ──/api──► backend (FastAPI) ──► SQLite or Postgres
                                                    │
                                                    └─► SimpleFIN Bridge ──► your banks
```

The frontend and backend are independent projects with separate Docker images. They only share the
`/api/v1` HTTP contract. Details are in [docs/architecture.md](docs/architecture.md), and
[CONTRIBUTING.md](CONTRIBUTING.md) explains how to add a feature.

## License

MIT
