from django.contrib import admin
from django.contrib.auth.models import Group, User
from django.contrib.auth.views import redirect_to_login
from django.http import Http404, HttpRequest, HttpResponse
from django.urls import path, re_path

from munim.api import api
from munim.web import web_app

# The admin has no sign-in form of its own: its form would be a second place to guess the
# passphrase, outside the rate limit. Sign in to Munim first; the admin then uses that session.
_admins_own = admin.site.login


def _sign_in(request: HttpRequest, extra_context: object = None) -> HttpResponse:
    """Sends whoever is not signed in to Munim's own sign-in, and on to the page they asked
    for afterwards. Nothing is ever posted to the admin's form."""
    if request.method == "GET" and request.user.is_authenticated:
        return _admins_own(request)
    return redirect_to_login(request.GET.get("next") or "/admin/", login_url="/sign-in")


admin.site.login = _sign_in  # type: ignore[method-assign]


def _gone(request: HttpRequest, extra_context: object = None) -> HttpResponse:
    raise Http404


# Nor a second way to change it: the passphrase is changed in Munim, which asks for the present
# one under the rate limit. The admin's own form does not, and its user pages set it outright.
admin.site.password_change = _gone  # type: ignore[method-assign,assignment]
for model in (User, Group):
    if admin.site.is_registered(model):
        admin.site.unregister(model)

urlpatterns = [
    path("api/", api.urls),
    path("admin/", admin.site.urls),
    # Anything else is a screen of the web app. Not what belongs to the lines above or to a
    # file: a mistyped API address or a missing script must stay a plain 404.
    re_path(r"^(?!api/|admin/|static/|assets/)(?P<path>.*)$", web_app),
]
