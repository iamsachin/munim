---
name: live-server
description: Look at or upgrade the owner's online Munim (a DigitalOcean droplet) - its version, health, containers, migrations, disk, memory and logs. Use when asked how the live server is, whether a change is live, to read its log, or as the step of the release skill that upgrades it.
---

# The owner's online Munim

One script does it, over ssh: `.claude/skills/live-server/live.sh`.

| Command                | What it does                                                                                                                                                      |
| ---------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `live.sh status`       | Version (the commit), health, containers, the newest migration, disk, memory, load. Changes nothing.                                                              |
| `live.sh upgrade`      | Pulls `main`, rebuilds, waits until the install is healthy, and says what came of it. On failure it prints the end of the build and of the app's log and exits 1. |
| `live.sh logs [lines]` | The end of the app's log.                                                                                                                                         |

## Where it is

The server's address, the ssh key and the folder are in `.claude/live.env`, which is not in the repository (the repository is public; the owner's addresses stay out of it):

```sh
LIVE_HOST=user@address
LIVE_KEY=~/.ssh/key
LIVE_DIR=/opt/munim
```

If the file is missing, ask the owner for the values; do not guess them and do not write them anywhere that is committed.

## Rules

- **Upgrading is the one change made without asking**, and only after a merge that changes the server or the web (see the `release` skill). Anything else on the server (its `.env`, its data, its firewall, its size, a restart for its own sake) needs the owner's say each time.
- **If it does not come back healthy, say so at once** with what the script printed. Do not try to repair its data, and do not remove its volumes: `docker compose down -v` there destroys everything.
- **Never print or copy the server's `.env`.** It holds the database password, the mail key and the proxy's sign-in. The scripts do not read it beyond the port.
- **A log can hold what the owner read.** Quote from it only what answers the question.
- The droplet itself (resizing it, snapshots, the firewall, DNS) is managed through the DigitalOcean connector, and only when the owner asks.
