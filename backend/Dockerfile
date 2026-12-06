# FinTrack API image. Built by docker-compose.yml (`build: ./backend`).
# backend/.dockerignore keeps .env, data/ and tests out of the image.
# Base images are pinned by digest (tag kept for readability), so a changed or compromised
# upstream image can't slip into a build. Dependabot proposes digest updates (.github/dependabot.yml).
#
# Two targets: `app` (the API, what docker-compose.yml's backend runs) and `backup` (app + restic,
# for the optional backup service). The app image doesn't carry restic.
FROM restic/restic:0.20.0@sha256:93999df80d4ac6cb148e82d2ef1fe6a81996f17ff535e772723538211b31555a AS restic

FROM python:3.12-slim@sha256:5e2bdb1b0d542d5039cffb8181c65930093949194a65c365dfb1b0fe13a4fa5b AS app

COPY --from=ghcr.io/astral-sh/uv:0.11@sha256:77280f2f771df71f90786c314fe1bbc1e023feac652969bbf139c280babf2eb7 /uv /usr/local/bin/uv

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy \
    UV_PROJECT_ENVIRONMENT=/app/.venv

WORKDIR /app

# Install dependencies first so code changes don't invalidate this layer.
COPY pyproject.toml uv.lock .python-version ./
RUN uv sync --frozen --no-dev --extra postgres --no-install-project

COPY . .
RUN uv sync --frozen --no-dev --extra postgres

# KEYS_FILE: SECRET_KEY and ENCRYPTION_KEY are generated there on first start, unless set in .env.
# ENVIRONMENT=production refuses to start without a real SECRET_KEY and hides /api/docs.
# FORWARDED_ALLOW_IPS: uvicorn only trusts X-Forwarded-For from these addresses (the frontend's
# nginx, on a private Docker network). Trusting "*" would let any client pick its own IP and
# dodge the login rate limits.
ENV PATH="/app/.venv/bin:$PATH" \
    DATABASE_URL=sqlite:////data/fintrack.db \
    KEYS_FILE=/data/keys.env \
    ENVIRONMENT=production \
    FORWARDED_ALLOW_IPS="127.0.0.1,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16"

# Run as an unprivileged user; /data is the volume holding the SQLite database.
RUN useradd --system --uid 10001 fintrack \
    && mkdir -p /data \
    && chown fintrack /data
USER fintrack
VOLUME ["/data"]
EXPOSE 8000

HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
    CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/api/v1/health', timeout=4)"

# Apply migrations, then serve. One worker: the in-process scheduler must run only once.
# umask 077: every file the app creates (database, backups) is readable by its own user only.
CMD ["sh", "-c", "umask 077 && alembic upgrade head && exec uvicorn app.main:app --host 0.0.0.0 --port 8000 --proxy-headers"]

# Backup service (docker-compose.yml, profile "backup"): hourly restic snapshots of the database.
# See docker/backup.sh and docs/backup-local.md. /cache holds restic's local cache.
FROM app AS backup
USER root
COPY --from=restic /usr/bin/restic /usr/local/bin/restic
COPY docker/backup.sh /usr/local/bin/fintrack-backup
RUN chmod 755 /usr/local/bin/fintrack-backup \
    && mkdir -p /cache \
    && chown fintrack /cache
USER fintrack
HEALTHCHECK NONE
ENTRYPOINT ["fintrack-backup"]
CMD ["loop"]
