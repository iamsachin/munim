#!/bin/sh
# Looks at, or upgrades, an owner's online Munim over ssh.
#
#   live.sh status          what is running, its version, health, disk and memory
#   live.sh upgrade         pull main, rebuild, wait until it is healthy, say what came of it
#   live.sh logs [lines]    the end of the app's log (80 lines unless told)
#
# Where the server is and how it is reached are in .claude/live.env, which is not in the
# repository: LIVE_HOST (user@address), LIVE_KEY (the ssh key) and LIVE_DIR (the clone there).
# Nothing here prints the server's .env, and nothing here changes anything but the code it runs.
set -eu
root=$(cd "$(dirname "$0")/../../.." && pwd)
[ -f "$root/.claude/live.env" ] || {
  echo "There is no $root/.claude/live.env. It needs LIVE_HOST, LIVE_KEY and LIVE_DIR."
  exit 1
}
# shellcheck disable=SC1091
. "$root/.claude/live.env"
key=$(eval echo "$LIVE_KEY")
remote() { ssh -i "$key" -o ConnectTimeout=15 "$LIVE_HOST" "$@"; }
# The install answers on the port its own .env names, or 8000.
health='P=$(grep -E "^MUNIM_PORT=" .env | cut -d= -f2); curl -s -m 5 "http://localhost:${P:-8000}/api/health"'

case "${1:-status}" in
  status)
    remote "cd $LIVE_DIR && echo \"version: \$(git log -1 --format='%h %s')\" && echo \"health: \$($health)\" \
      && docker compose ps --format 'container: {{.Service}} {{.Status}}' \
      && echo \"migrations: \$(docker compose exec -T app python manage.py showmigrations reader 2>/dev/null | tail -1)\" \
      && echo \"disk: \$(df -h / | tail -1)\" && echo \"memory: \$(free -m | sed -n 2p)\" && echo \"load: \$(uptime)\""
    ;;
  upgrade)
    # The build outlives the connection: on a small server it takes minutes, and a dropped
    # connection must not stop it half way.
    remote "cd $LIVE_DIR && git pull -q --ff-only && echo \"now at: \$(git log -1 --format='%h %s')\" \
      && (nohup sh -c 'docker compose up -d --build --wait; echo exit \$?' > /root/munim-build.log 2>&1 < /dev/null &)"
    result=$(remote "for i in \$(seq 1 180); do grep -q '^exit' /root/munim-build.log && break; sleep 5; done; tail -1 /root/munim-build.log")
    answer=$(remote "cd $LIVE_DIR && $health" || true)
    echo "build: $result"
    echo "health: $answer"
    if [ "$result" != "exit 0" ] || [ "$answer" != '{"status": "ok"}' ]; then
      echo "It did not come back healthy. The end of the build and of the app's log:"
      remote "tail -30 /root/munim-build.log; cd $LIVE_DIR && docker compose logs app --tail 40" || true
      exit 1
    fi
    ;;
  logs)
    remote "cd $LIVE_DIR && docker compose logs app --tail ${2:-80}"
    ;;
  *)
    echo "Usage: live.sh status | upgrade | logs [lines]"
    exit 1
    ;;
esac
