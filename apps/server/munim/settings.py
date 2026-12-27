"""Django settings. Everything an install can change comes from MUNIM_* environment variables."""

import os
from pathlib import Path

from cryptography.fernet import Fernet
from django.core.exceptions import ImproperlyConfigured
from django.utils.csp import CSP

BASE_DIR = Path(__file__).resolve().parent.parent


def env(name: str, default: str | None = None) -> str:
    """The value of MUNIM_<name>, or the default. With no default, a missing value is an error."""
    value = os.environ.get(f"MUNIM_{name}", default)
    if value is None:
        raise ImproperlyConfigured(f"Set the MUNIM_{name} environment variable.")
    return value


# Development mode. Never set on a real install: it shows error details to anyone.
DEBUG = env("DEBUG", "0") == "1"

# Signs sessions. Development has a fixed key so nothing needs setting up; a real install must
# supply its own, and starts with an error rather than with a guessable one.
SECRET_KEY = env("SECRET_KEY", "dev-only-not-secret" if DEBUG else None)  # noqa: S105

# The names the install is reached by, and always this machine's own: the container's health
# check asks the app as 127.0.0.1, and an install that listed only its public name would
# refuse it and be marked unhealthy.
ALLOWED_HOSTS = [
    *(h.strip() for h in env("ALLOWED_HOSTS", "").split(",") if h.strip()),
    "localhost",
    "127.0.0.1",
]

# Origins, other than the server's own, whose pages may call the API: the address people type
# when Munim sits behind a reverse proxy, e.g. "https://munim.example.com". In development the
# web app is served by Vite on its own port and proxies the API here.
_DEV_ORIGINS = "http://localhost:5173,http://localhost:4173"
CSRF_TRUSTED_ORIGINS = [
    origin.strip()
    for origin in env("TRUSTED_ORIGINS", _DEV_ORIGINS if DEBUG else "").split(",")
    if origin.strip()
]

INSTALLED_APPS = [
    "django.contrib.admin",
    "django.contrib.auth",
    "django.contrib.contenttypes",
    "django.contrib.sessions",
    "django.contrib.messages",
    "django.contrib.staticfiles",
    "django.contrib.postgres",  # full-text search
    "ninja",  # for its export_openapi_schema command
    "procrastinate.contrib.django",  # the job queue, in Postgres
    "account",
    "reader",
    "ai",
]

# The API's own documentation pages (/api/docs, /api/openapi.json) are for whoever is building
# Munim. An install does not hand its API's description to visitors.
API_DOCS = DEBUG

MIDDLEWARE = [
    "django.middleware.security.SecurityMiddleware",
    # A discussion is most of a megabyte of JSON; compressed, a fifth of that.
    "django.middleware.gzip.GZipMiddleware",
    "django.middleware.csp.ContentSecurityPolicyMiddleware",
    "django.contrib.sessions.middleware.SessionMiddleware",
    "django.middleware.common.CommonMiddleware",
    "django.middleware.csrf.CsrfViewMiddleware",
    "django.contrib.auth.middleware.AuthenticationMiddleware",
    "account.auth.AdminLock",
    "django.contrib.messages.middleware.MessageMiddleware",
    "django.middleware.clickjacking.XFrameOptionsMiddleware",
]

ROOT_URLCONF = "munim.urls"
ASGI_APPLICATION = "munim.asgi.application"

TEMPLATES = [
    {
        "BACKEND": "django.template.backends.django.DjangoTemplates",
        "DIRS": [],
        "APP_DIRS": True,
        "OPTIONS": {
            "context_processors": [
                "django.template.context_processors.request",
                "django.contrib.auth.context_processors.auth",
                "django.contrib.messages.context_processors.messages",
            ],
        },
    },
]

# The defaults match the development database in compose.yaml.
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "HOST": env("DB_HOST", "127.0.0.1"),
        "PORT": env("DB_PORT", "5433"),
        "NAME": env("DB_NAME", "munim"),
        "USER": env("DB_USER", "munim"),
        "PASSWORD": env("DB_PASSWORD", "munim" if DEBUG else None),
        # An install keeps a connection for a minute and checks it before use: opening one
        # costs many times what a query does. Not in development, where the test database
        # is made and dropped and must have nobody still connected to it.
        "CONN_MAX_AGE": 0 if DEBUG else 60,
        "CONN_HEALTH_CHECKS": True,
    }
}

AUTH_PASSWORD_VALIDATORS = [
    {
        "NAME": "django.contrib.auth.password_validation.MinimumLengthValidator",
        "OPTIONS": {"min_length": 12},
    },
]

# Finished jobs are deleted, so the queue's tables hold only what is waiting or has failed.
PROCRASTINATE_WORKER_DEFAULTS = {"delete_jobs": "successful"}

# Where Munim keeps files: fetched images and the master key. One folder to back up.
DATA_DIR = Path(env("DATA_DIR", str(BASE_DIR / "data")))

# Seals stored secrets (see munim/vault.py). Left unset, a key is made in the data folder the
# first time one is needed. Set it to keep the key out of that folder; it must then never change,
# or what was sealed with the old one cannot be read.
MASTER_KEY = env("MASTER_KEY", "")
if MASTER_KEY:
    try:
        Fernet(MASTER_KEY)
    except ValueError:
        raise ImproperlyConfigured(
            "MUNIM_MASTER_KEY is not a valid key. It is 32 random bytes in URL-safe base64, "
            "as made by: openssl rand -base64 32 | tr '+/' '-_'"
        ) from None

# How many reverse proxies stand between visitors and Munim. Each one adds the address it saw to
# the X-Forwarded-For header, so with N proxies the visitor's own address is the Nth from the
# end. Anything further left was written by the visitor and proves nothing. At 0 the header is
# ignored altogether: without a proxy, anyone could put any address in it.
try:
    TRUSTED_PROXIES = int(env("TRUSTED_PROXIES", "0"))
except ValueError:
    raise ImproperlyConfigured("MUNIM_TRUSTED_PROXIES is a whole number, such as 1.") from None
if TRUSTED_PROXIES < 0:
    raise ImproperlyConfigured("MUNIM_TRUSTED_PROXIES cannot be negative.")
# A proxy that ends https says so in this header, so the addresses Munim builds for itself (the
# one Google sends the owner back to) are https too. Believed only when there is a proxy.
if TRUSTED_PROXIES:
    SECURE_PROXY_SSL_HEADER = ("HTTP_X_FORWARDED_PROTO", "https")

# --- sign-in by a code sent in an email

MAIL_SETTINGS = (
    "SMTP_HOST",
    "SMTP_PORT",
    "SMTP_USER",
    "SMTP_PASSWORD",
    "EMAIL_FROM",
    "OWNER_EMAIL",
)


def mail_problem(given: dict[str, str], to_log: bool) -> str:
    """Why the settings for sign-in codes cannot be used as they are, or '' if they can: the
    six mail settings all set or none, a port that is a number, and not together with codes
    written to the log."""
    missing = [f"MUNIM_{name}" for name in MAIL_SETTINGS if not given.get(name)]
    if len(missing) == len(MAIL_SETTINGS):
        return ""
    if to_log:
        return "MUNIM_CODES_TO_LOG=1 and the mail settings are both set: choose where codes go"
    if missing:
        return f"Sign-in by email needs all six mail settings, and {', '.join(missing)} is not set"
    if not given["SMTP_PORT"].isdigit():
        return "MUNIM_SMTP_PORT is a number, such as 465"
    return ""


# For an install with no mail: the code is written to the server's own log, where whoever runs
# the install reads it (`docker compose logs app`). Nothing leaves the machine.
CODES_TO_LOG = env("CODES_TO_LOG", "0") == "1"
_MAIL = {name: env(name, "").strip() for name in MAIL_SETTINGS}
if _why := mail_problem(_MAIL, CODES_TO_LOG):
    raise ImproperlyConfigured(f"{_why}.")
# Mail Munim reads, by a Resend key with full access: the one address newsletters are sent to,
# and the one books are mailed to, with the addresses they may come from. Either or both.
RESEND_KEY = env("RESEND_KEY", "").strip()
NEWSLETTER_ADDRESS = env("NEWSLETTER_ADDRESS", "").strip()
BOOK_ADDRESS = env("BOOK_ADDRESS", "").strip()
BOOK_SENDERS = [one.strip().lower() for one in env("BOOK_SENDERS", "").split(",") if one.strip()]
if bool(RESEND_KEY) != bool(NEWSLETTER_ADDRESS or BOOK_ADDRESS):
    raise ImproperlyConfigured(
        "Reading mail needs MUNIM_RESEND_KEY and an address: MUNIM_NEWSLETTER_ADDRESS, "
        "MUNIM_BOOK_ADDRESS or both. Only one of the two is set."
    )
if bool(BOOK_ADDRESS) != bool(BOOK_SENDERS):
    raise ImproperlyConfigured(
        "Books by mail need both MUNIM_BOOK_ADDRESS and MUNIM_BOOK_SENDERS; only one is set."
    )
if BOOK_ADDRESS and BOOK_ADDRESS.lower() == NEWSLETTER_ADDRESS.lower():
    raise ImproperlyConfigured("Books and newsletters need an address each.")
# A rotating residential proxy at Webshare, for the transcripts of videos only (see
# reader/transcripts.py): YouTube refuses most servers in data centres. Both or neither.
WEBSHARE_USERNAME = env("WEBSHARE_USERNAME", "").strip()
WEBSHARE_PASSWORD = env("WEBSHARE_PASSWORD", "").strip()
if bool(WEBSHARE_USERNAME) != bool(WEBSHARE_PASSWORD):
    raise ImproperlyConfigured(
        "The proxy for transcripts needs both MUNIM_WEBSHARE_USERNAME and "
        "MUNIM_WEBSHARE_PASSWORD; only one is set."
    )
# With somewhere for a code to go (the owner's address, or the log), the owner signs in with a
# code and the passphrase is not used. Otherwise the passphrase is the way in.
CODE_SIGN_IN = CODES_TO_LOG or all(_MAIL.values())
OWNER_EMAIL = _MAIL["OWNER_EMAIL"]
DEFAULT_FROM_EMAIL = _MAIL["EMAIL_FROM"] or "munim@localhost"
_SMTP_PORT = int(_MAIL["SMTP_PORT"] or 25)
MAILERS = {
    "default": {
        "BACKEND": "django.core.mail.backends.smtp.EmailBackend",
        "OPTIONS": {
            "host": _MAIL["SMTP_HOST"] or "localhost",
            "port": _SMTP_PORT,
            "username": _MAIL["SMTP_USER"],
            "password": _MAIL["SMTP_PASSWORD"],
            # 465 and 2465 speak TLS from the first byte; the others start plain and upgrade.
            "use_ssl": _SMTP_PORT in (465, 2465),
            "use_tls": _SMTP_PORT not in (465, 2465),
            # Sending happens inside the request that asks for a code, so it must not hang.
            "timeout": 15,
        },
    }
}

# Feeds on private networks (a service on the same LAN, say) are refused unless this is set,
# because a feed address can also be used to make the server reach things only it can reach.
ALLOW_PRIVATE_FEEDS = env("ALLOW_PRIVATE_FEEDS", "0") == "1"

# Sessions last 30 days. Cookies are sent over HTTPS only, unless an install on a private network
# without HTTPS opts out, accepting that anyone on that network can then read the session cookie.
SESSION_COOKIE_AGE = 60 * 60 * 24 * 30
SESSION_COOKIE_SECURE = CSRF_COOKIE_SECURE = not DEBUG and env("INSECURE_COOKIES", "0") != "1"
# An install that is reached over HTTPS says so, so a browser never tries it over plain http
# again. Not one that opted out of secure cookies: it has no HTTPS to insist on.
SECURE_HSTS_SECONDS = 60 * 60 * 24 * 365 if SESSION_COOKIE_SECURE else 0

# What a page of Munim may load: its own files, and nothing from anywhere else but the player
# of a video the owner pressed Play on. Content from sources is never drawn as HTML; this is
# the second lock on that door. Styles may be inline, as the components set them.
SECURE_CSP = {
    "default-src": [CSP.SELF],
    "style-src": [CSP.SELF, CSP.UNSAFE_INLINE],
    "img-src": [CSP.SELF, "data:"],
    "frame-src": ["https://www.youtube-nocookie.com"],
    "frame-ancestors": [CSP.NONE],
    "object-src": [CSP.NONE],
    "base-uri": [CSP.SELF],
    "form-action": [CSP.SELF],
}

LANGUAGE_CODE = "en"
TIME_ZONE = "UTC"
USE_I18N = False
USE_TZ = True

# The admin's own files, gathered by `collectstatic` when the image is built.
STATIC_URL = "static/"
STATIC_ROOT = BASE_DIR / "static"

# The built web app, which the image puts beside the server. WhiteNoise serves its files from the
# root of the site; munim/web.py gives every other address its index.html. In development the
# folder does not exist: Vite serves the web app and proxies the API.
WEB_DIR = Path(env("WEB_DIR", str(BASE_DIR / "web")))
WHITENOISE_ROOT = WEB_DIR if WEB_DIR.is_dir() else None
# Vite names each file in /assets by its contents, so a browser may keep them for good.
WHITENOISE_IMMUTABLE_FILE_TEST = lambda path, url: url.startswith("/assets/")  # noqa: E731
# Only where the files have been gathered, which is in the built image. In development Django's
# own server hands out the admin's files and Vite the web app's.
if STATIC_ROOT.is_dir():
    MIDDLEWARE.insert(1, "whitenoise.middleware.WhiteNoiseMiddleware")
DEFAULT_AUTO_FIELD = "django.db.models.BigAutoField"

# --- notifications on the iPhone (account/push.py)

# A push key of the builder's Apple developer account: the .p8 file as one line of base64, the
# key's ten-letter id and the team's. All three set, or none.
APNS_KEY = env("APNS_KEY", "")
APNS_KEY_ID = env("APNS_KEY_ID", "").strip()
APNS_TEAM_ID = env("APNS_TEAM_ID", "").strip()
if len({bool(APNS_KEY), bool(APNS_KEY_ID), bool(APNS_TEAM_ID)}) > 1:
    raise ImproperlyConfigured(
        "Notifications need MUNIM_APNS_KEY, MUNIM_APNS_KEY_ID and MUNIM_APNS_TEAM_ID; "
        "only some are set."
    )
