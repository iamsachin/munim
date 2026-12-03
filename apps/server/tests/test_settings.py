import os
import subprocess
import sys

import pytest
from django.core.exceptions import ImproperlyConfigured

from munim.settings import env


def test_env_reads_the_prefixed_variable(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("MUNIM_EXAMPLE", "value")
    assert env("EXAMPLE", "fallback") == "value"


def test_env_falls_back_to_the_default(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.delenv("MUNIM_EXAMPLE", raising=False)
    assert env("EXAMPLE", "fallback") == "fallback"


def test_env_refuses_to_guess_a_required_value(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.delenv("MUNIM_EXAMPLE", raising=False)
    with pytest.raises(ImproperlyConfigured, match="MUNIM_EXAMPLE"):
        env("EXAMPLE")


def test_an_install_with_a_public_name_still_answers_its_own_health_check() -> None:
    # The settings are read once, at import, so this asks a fresh Python.
    asked = subprocess.run(  # noqa: S603
        [sys.executable, "-c", "from munim import settings; print(settings.ALLOWED_HOSTS)"],
        env={**os.environ, "MUNIM_DEBUG": "1", "MUNIM_ALLOWED_HOSTS": "munim.example.com"},
        capture_output=True,
        text=True,
        check=True,
    )
    assert asked.stdout.strip() == "['munim.example.com', 'localhost', '127.0.0.1']"
