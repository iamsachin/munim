# Munim

A self-hosted personal hub. The first part is a reader: one stream for RSS, Hacker News and your
YouTube subscriptions, with saving, read-later, highlights and search, and with digests, Ask and
watches written by a model of your choosing. Calendar, Mail and Budget come later. One owner per
install.

Sources are read through their official APIs, with two exceptions. A page you save by its address is fetched once and cleaned. A YouTube video's transcript is read from the captions YouTube's own player shows, because the official API gives none for other people's videos: this is undocumented, may stop working, is not what YouTube's terms allow of a program, and YouTube refuses most servers in data centres (Munim then says so under Activity and asks again a day later). X is read for watches only, since it charges for every post an app reads.

Munim is early. Expect changes between versions.

## Install

You need Docker.

```sh
git clone https://github.com/iamsachin/munim.git
cd munim
docker compose up -d
```

Open http://localhost:8000 and set a passphrase. That is the whole install: one container runs
the web app, the API and the background jobs, next to a Postgres container.

## Reaching it from another machine

Out of the box Munim answers only on the machine it runs on. To change that, put the values you
need in a file named `.env` beside `compose.yaml`, then run `docker compose up -d` again.

| Value                                                                                                                   | What it does                                                                                                                                                                                                                                                                                |
| ----------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `MUNIM_BIND`                                                                                                            | The address the port is published on. `0.0.0.0` for every network interface. Default `127.0.0.1`.                                                                                                                                                                                           |
| `MUNIM_PORT`                                                                                                            | The port. Default `8000`.                                                                                                                                                                                                                                                                   |
| `MUNIM_ALLOWED_HOSTS`                                                                                                   | The names people type to reach it, comma separated, for example `munim.example.com`.                                                                                                                                                                                                        |
| `MUNIM_TRUSTED_ORIGINS`                                                                                                 | Its full public address when it is behind a reverse proxy, for example `https://munim.example.com`.                                                                                                                                                                                         |
| `MUNIM_TRUSTED_PROXIES`                                                                                                 | How many reverse proxies are in front of Munim: `1` for one. It lets the limit on passphrase guesses count each visitor separately. Leave it at `0` with no proxy.                                                                                                                          |
| `MUNIM_INSECURE_COOKIES`                                                                                                | `1` lets you sign in over plain http from another machine. Anyone on that network can then read your session. Put it behind https instead.                                                                                                                                                  |
| `MUNIM_SMTP_HOST`, `MUNIM_SMTP_PORT`, `MUNIM_SMTP_USER`, `MUNIM_SMTP_PASSWORD`, `MUNIM_EMAIL_FROM`, `MUNIM_OWNER_EMAIL` | Set all six to sign in with a code sent by email in place of the passphrase. See "Signing in by email".                                                                                                                                                                                     |
| `MUNIM_CODES_TO_LOG`                                                                                                    | `1` signs in with a code that is written to the app's log, for an install with no mail. Read it with `docker compose logs app`. Not together with the mail settings.                                                                                                                        |
| `MUNIM_BOOK_ADDRESS`, `MUNIM_BOOK_SENDERS`                                                                              | With the Resend key: books mailed to that address, from the senders listed, are put on your shelf. See "Books by mail".                                                                                                                                                                     |
| `MUNIM_RESEND_KEY`, `MUNIM_NEWSLETTER_ADDRESS`                                                                          | Set both to read newsletters sent to that address. See "Receiving newsletters".                                                                                                                                                                                                             |
| `MUNIM_WEBSHARE_USERNAME`, `MUNIM_WEBSHARE_PASSWORD`                                                                    | Set both to ask YouTube for transcripts through a rotating residential proxy at Webshare, on a server YouTube refuses (most in data centres). Only transcript requests go that way. It costs what your Webshare plan costs, and makes YouTube see a home address in place of your server's. |
| `MUNIM_APNS_KEY`, `MUNIM_APNS_KEY_ID`, `MUNIM_APNS_TEAM_ID`                                                             | Set all three to send notifications to the iPhone app. See "Notifications on the iPhone".                                                                                                                                                                                                   |
| `MUNIM_WEB_PROCESSES`                                                                                                   | How many processes answer the browser. Default `2`; each uses about 220 MB. Set `1` on a server with 1 GB of memory, which is enough for one person.                                                                                                                                        |
| `MUNIM_DB_PASSWORD`                                                                                                     | The database's password. Set it before the first start; the database is not reachable from outside either way.                                                                                                                                                                              |
| `MUNIM_SECRET_KEY`, `MUNIM_MASTER_KEY`                                                                                  | Leave unset: both are made on first start and kept in the data volume.                                                                                                                                                                                                                      |

Behind a reverse proxy, set `MUNIM_TRUSTED_PROXIES` to the number of proxies in front. Without it,
every visitor looks to Munim like the proxy itself, so the wait after wrong passphrases is shared
by everyone rather than counted per visitor. The proxy must add to the `X-Forwarded-For` header.
Caddy and Traefik do by default; nginx does not, and needs
`proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;` beside its `proxy_pass`. Never set it without a proxy: the header would then be
whatever a visitor chose to send.

## Signing in by email

Munim can send its owner an eight-digit code by email in place of asking for a passphrase. It needs
a mail server that takes mail over SMTP: your mail provider's, or a sending service such as
Resend, Postmark or Amazon SES. Set all six in `.env`:

```sh
MUNIM_SMTP_HOST=smtp.example.com
MUNIM_SMTP_PORT=465
MUNIM_SMTP_USER=munim
MUNIM_SMTP_PASSWORD=the-mail-password-or-api-key
MUNIM_EMAIL_FROM=munim@example.com
MUNIM_OWNER_EMAIL=you@example.com
```

Ports 465 and 2465 are taken to speak TLS from the start; any other port starts plain and
upgrades. The code goes only to `MUNIM_OWNER_EMAIL`: nobody types an address on the sign-in
screen. A code works once, for ten minutes. With sign-in by email there is no passphrase and no
idle lock; a device stays signed in for 30 days or until it is signed out, and deleting
everything is confirmed with a code as well.

An install with no mail can sign in by code all the same: set `MUNIM_CODES_TO_LOG=1` in place
of the six settings, and the code is written to the app's log, where only whoever runs the
install can read it:

```sh
docker compose logs app --since 2m | grep "Munim code"
```

If mail stops working you are not locked out: remove the six settings, give the owner a
passphrase with `docker compose exec app python manage.py changepassword owner`, and start
again with `docker compose up -d`.

## Connecting YouTube

Munim reads your YouTube subscriptions by signing in to Google as you, with read-only access.
Google requires each install to do that through a Google Cloud project of its own:

1. In [Google Cloud](https://console.cloud.google.com/), create a project and switch on the
   **YouTube Data API v3**.
2. Set up the OAuth consent screen (external), and add your own Google account as a test user.
3. Create an **OAuth client ID** of the type **Web application**. As its authorized redirect URI,
   give the address Munim shows under Connections, YouTube, Set up. Google accepts only an https
   address, or `http://localhost`.
4. Paste the client ID and secret into Munim, then choose Connect and sign in.

While the Google project's publishing status is "Testing", Google ends the sign-in after 7 days
and you connect again. Publishing the project removes that limit. Munim checks for new videos
every hour and stays within Google's free daily allowance.

## Connecting X

X charges for every post an app reads, so Munim reads X only for watches. On the Watches screen
a keyword or a person can be switched on for X; it is then searched there once a day, and at
most 10 posts come back.

1. In [X's developer console](https://console.x.com/), create an app and buy credits.
2. Paste the app's Bearer Token into Munim under Connections, X, Set up.

Munim stores the token sealed and never shows it again. Posts from X are not sent to an AI
model.

## Receiving newsletters

Munim can read newsletters that are sent to an address of yours. The mail is received by
[Resend](https://resend.com), which Munim asks every fifteen minutes for what has arrived. You
need a domain whose DNS you control.

1. In Resend, add a subdomain for receiving, for example `news.example.com`, and add the MX
   record Resend shows to your DNS. Use a subdomain, so that your ordinary mail is untouched.
2. Create a Resend API key with **full access**. A key for sending only cannot read mail.
3. Choose the one address you will subscribe with and set both in `.env`:

```
MUNIM_RESEND_KEY=re_your_key
MUNIM_NEWSLETTER_ADDRESS=read@news.example.com
```

Start Munim again. Connections then shows the address, and each email that arrives at it
becomes an item under Newsletters. Mail to any other name at the subdomain is ignored. A sender
can be blocked on Connections, and unsubscribed from where it offers the standard one-click
unsubscribe. Resend keeps received mail for a limited time (30 days on its free plan), so a
Munim that is switched off for longer misses what arrived meanwhile.

## The iPhone app

A native app for iPhone is in [`apps/ios`](apps/ios/README.md). It is not in the App Store: you build it yourself with Xcode and point it at your Munim's address.

## Notifications on the iPhone

Munim can tell the iPhone app of what you choose: at once, or in one summary a day. They go
through Apple, which needs a key from your own Apple developer account (a paid one: a free
account cannot send notifications, and cannot sign the app with them either; to build with a
free one, remove `aps-environment` from `apps/ios/project.yml`).

1. In your [Apple developer account](https://developer.apple.com/account/resources/authkeys/list),
   under Keys, make a key with Apple Push Notifications service (APNs) switched on, for both
   Sandbox and Production, and download its `.p8` file. Apple lets you download it once.
2. Put the key in `.env` as one line, with its Key ID and your Team ID:

```
MUNIM_APNS_KEY=the output of: base64 < AuthKey_XXXXXXXXXX.p8 | tr -d '\n'
MUNIM_APNS_KEY_ID=the key's ten characters
MUNIM_APNS_TEAM_ID=your team's ten characters
```

3. Start Munim again, open Settings, Notifications in the iPhone app, and switch it on there.

Everything is off until you choose what to hear of. Apple sees what a notification says: "Source
only" leaves the titles out.

## Books

Under Books you can add an EPUB, MOBI or AZW3 file, up to 100 MB, without copy protection. The
file is kept in the data volume and read on your server. To find a cover, a description and the
year, Munim asks [Open Library](https://openlibrary.org) when you add a book, and again when you
press Refresh details, sending the book's ISBN, or its
title and author. Look up sends the word you selected to
[Wiktionary](https://en.wiktionary.org). Ask sends passages of the book, as far as you have read,
to the AI provider whose key you gave Munim, and only when you ask.

### Books by mail

You can also mail a book to Munim, for example from a phone. It uses the same Resend key and
subdomain as newsletters (see "Receiving newsletters", steps 1 and 2; you need not receive any).
Choose another address there, and list the addresses you send from, with commas between them:

```
MUNIM_RESEND_KEY=re_your_key
MUNIM_BOOK_ADDRESS=book@news.example.com
MUNIM_BOOK_SENDERS=you@example.com,you@work.example
```

Start Munim again. Attach an EPUB, MOBI or AZW3 file, and it is on your shelf within about fifteen
minutes. Mail from any other address is ignored, and so is mail that only claims to be from one of
yours: your mail service must sign what it sends (DKIM), as the large ones do. Mail services limit
the size of attachments, often to 25 MB; add a larger book in the browser. If a mailed book could
not be added, "Add a book" says why.

## What is kept, and for how long

What Munim fetches from the sources you follow (feeds, Hacker News, YouTube, X) is kept for a
year from the day it arrived, and then removed, unless you did something with it. Kept for good:
anything you saved or put on Read later, highlighted, began and did not finish, or asked about;
anything an answer or a digest names; anything a watch matched. A page you saved by its address
and an email are never removed unless you remove them. The first upgrade to a version with this
rule dates everything already held from that day, so nothing goes for a year after it.

## Upgrade

```sh
git pull
docker compose up -d --build
```

The database is brought up to date when the container starts.

## Back up

Everything lives in two Docker volumes. Back up both, together:

```sh
docker compose exec -T db pg_dump -U munim munim > munim.sql
docker compose cp app:/data ./munim-data
```

`munim-data` holds the files of your books, `master.key`, which seals the API keys you give
Munim, and `secret.key`, which signs sessions. Without `master.key` the stored keys cannot be
read and must be entered again; nothing else is lost.

## Development

`pnpm db` starts a development Postgres, `pnpm dev` the app at http://localhost:5173. The rules
of the project are in `.claude/CLAUDE.md`; what is built and what is next is in `PROGRESS.md`.

## Licence

AGPL-3.0. See `LICENSE`.
