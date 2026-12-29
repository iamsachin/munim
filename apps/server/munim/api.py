"""The REST API. Its OpenAPI document, served at /api/openapi.json, is what the web app's types
are generated from."""

from typing import Literal

from django.conf import settings
from django.db import OperationalError, connection
from django.http import HttpRequest
from django.views.decorators.csp import csp_override
from ninja import NinjaAPI, Schema, Status
from ninja.operation import Operation

from account.api import router as account_router
from ai.api import router as ai_router
from reader.api import router as reader_router
from reader.book_api import router as books_router
from reader.discover_api import router as discover_router


class _Api(NinjaAPI):
    def get_openapi_operation_id(self, operation: Operation) -> str:
        """An operation is named by its app, its module and its function, as "reader_api_counts".
        The iPhone app calls it by that name, so which file of `reader/api/` it is in is left
        out: moving it between them must not rename it."""
        view = operation.view_func
        return "_".join([*view.__module__.split(".")[:2], view.__name__])


# Its pages are for development: an install does not hand its API's description to visitors.
api = _Api(
    title="Munim",
    version="0.1.0",
    docs_url="/docs" if settings.API_DOCS else None,
    openapi_url="/openapi.json" if settings.API_DOCS else None,
    # The documentation page brings its scripts from elsewhere, which Munim's own pages may not.
    docs_decorator=csp_override({}),
)
api.add_router("", account_router)
api.add_router("", reader_router)
api.add_router("", books_router)
api.add_router("", discover_router)
api.add_router("", ai_router)


class Health(Schema):
    status: Literal["ok", "unavailable"]


@api.get("/health", response={200: Health, 503: Health}, summary="Is the server able to work?")
def health(request: HttpRequest) -> Status[Health]:
    """Reports ok only if the database answers, so an install's health check means something."""
    try:
        connection.ensure_connection()
    except OperationalError:
        return Status(503, Health(status="unavailable"))
    return Status(200, Health(status="ok"))
