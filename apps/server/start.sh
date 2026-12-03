#!/bin/bash
# The install's one container: brings the database up to date, then runs the web server and
# the job worker together. If either stops, so does the container, and Docker starts it again.
set -euo pipefail
cd "$(dirname "$0")"

# Signs sessions. Unless the install supplies one, it is made once and kept with the data, like
# the master key, so it is never a value anyone could guess.
if [ -z "${MUNIM_SECRET_KEY:-}" ]; then
  key="${MUNIM_DATA_DIR:?}/secret.key"
  if [ ! -s "$key" ]; then
    (umask 077 && python -c 'import secrets; print(secrets.token_urlsafe(64))' >"$key.new")
    mv "$key.new" "$key"
  fi
  MUNIM_SECRET_KEY="$(cat "$key")"
  export MUNIM_SECRET_KEY
fi

python manage.py migrate --no-input

stopping=0
trap 'stopping=1; kill -TERM "$worker" "$server" 2>/dev/null' TERM INT

# Several jobs at once: one slow fetch must not hold up every other job. A task's own lock
# still keeps two runs of it apart.
python manage.py procrastinate worker --concurrency 4 &
worker=$!
# Threads, not more processes: requests mostly wait on the database or on a source. Two
# processes unless the install says otherwise: each is about 220 MB, and one is enough for
# one person on a server with a gigabyte of memory.
# Its log has each request's path but not what follows the question mark: that holds what
# was searched for, and the code Google sends back when YouTube is connected.
gunicorn munim.wsgi --bind 0.0.0.0:8000 --workers "${MUNIM_WEB_PROCESSES:-2}" --threads 16 --access-logfile - \
  --access-logformat '%(h)s %(t)s "%(m)s %(U)s %(H)s" %(s)s %(b)s' \
  --no-control-socket &
server=$!

wait -n "$worker" "$server" || true
kill -TERM "$worker" "$server" 2>/dev/null || true
wait || true
# Asked to stop is a clean exit; anything else is a failure Docker should restart.
[ "$stopping" = 1 ]
