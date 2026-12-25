"""Handing a notification to Apple for the owner's iPhone. The key is the builder's own (see
README.md); an install without one sends nothing."""

import base64
import json
import time
from typing import Any

import httpx
from cryptography.exceptions import UnsupportedAlgorithm
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature
from django.conf import settings

from account import devices
from account.models import Device

HOSTS = {False: "https://api.push.apple.com", True: "https://api.sandbox.push.apple.com"}
# Tests put a stand-in for Apple here.
TRANSPORT: httpx.BaseTransport | None = None
# Apple wants what proves who is sending renewed at most every twenty minutes and at least
# every hour.
BEARER_FOR = 40 * 60
# The address is of the other of Apple's two services, or of no app any more.
ELSEWHERE = "BadDeviceToken"
GONE = {"Unregistered", "ExpiredToken", "DeviceTokenNotForTopic"}
WORDS = {
    "TopicDisallowed": "The Apple key is not allowed to send to this app.",
    "BadTopic": "The Apple key is not allowed to send to this app.",
    "InvalidProviderToken": "Apple did not accept the key, its id or the team's id.",
    "BadEnvironmentKeyInToken": "The Apple key is for the other of Apple's two services.",
}
_bearer: tuple[float, str] = (0.0, "")


class Unsent(Exception):
    """Why a notification did not go, in words for the owner. Never holds the key."""


def configured() -> bool:
    return bool(settings.APNS_KEY)


def phones() -> list[Device]:
    """The iPhones Apple can reach, switched on or not. One whose sign-in is over is not among
    them, and is sent nothing more."""
    return [device for device in devices.current() if device.push_token]


def _url64(raw: bytes) -> str:
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode()


def _signed(now: float) -> str:
    """What says to Apple that this is the key's owner: the team and the time, signed."""
    global _bearer
    if _bearer[1] and now - _bearer[0] < BEARER_FOR:
        return _bearer[1]
    try:
        key = serialization.load_pem_private_key(base64.b64decode(settings.APNS_KEY), None)
    except (ValueError, TypeError, UnsupportedAlgorithm):
        key = None
    if not isinstance(key, ec.EllipticCurvePrivateKey):
        raise Unsent("MUNIM_APNS_KEY is not an Apple key. README.md says how to set it.")
    head = _url64(json.dumps({"alg": "ES256", "kid": settings.APNS_KEY_ID}).encode())
    claims = _url64(json.dumps({"iss": settings.APNS_TEAM_ID, "iat": int(now)}).encode())
    r, s = decode_dss_signature(key.sign(f"{head}.{claims}".encode(), ec.ECDSA(hashes.SHA256())))
    whole = f"{head}.{claims}.{_url64(r.to_bytes(32, 'big') + s.to_bytes(32, 'big'))}"
    _bearer = (now, whole)
    return whole


def _hand(client: httpx.Client, device: Device, payload: dict[str, Any], sandbox: bool) -> str:
    """Hands it over. "" if Apple took it, and otherwise Apple's word for why not."""
    answer = client.post(
        f"{HOSTS[sandbox]}/3/device/{device.push_token}",
        json=payload,
        headers={
            "authorization": f"bearer {_signed(time.time())}",
            "apns-topic": device.push_topic,
            "apns-push-type": "alert",
        },
    )
    if answer.status_code == 200:
        return ""
    try:
        return str(answer.json().get("reason", answer.status_code))
    except (ValueError, AttributeError):
        return str(answer.status_code)


def send(payload: dict[str, Any]) -> int:
    """Sends it to every iPhone that is switched on, and says to how many it went. An iPhone
    whose app is gone is forgotten. If it went to none and Apple said why, that is raised."""
    went, why = 0, ""
    with httpx.Client(http2=True, timeout=15, transport=TRANSPORT) as client:
        for device in (phone for phone in phones() if phone.push_since):
            try:
                wrong = _hand(client, device, payload, device.push_sandbox)
                if wrong == ELSEWHERE:
                    # Built with Xcode an app is known to one service, from the store to the other.
                    wrong = _hand(client, device, payload, not device.push_sandbox)
                    if not wrong:
                        Device.objects.filter(pk=device.pk).update(
                            push_sandbox=not device.push_sandbox
                        )
            except httpx.HTTPError:
                raise Unsent("Apple could not be reached.") from None
            if not wrong:
                went += 1
            elif wrong == ELSEWHERE or wrong in GONE:
                Device.objects.filter(pk=device.pk).update(push_token="", push_since=None)
                why = why or "That iPhone's app is no longer known to Apple. Open it and try again."
            else:
                why = WORDS.get(wrong, f"Apple refused it: {wrong}.")
    if not went and why:
        raise Unsent(why)
    return went
