"""The settings of the disposable server that the browser tests and the iPhone's tests run
against (`e2e_server.sh`): the install's own, with passphrases hashed quickly.

An install hashes a passphrase slowly on purpose. Against nine browsers at once that slowness
made one test of the real server take 37 seconds where alone it takes 16 (measured
2026-12-07). Never for an install: nothing but `e2e_server.sh` names this module.
"""

from django.conf import global_settings

from munim.settings import *  # noqa: F403

# The quick one first, so that it is what a new passphrase is kept with; Django's own after
# it (an install uses those), so that one kept before, by the iPhone's seed, is still let in.
PASSWORD_HASHERS = [
    "django.contrib.auth.hashers.MD5PasswordHasher",
    *global_settings.PASSWORD_HASHERS,
]
