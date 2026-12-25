#!/bin/sh
# Runs the server for the web app's real-server browser tests: its own database, emptied on
# every start, on port 8001. Used by apps/web/playwright.config.ts. Needs `pnpm db`.
set -e
cd "$(dirname "$0")"
# The feed in real-server.spec.ts is served from this machine, which counts as a private network.
# A second one beside it, for the iPhone tests on two simulators, has its own name and port.
export MUNIM_DEBUG=1 MUNIM_DB_NAME="${MUNIM_E2E_DB:-munim_e2e}" MUNIM_ALLOW_PRIVATE_FEEDS=1
# Passphrases are hashed quickly here, and only here (see munim/settings_e2e.py).
export DJANGO_SETTINGS_MODULE=munim.settings_e2e
# Its files (fetched images) go in a folder of their own, not beside the owner's.
MUNIM_DATA_DIR="$(mktemp -d)"
export MUNIM_DATA_DIR

uv run python - <<'PY'
import os

import psycopg
from psycopg import sql

name = os.environ["MUNIM_DB_NAME"]

# Connect to the development database to create the test one beside it, if it is not there.
dsn = (
    f"host={os.environ.get('MUNIM_DB_HOST', '127.0.0.1')} "
    f"port={os.environ.get('MUNIM_DB_PORT', '5433')} "
    f"user={os.environ.get('MUNIM_DB_USER', 'munim')} "
    f"password={os.environ.get('MUNIM_DB_PASSWORD', 'munim')} dbname=munim"
)
with psycopg.connect(dsn, autocommit=True) as connection:
    exists = connection.execute("select 1 from pg_database where datname = %s", [name]).fetchone()
    if not exists:
        connection.execute(sql.SQL("create database {}").format(sql.Identifier(name)))
PY

uv run python manage.py migrate --no-input >/dev/null
uv run python manage.py flush --no-input >/dev/null
exec uv run python manage.py runserver "${MUNIM_E2E_PORT:-8001}" --noreload
