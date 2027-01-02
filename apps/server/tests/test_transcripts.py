import json
from datetime import timedelta
from typing import Any

import pytest
from django.test import Client
from django.utils import timezone
from youtube_transcript_api import RequestBlocked, TranscriptsDisabled

from ai.models import FeatureModel, Usage
from reader import blocks, transcripts
from reader.models import Activity, Connection, Item, Source
from reader.tasks import read_transcript, read_transcripts
from tests.test_ask import model, ready  # noqa: F401

pytestmark = pytest.mark.django_db


class Line:
    def __init__(self, text: str) -> None:
        self.text = text


class Captions:
    """One set of captions as the library gives it."""

    def __init__(self, lines: list[str], generated: bool, language: str = "en") -> None:
        self.lines, self.is_generated, self.language_code = lines, generated, language

    def fetch(self) -> list[Line]:
        return [Line(line) for line in self.lines]


class YouTube:
    """Stands in for the library: what each video has, and what was asked for."""

    def __init__(self) -> None:
        self.has: dict[str, Any] = {}
        self.asked: list[str] = []

    def __call__(self) -> "YouTube":
        return self

    def list(self, video: str) -> list[Captions]:
        self.asked.append(video)
        answer = self.has.get(video, [])
        if isinstance(answer, Exception):
            raise answer
        return answer  # type: ignore[no-any-return]


@pytest.fixture
def tube(monkeypatch: pytest.MonkeyPatch) -> YouTube:
    stand_in = YouTube()
    monkeypatch.setattr(transcripts, "CLIENT", stand_in)
    monkeypatch.setattr(transcripts, "PAUSE_SECONDS", 0)
    Connection.objects.update_or_create(source=Source.YOUTUBE, defaults={"enabled": True})
    return stand_in


def video(guid: str, *, hours: float = 5, **more: Any) -> Item:
    still = {"type": "video", "src": "https://i.example/still.jpg", "alt": guid, "video": guid}
    said = {"type": "paragraph", "spans": [{"text": "What the video is about."}]}
    return Item.objects.create(
        source=Source.YOUTUBE,
        guid=guid,
        title=guid,
        blocks=[still, said],
        body="What the video is about.",
        published_at=timezone.now() - timedelta(hours=hours),
        **{"sub": "video 18:24", **more},
    )


def test_a_videos_transcript_is_kept_in_its_text_under_a_heading(tube: YouTube) -> None:
    item = video("talk-0001")
    spoken = [f"Line {n} of the talk, said at an even pace and without a pause" for n in range(30)]
    # Captions a person wrote come before YouTube's own.
    tube.has["talk-0001"] = [
        Captions([*spoken, "and\nthat is the end."], generated=False),
        Captions(["never read"], generated=True),
    ]
    read_transcripts(timestamp=0)

    item.refresh_from_db()
    kinds = [block["type"] for block in item.blocks]
    assert kinds[:3] == ["video", "paragraph", "heading"] and set(kinds[3:]) == {"paragraph"}
    assert blocks.text_of(item.blocks[2:3]) == "Transcript"
    # Lines are joined into paragraphs of a readable length, a line break within one a space.
    assert 1 < len(kinds[3:]) < 6
    assert blocks.text_of(item.blocks[-1:]).endswith(
        "said at an even pace and without a pause and that is the end."
    )
    # It is found by search and read by Ask, as the item's own text is.
    assert item.transcript == "kept"
    assert "Line 29 of the talk" in item.body and item.body.startswith("What the video is about.")
    assert Item.objects.filter(search="talk even pace").exists()
    # The activity log says what was fetched, and the video is not asked for again.
    line = Activity.objects.get(what="Transcripts")
    assert (line.source, line.found, line.problem) == (Source.YOUTUBE, 1, "")
    read_transcripts(timestamp=0)
    assert tube.asked == ["talk-0001"]
    assert Activity.objects.count() == 1


def test_youtubes_own_captions_are_said_to_be_that(tube: YouTube) -> None:
    item = video("talk-0002")
    tube.has["talk-0002"] = [Captions(["all right so here we are"], generated=True)]
    read_transcripts(timestamp=0)
    item.refresh_from_db()
    assert blocks.text_of(item.blocks[2:]) == (
        "Transcript (automatic captions)\n\nall right so here we are"
    )


def test_a_new_video_with_no_captions_yet_is_looked_at_once_more(tube: YouTube) -> None:
    # Too new to have captions: not asked for at all.
    video("just-out", hours=1)
    # Old enough, and none yet: it waits, and is asked for again only when it is two days old.
    waiting = video("no-captions", hours=5)
    tube.has["no-captions"] = TranscriptsDisabled("no-captions")
    read_transcripts(timestamp=0)
    read_transcripts(timestamp=0)
    waiting.refresh_from_db()
    assert tube.asked == ["no-captions"] and waiting.transcript == "wait"

    Item.objects.filter(pk=waiting.pk).update(published_at=timezone.now() - timedelta(days=3))
    read_transcripts(timestamp=0)
    read_transcripts(timestamp=0)
    waiting.refresh_from_db()
    assert tube.asked == ["no-captions"] * 2 and waiting.transcript == "none"
    assert [block["type"] for block in waiting.blocks] == ["video", "paragraph"]
    # Nothing was kept and nothing went wrong, so the log has no line.
    assert not Activity.objects.exists()


def test_only_videos_worth_it_are_asked_for_and_a_few_at_a_time(tube: YouTube) -> None:
    video("old-unkept", hours=24 * 30)
    video("old-saved", hours=24 * 30, saved_at=timezone.now())
    video("on-air", sub="live now")
    article = timezone.now() - timedelta(hours=5)
    Item.objects.create(
        source=Source.RSS, guid="an-article", title="An article", published_at=article
    )
    for n in range(12):
        video(f"recent-{n:02}", hours=3 + n)
    read_transcripts(timestamp=0)
    # The ten newest that are due; an old one only because the owner saved it.
    assert tube.asked == [f"recent-{n:02}" for n in range(10)]
    read_transcripts(timestamp=0)
    assert tube.asked[10:] == ["recent-10", "recent-11", "old-saved"]


def test_a_refusal_stops_the_run_says_so_and_is_not_repeated_for_a_day(tube: YouTube) -> None:
    first, second = video("first", hours=3), video("second", hours=4)
    tube.has["first"] = RequestBlocked("first")
    read_transcripts(timestamp=0)
    # The rest are not asked for, and nothing is marked: each is looked at again.
    assert tube.asked == ["first"]
    first.refresh_from_db()
    second.refresh_from_db()
    assert (first.transcript, second.transcript) == ("", "")
    line = Activity.objects.get()
    assert (line.what, line.found, line.problem) == ("Transcripts", 0, transcripts.REFUSED)
    # Within the day YouTube is not asked again, and the log gets no second line.
    read_transcripts(timestamp=0)
    assert tube.asked == ["first"] and Activity.objects.count() == 1
    # A day on, it is.
    Activity.objects.update(at=timezone.now() - timedelta(days=1, minutes=1))
    tube.has["first"] = [Captions(["Here we are."], generated=False)]
    read_transcripts(timestamp=0)
    first.refresh_from_db()
    assert first.transcript == "kept"


def test_nothing_is_asked_while_youtube_is_off(tube: YouTube) -> None:
    video("talk-0003")
    Connection.objects.filter(source=Source.YOUTUBE).update(enabled=False)
    read_transcripts(timestamp=0)
    assert tube.asked == []


def test_an_opened_video_says_how_much_of_it_is_a_long_description(
    owner_client: Any, tube: YouTube
) -> None:
    def paragraph(text: str) -> dict[str, Any]:
        return {"type": "paragraph", "spans": [{"text": text}]}

    def described(item: Item) -> int:
        return int(owner_client.get(f"/api/items/{item.pk}").json()["described"])

    # A short description is shown whole.
    short = video("short-one")
    assert described(short) == 0
    # A long one is folded: by its letters, or by the lines its writer broke it into.
    long = video("long-one")
    long.blocks = [long.blocks[0], paragraph("About the video. " * 30), paragraph("Links below.")]
    long.save()
    assert described(long) == 2
    lined = video("lined-one")
    lined.blocks = [lined.blocks[0], paragraph("One\nTwo\nThree"), paragraph("Four\nFive")]
    lined.save()
    assert described(lined) == 2
    # The description ends where the transcript begins.
    tube.has["long-one"] = [Captions(["Here we are."], generated=False)]
    read_transcripts(timestamp=0)
    assert described(long) == 2
    opened = owner_client.get(f"/api/items/{long.pk}").json()
    assert [block["type"] for block in opened["blocks"]][3:] == ["heading", "paragraph"]
    # Nothing but a video has a description to fold.
    article = Item.objects.create(
        source=Source.RSS,
        guid="an-article",
        title="An article",
        blocks=[paragraph("Words. " * 100)],
        published_at=timezone.now(),
    )
    assert described(article) == 0


def test_a_long_video_is_left_until_the_owner_asks(owner_client: Any, tube: YouTube) -> None:
    assert [
        transcripts.minutes(video(f"m{n}", sub=sub))
        for n, sub in enumerate(["video 18:24", "video 1:02:03", "video 0:59", "video", "live now"])
    ] == [18.4, 62.05, 59 / 60, 0, 0]
    Item.objects.all().delete()

    long = video("a-long-talk", sub="video 1:12:40")
    short = video("a-short-one", sub="video 19:59")
    for guid in ("a-long-talk", "a-short-one"):
        tube.has[guid] = [Captions(["Here we are."], generated=False)]
    read_transcripts(timestamp=0)
    # Only the short one is fetched of Munim's own accord, however often it runs.
    read_transcripts(timestamp=0)
    assert tube.asked == ["a-short-one"]

    def stands(item: Item) -> Any:
        return owner_client.get(f"/api/items/{item.pk}").json()["transcript"]

    assert (stands(short), stands(long)) == ("kept", "missing")
    # The owner asks for the long one: the worker fetches it, and it is kept like any other.
    asked = owner_client.post(f"/api/items/{long.pk}/transcript")
    assert asked.status_code == 200 and asked.json()["transcript"] == "asked"
    assert tube.asked == ["a-short-one"], "nothing is fetched inside the request"
    read_transcript(item_id=long.pk)
    opened = owner_client.get(f"/api/items/{long.pk}").json()
    assert opened["transcript"] == "kept"
    assert [block["type"] for block in opened["blocks"]][-2:] == ["heading", "paragraph"]
    assert Activity.objects.order_by("-id").values_list("what", "found").first() == (
        "Transcripts",
        1,
    )
    # Run again, or asked for again, it is left as it is.
    read_transcript(item_id=long.pk)
    owner_client.post(f"/api/items/{long.pk}/transcript")
    assert tube.asked == ["a-short-one", "a-long-talk"]
    assert stands(long) == "kept"


def test_a_transcript_asked_for_says_when_there_is_none_or_it_could_not_be_had(
    owner_client: Any, tube: YouTube
) -> None:
    def ask(item: Item) -> Any:
        assert owner_client.post(f"/api/items/{item.pk}/transcript").status_code == 200
        read_transcript(item_id=item.pk)
        return owner_client.get(f"/api/items/{item.pk}").json()["transcript"]

    # An old video Munim never looked at, which YouTube has no captions for.
    old = video("an-old-one", hours=24 * 60)
    tube.has["an-old-one"] = TranscriptsDisabled("an-old-one")
    assert ask(old) == "empty"
    # Asked again when YouTube refuses: it says so on the video, and why in the log. Even
    # within a day of that, the owner's own asking is tried.
    tube.has["an-old-one"] = RequestBlocked("an-old-one")
    assert ask(old) == "failed"
    assert Activity.objects.order_by("-id").values_list("problem", flat=True).first() == (
        transcripts.REFUSED
    )
    tube.has["an-old-one"] = [Captions(["Here we are."], generated=True)]
    assert ask(old) == "kept"
    # Only a video has one.
    article = Item.objects.create(
        source=Source.RSS, guid="an-article", title="An article", published_at=timezone.now()
    )
    assert owner_client.get(f"/api/items/{article.pk}").json()["transcript"] is None
    assert owner_client.post(f"/api/items/{article.pk}/transcript").status_code == 404
    assert Client().post(f"/api/items/{old.pk}/transcript").status_code == 401


def test_only_english_and_hindi_captions_are_kept(tube: YouTube) -> None:
    def kept(guid: str, *captions: Captions) -> str:
        item = video(guid, hours=24 * 5)
        tube.has[guid] = list(captions)
        read_transcripts(timestamp=0)
        item.refresh_from_db()
        return blocks.text_of(item.blocks[2:]) if item.transcript == "kept" else item.transcript

    # Captions in another language only: the video is treated as having none.
    assert kept("in-spanish", Captions(["Hola."], generated=False, language="es")) == "none"
    # Hindi is kept, and English of any region.
    assert kept("in-hindi", Captions(["Namaste."], generated=False, language="hi")) == (
        "Transcript\n\nNamaste."
    )
    assert kept("in-british", Captions(["Hello."], generated=True, language="en-GB")) == (
        "Transcript (automatic captions)\n\nHello."
    )
    # A person's captions in another language do not stand in the way of YouTube's own in English.
    assert (
        kept(
            "in-both",
            Captions(["Bonjour."], generated=False, language="fr"),
            Captions(["hello there"], generated=True, language="en"),
        )
        == "Transcript (automatic captions)\n\nhello there"
    )


def on() -> None:
    ready("openai")
    FeatureModel.objects.create(feature="transcript", provider="openai", model="gpt-example")


def left(*videos: tuple[int, str]) -> str:
    return json.dumps({"skip": [{"video": number, "why": why} for number, why in videos]})


def stands(client: Client, item: Item) -> tuple[Any, Any]:
    opened = client.get(f"/api/items/{item.pk}").json()
    return opened["transcript"], opened["transcript_why"]


def test_a_model_judges_new_videos_once_and_one_it_leaves_says_why(
    owner_client: Client,
    tube: YouTube,
    model: Any,  # noqa: F811
) -> None:
    on()
    talk, song = video("a-talk", hours=3, origin="Talks"), video("a-song", hours=4)
    video("a-long-talk", sub="video 1:12:40")
    for guid in ("a-talk", "a-song"):
        tube.has[guid] = [Captions(["Here we are."], generated=False)]
    # Given a reason for the second, and for one it was never shown.
    model.said = f"```json\n{left((2, 'A music  video.'), (9, 'Not there.'))}\n```"
    read_transcripts(timestamp=0)
    read_transcripts(timestamp=0)

    assert len(model.seen) == 1 and tube.asked == ["a-talk"]
    sent = model.seen[0][2]["input"]
    assert "[1] a-talk\nFrom Talks, video 18:24\nWhat the video is about." in sent
    assert "a-long-talk" not in sent
    assert stands(owner_client, talk) == ("kept", None)
    assert stands(owner_client, song) == (
        "missing",
        {"head": "Transcript not fetched.", "text": "A music video.", "judged": True},
    )
    line = Activity.objects.get()
    assert (line.what, line.found, line.problem) == ("Transcripts, 1 not needed", 1, "")
    assert {row.feature for row in Usage.objects.all()} == {"transcript"}
    # Saving it changes nothing; the owner's own press fetches it.
    Item.objects.filter(pk=song.pk).update(saved_at=timezone.now())
    read_transcripts(timestamp=0)
    assert tube.asked == ["a-talk"]
    owner_client.post(f"/api/items/{song.pk}/transcript")
    read_transcript(item_id=song.pk)
    assert stands(owner_client, song) == ("kept", None)


def test_a_needed_transcript_is_not_judged_again_while_youtube_has_none_to_give(
    owner_client: Client,
    tube: YouTube,
    model: Any,  # noqa: F811
) -> None:
    on()
    model.said = left()
    first, second = video("first", hours=3), video("second", hours=4)
    tube.has["first"] = RequestBlocked("first")
    read_transcripts(timestamp=0)
    state, why = stands(owner_client, second)
    assert state == "missing" and "YouTube is not giving" in why["text"]
    Activity.objects.update(at=timezone.now() - timedelta(days=1, minutes=1))
    tube.has["first"] = [Captions(["Here we are."], generated=False)]
    read_transcripts(timestamp=0)
    first.refresh_from_db()
    second.refresh_from_db()
    assert (first.transcript, second.transcript) == ("kept", "wait")
    assert "once more" in stands(owner_client, second)[1]["text"]
    assert len(model.seen) == 1


def test_a_video_that_could_not_be_judged_waits(
    owner_client: Client,
    tube: YouTube,
    model: Any,  # noqa: F811
) -> None:
    on()
    talk = video("a-talk")
    model.said = "I would skip it."
    read_transcripts(timestamp=0)
    assert Activity.objects.get().problem == transcripts.UNREADABLE
    # At the limit no model is asked, and the video says so.
    put = owner_client.put("/api/ai/limit", {"limit": 0}, content_type="application/json")
    assert put.status_code == 200
    read_transcripts(timestamp=0)
    assert len(model.seen) == 1 and tube.asked == []
    assert "AI is paused" in stands(owner_client, talk)[1]["text"]


def test_a_video_left_by_a_rule_says_which(owner_client: Client, tube: YouTube) -> None:
    def text(guid: str, **more: Any) -> str:
        state, why = stands(owner_client, video(guid, **more))
        assert state == "missing" and not why["judged"]
        return str(why["text"])

    assert text("long", sub="video 20:01") == "Videos over 20 minutes wait for you to ask."
    assert "two hours after" in text("just-out", hours=1)
    assert "last two weeks" in text("old-one", hours=24 * 30)
    assert "every hour" in text("old-saved", hours=24 * 30, saved_at=timezone.now())
    assert "broadcast" in text("on-air", sub="live now")
    assert "every hour" in text("due-now")
