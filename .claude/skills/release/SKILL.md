---
name: release
description: Ship what was just merged to where the owner uses it - their local install, their online server, their iPhone and their iPad - upgrading only what the merge touched. Use after merging a pull request, or when asked to release, deploy, upgrade the server, or put the app on the phone.
---

# Releasing a merge

The owner uses Munim in four places. A merge goes only to the ones it changed (their rule, 2026-12-07: "Do it smartly. No need to update server if its just iOS app and vice versa").

## 1. What did the merge touch

```sh
git diff --name-only <the commit main was at before>..main
```

| It changed                                                          | Release to                              |
| ------------------------------------------------------------------- | --------------------------------------- |
| `apps/server`, `apps/web`, `Dockerfile`, `compose.yaml`, a lockfile | the local install and the online server |
| `apps/ios/Munim`, `apps/ios/MunimShare`, `apps/ios/project.yml`     | the iPhone and the iPad                 |
| only tests, the seed, scripts, notes, `.claude`                     | nowhere: say so                         |

A change to both goes to both. A switch that only the tests pass does not need the phone.

## 2. Release, one thing at a time

Never while tests or `pnpm check` are running: a build beside them makes them slow and makes them fail.

1. **The local install** (in a Rex pane, as any long command is):
   ```sh
   docker compose up -d --build --wait      # from the repository root; it also migrates
   curl -s http://localhost:8010/api/health # {"status": "ok"}
   ```
2. **The online server:** with the owner's own `pi5-release` skill, outside this repository: `~/.claude/skills/pi5-release/pi5.sh upgrade`. The owner types a password for it, so tell them first. It can run while the local build does: it uses the server's processor, not this Mac's.
3. **The iPhone and the iPad:** `.claude/skills/release/phone.sh` (`phone.sh iPad` for one). It builds, finds them and installs. Each must be connected and unlocked; if one is not, say so and go on, and offer to run it again. A server change they rely on goes first.

## 3. Tell the owner

One or two lines: what went where, the version (`git log -1 --format=%h`), and that each is healthy. If a migration ran, say which.

## If something does not come back

- Say so at once, with what the command printed. The owner's data is on both installs: do not try to repair it, do not flush or seed it, and never remove a volume.
- The earlier version is still in git: offer to go back to it, and wait for their say.

## What this skill does not do

- It does not merge: the tests the change touches pass first, and for a design the owner has not seen, their approval (see "Git" in `.claude/CLAUDE.md`).
- It changes nothing on the server but the code it runs.
