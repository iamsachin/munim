---
paths:
  - 'apps/server/**'
  - 'compose*.yaml'
  - 'Dockerfile'
---

# Server and install

## API and sessions

- Endpoints declare who may call them: `Open()` (signed in and unlocked) by default, `SignedIn()` only for what a locked session must reach, `Csrf()` only before sign-in.
- Statuses: 401 not signed in or wrong secret at sign-in; 403 wrong secret from a signed-in session; 409 this install signs in the other way; 423 locked; 429 wait; 502 the code's mail could not be sent.
- List queries `defer` replies, the search column and highlights' item text: a discussion's row is hundreds of kilobytes.
- The iPhone app calls operations by name (`reader_api_counts`). A route moves freely between the files of `reader/api/`; moving it out, or renaming its function, breaks the app.
- A route with a fixed word (`/items/read`) stands before the routes for one item.
- A field added to an item needs a default, or the iPhone cannot read the items it keeps offline.

## Sign-in

- The passphrase is compared only in `_check` (`account/api.py`), a mailed code only in `right()` (`account/codes.py`) through `_check_code`, both under `attempt()` in `account/throttle.py`. Never call `check_password` elsewhere. The admin has no sign-in form, passphrase page or user pages, since each would be a way round this.
- A check from a session already signed in passes `alone=True`, so strangers guessing cannot lock the owner out. An IPv6 visitor is counted by their /64.
- A code is eight digits, works once, for ten minutes, only in the browser session that asked, is kept as a keyed hash, and goes only to `MUNIM_OWNER_EMAIL`. Sending is limited to one a minute and six an hour in all. `MUNIM_CODES_TO_LOG=1` writes it to the log: the one secret ever logged, on purpose.
- By email there is no idle lock and a device stays signed in 30 days.
- The visitor's address is read only by `address()` in `account/throttle.py`. Never read `X-Forwarded-For` elsewhere.
- django-allauth was tried and dropped (its `account` app label clashes with ours). Passkeys and two-step come later.

## Secrets and data

- Seal a stored secret with `seal()` (`munim/vault.py`), read it only with `unseal()`; the browser gets at most its last four characters. The master key is `MUNIM_MASTER_KEY` or `master.key` in the data folder, never derived from the passphrase.
- `munim/data.py` lists all the owner can put in. A new model with their data goes in both `export()` and `delete_all()`, and in the archive's README. Secrets are never exported.

## Jobs

- Background work is a Procrastinate task in the app's `tasks.py`. A scheduled task takes both `queueing_lock` and `lock`. `recover_jobs` puts back jobs a dead worker left, so every task must be safe to run again from the start.
- Reading the API never fetches from outside. Only tasks do, and these calls: add a feed, save or preview a page, search a topic, unsubscribe, a book's details, a word's meaning, and the first request for an image.
- One bad item must never stop the work queued behind it. NULs are dropped in `Item.save()` and `from_html`.

## Migrations

- Read every generated migration. Renaming and changing a model at once makes Django drop the table: write `RenameModel` by hand, then the field changes, and prove it with a test on real rows (`tests/test_migrations.py`).
- `Item.search` is a generated column over the title, `Item.body` and `Item.said` (the replies). To change what it is made from, drop and remake the column and index, as `0014_reply_search` does.

## The install

- `start.sh` migrates, then runs gunicorn and the worker (four jobs at once), and stops the container if either stops. A new top-level path served by Django goes in the exclusions in `munim/urls.py`.
- Every setting is a `MUNIM_*` variable read through `env()` in `munim/settings.py`, passed through `compose.yaml` and listed in `README.md`. A secret has no default outside `MUNIM_DEBUG=1`: refuse to start rather than run on a guessable value.
- Behind a proxy, `MUNIM_TRUSTED_ORIGINS` and `MUNIM_TRUSTED_PROXIES` must be set.
- The content security policy (`SECURE_CSP`) allows Munim's own files and the YouTube player's frame. A new third-party resource needs a line there and a reason. API docs are served in development only; gunicorn's log keeps no query strings.

## Tests

- Warnings are errors. Tests get their own data folder (`own_data_folder`) and quick passphrase hashing; no test may rest on how a passphrase is hashed. `munim/settings_e2e.py` is for `e2e_server.sh` alone.
