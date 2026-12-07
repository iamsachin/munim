#!/bin/sh
# The whole gate (`pnpm check`). The quick checks (types, lint, format, the generated API
# files) and the server's tests run side by side, since neither needs much of the machine;
# the web's tests, with the browser ones, run after them, since they need all of it. All
# three at once was no quicker and failed one run in three (measured 2026-12-07).
#
# Run it on a quiet machine: beside a Docker or Xcode build it is slow and its tests time out.
cd "$(dirname "$0")" || exit 1
out=$(mktemp -d)
part() {
  name=$1
  shift
  ("$@" > "$out/$name.log" 2>&1; echo $? > "$out/$name.code") &
}
part quick sh -c "pnpm typecheck && pnpm lint && pnpm format:check && pnpm api:check"
part server pnpm --filter server test
wait
part web sh -c "pnpm --filter web test && pnpm --filter web e2e"
wait

failed=0
for name in quick server web; do
  if [ "$(cat "$out/$name.code")" = 0 ]; then
    # What it counted, in a line or two.
    echo "== $name: passed"
    grep -E "^ *[0-9]+ passed|passed in|Tests +[0-9]+ passed" "$out/$name.log" | sed "s/^ */   /"
  else
    failed=1
    echo "== $name: FAILED"
    cat "$out/$name.log"
  fi
done
if [ "$failed" = 0 ]; then rm -r "$out"; else echo "The whole output is in $out"; fi
exit "$failed"
