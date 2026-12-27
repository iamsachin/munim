import { useQuery, useQueryClient } from '@tanstack/react-query';
import {
  useCallback,
  useEffect,
  useEffectEvent,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
  type PointerEvent,
} from 'react';
import { Link, useLocation, useNavigate, useParams, useSearchParams } from 'react-router';
import { useSession } from '../account/session';
import { api, type BookDetail } from '../api/client';
import { useTheme } from '../settings';
import { focusWhenDrawn, shortcutKey } from '../shell/keys';
import { say } from '../shell/Undo';
import { FACES, SIZES, SPACINGS } from '../theme';
import { Kbd } from '../ui/atoms';
import { Button, buttonClass } from '../ui/Button';
import { cx } from '../ui/cx';
import { ErrorState, LoadingRows } from '../ui/States';
import {
  BOOK_WIDTHS,
  type BookText,
  chapterEnd,
  GROUNDS,
  lettersBefore,
  pageAt,
  pagesIn,
  parseBookText,
  partOf,
  percent,
  readingTime,
  readOn,
  type Seen,
  type Spot,
  type Target,
  unitsOf,
  within,
} from './book';
import { BookPage } from './BookPage';
import { BookPanel, PANELS, type PanelName } from './BookPanel';
import type { Begun, Passage } from './BookAsk';
import { useBook } from './bookQueries';
import { useHighlights } from './queries';
import { SelectionHighlight } from './SelectionHighlight';
import { bookMarks } from './units';
import { bookDone } from './useSitting';

const TEXT_KEY = 'munim.book';
/** The space at each side of the text, and between two pages. */
const SIDE = 60;
const BETWEEN = 72;
/** The size a book is read at, before the owner's choice of it. */
const SIZE = 17;

function useBookText() {
  const [text, set] = useState(() => {
    try {
      return parseBookText(localStorage.getItem(TEXT_KEY));
    } catch {
      return parseBookText(null);
    }
  });
  const change = (patch: Partial<BookText>) => {
    const next = { ...text, ...patch };
    set(next);
    try {
      localStorage.setItem(TEXT_KEY, JSON.stringify(next));
    } catch {
      // It still holds until the book is left.
    }
  };
  return [text, change] as const;
}

export function BookReader() {
  const id = Number(useParams().id);
  const query = useBook(id);
  // A file read a moment ago is there at once; anything else is waited for.
  if (query.data) return <OpenBook key={id} book={query.data} />;
  return (
    <main className="flex flex-1 flex-col items-start gap-16 p-24">
      <h1 className="text-title font-semibold">Book</h1>
      {query.isError ? (
        <ErrorState what="the book" onRetry={() => void query.refetch()} />
      ) : (
        <LoadingRows what="the book" />
      )}
      <Link to="/books" className={buttonClass({ size: 'md' })}>
        Back to Books
      </Link>
    </main>
  );
}

// --- finding places on the screen

const placesIn = (flow: HTMLElement) => [...flow.querySelectorAll<HTMLElement>('[data-unit]')];

/** Where a character of a unit is drawn. An empty one, such as a cell, is where it stands. */
function rectAt(unit: HTMLElement, char: number): DOMRect {
  const walker = document.createTreeWalker(unit, NodeFilter.SHOW_TEXT);
  let rest = char;
  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
    const size = node.textContent?.length ?? 0;
    if (rest < size) {
      const range = document.createRange();
      range.setStart(node, rest);
      range.setEnd(node, rest + 1);
      return range.getClientRects()[0] ?? range.getBoundingClientRect();
    }
    rest -= size;
  }
  return unit.getBoundingClientRect();
}

/** The first number from `low` to `high` for which `ok` holds, which it then does for the rest. */
function firstThat(low: number, high: number, ok: (n: number) => boolean) {
  let [from, to] = [low, high];
  while (from < to) {
    const half = (from + to) >> 1;
    if (ok(half)) to = half;
    else from = half + 1;
  }
  return from;
}

/** The first words for which `past` holds: a unit, by its order in the part, and a character. */
function firstPlace(units: readonly HTMLElement[], past: (box: DOMRect) => boolean) {
  const at = (n: number, char: number) => {
    const unit = units[n];
    return unit !== undefined && past(rectAt(unit, char));
  };
  const next = firstThat(0, units.length, (n) => at(n, 0));
  // The unit before it may run on into the page.
  const before = next - 1;
  const last = (units[before]?.textContent.length ?? 0) - 1;
  if (before >= 0 && last > 0 && at(before, last)) {
    return { n: before, char: firstThat(0, last, (char) => at(before, char)) };
  }
  return { n: Math.min(next, Math.max(0, units.length - 1)), char: 0 };
}

/**
 * An open book (owner's choice of design, mocked and approved 2026-12-27). It has the whole
 * window. One part of it is drawn at a time, in columns as tall as the window; turning a page
 * moves them aside. The place is kept as a unit and a character, never as a page of the screen,
 * so it holds when the window, the text or the device changes.
 */
function OpenBook({ book }: { book: BookDetail }) {
  const { parts, letters } = book;
  const navigate = useNavigate();
  // Opened from Today's sitting: how far that goes. The book goes on after it.
  const { until } = (useLocation().state ?? {}) as { until?: unknown };
  const [on, setOn] = useState(false);
  const queries = useQueryClient();
  const { theme } = useTheme();
  const { refused } = useSession();
  const [text, setText] = useBookText();
  const pages = text.layout === 'Pages';

  // Where to go once the part it is in has been drawn. It stays what it is while the window or
  // the text changes, so that the same words are found again and nothing creeps.
  // A highlight in the list of them all leads to its own page (`?at=`), with a way back.
  const [asked, setAsked] = useSearchParams();
  const [start] = useState((): Spot => {
    const at = Number(asked.get('at') ?? NaN);
    return Number.isInteger(at) ? { at } : { unit: book.unit, char: book.char };
  });
  useEffect(() => {
    if (asked.has('at')) setAsked({}, { replace: true });
  }, [asked, setAsked]);
  const target = useRef<Target>(start);
  // Whether that is somewhere new, to be kept, and not the same place laid out again.
  const moved = useRef(false);
  const [n, setN] = useState(() => partOf(parts, start));
  // The letters before what is on screen, and before what follows it.
  const [seen, setSeen] = useState({ from: book.at, to: book.at });
  const [panel, setPanel] = useState<PanelName | null>(null);
  const [quiet, setQuiet] = useState(false);
  const [back, setBack] = useState<number | null>('at' in start && book.at ? book.at : null);
  const [found, setFound] = useState<Passage | null>(null);
  // A question begun by selecting words, for the panel to go on with.
  const [begun, setBegun] = useState<Begun | null>(null);
  const [marks, setMarks] = useState(book.bookmarks);
  const [foot, setFoot] = useState(0);

  const partQuery = (at: number) => ({
    queryKey: ['book-part', book.id, at],
    queryFn: () => api.bookPart(book.id, at),
    staleTime: Infinity,
  });
  const part = useQuery(partQuery(n));
  const blocks = part.data?.blocks;
  const here = parts[n];
  // The part after it is drawn as well, so that two pages side by side go on into it, as in a
  // printed book. Its letters and units follow on, so the two are counted as one.
  const ahead = useQuery({ ...partQuery(n + 1), enabled: pages && n + 1 < parts.length });
  const after = pages ? ahead.data?.blocks : undefined;
  const units = useMemo(() => unitsOf([...(blocks ?? []), ...(after ?? [])]), [blocks, after]);

  const highlights = useHighlights().data;
  const own = useMemo(
    () =>
      (highlights ?? [])
        .filter((h) => h.book_id === book.id)
        .sort((a, b) => a.unit - b.unit || a.start - b.start),
    [highlights, book.id],
  );
  // For each of the two parts drawn. The same while nothing in them changes, so that turning a
  // page draws no text again.
  const drawn = useMemo(
    () =>
      [blocks, after].map((some, k) =>
        bookMarks(unitsOf(some ?? []), parts[n + k]?.first ?? 0, own),
      ),
    [blocks, after, parts, n, own],
  );

  useEffect(() => {
    // The parts on either side, so that turning into them waits for nothing.
    for (const next of [n + 1, n + 2, n - 1]) {
      if (parts[next]) queries.query(partQuery(next)).catch(() => undefined);
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps -- the query's maker is new each time
  }, [n, parts, queries, book.id]);

  // --- the place, on the server

  const waiting = useRef<{ timer: number; send: () => void } | null>(null);
  const keepPlace = (unit: number, char: number) => {
    if (waiting.current) clearTimeout(waiting.current.timer);
    const send = () => {
      waiting.current = null;
      api.setBookPlace(book.id, { unit, char }).catch(refused);
    };
    waiting.current = { timer: window.setTimeout(send, 800), send };
  };
  useEffect(() => {
    const flush = () => {
      if (waiting.current) {
        clearTimeout(waiting.current.timer);
        waiting.current.send();
      }
    };
    window.addEventListener('pagehide', flush);
    return () => {
      window.removeEventListener('pagehide', flush);
      flush();
      // The shelf says how far each book is read.
      void queries.invalidateQueries({ queryKey: ['books'] });
    };
  }, [queries]);

  // --- how long each page is in view, and what is read on it

  const inView = useRef<(Seen & { spent: number; since: number | null }) | null>(null);
  /** Tells the server of the page on screen, now that the owner leaves it for `next`, or closes
   * the book. The last page of all is read once it is closed: nothing follows it. */
  const countPage = (next: Seen | null) => {
    const was = inView.current;
    const now = Date.now();
    if (was) {
      const end = was.to >= letters ? was.to : was.from;
      const read = next ? readOn(was, next, pages) : { start: was.from, end };
      const seconds = Math.round((was.spent + (was.since === null ? 0 : now - was.since)) / 1000);
      if (seconds > 0) {
        api
          .readPage(book.id, { seconds, ...read })
          .then(() => queries.invalidateQueries({ queryKey: ['reading'] }), refused);
      }
    }
    const page = next ?? was;
    inView.current = page && {
      ...{ from: page.from, to: page.to, spent: 0 },
      since: document.hidden ? null : now,
    };
  };
  const closePage = useEffectEvent(() => {
    countPage(null);
  });
  useEffect(() => {
    const close = () => {
      closePage();
    };
    // Behind another tab or window the page is not being read.
    const look = () => {
      const page = inView.current;
      if (!page) return;
      if (page.since !== null) page.spent += Date.now() - page.since;
      page.since = document.hidden ? null : Date.now();
    };
    window.addEventListener('pagehide', close);
    document.addEventListener('visibilitychange', look);
    return () => {
      window.removeEventListener('pagehide', close);
      document.removeEventListener('visibilitychange', look);
      close();
    };
  }, []);

  // --- laying out and turning

  const stage = useRef<HTMLDivElement>(null);
  const flow = useRef<HTMLDivElement>(null);
  /** How the text is laid out now: the width of a page with its gap, how many are side by
   * side, how many the part has and how many are drawn in all, and which is first on screen. */
  const laid = useRef({ step: 1, across: 1, own: 1, columns: 1, column: 0 });

  const move = (column: number, slide: boolean) => {
    laid.current.column = column;
    if (!flow.current) return;
    flow.current.toggleAttribute('data-moving', slide);
    flow.current.style.transform = `translateX(${String(-column * laid.current.step)}px)`;
  };

  /** The place at the top of a page, or of what is scrolled to. */
  const placeAt = (column: number) => {
    const [box, view] = [flow.current, stage.current];
    if (!box || !view) return { n: 0, char: 0 };
    const left = box.getBoundingClientRect().left;
    const top = view.getBoundingClientRect().top;
    return firstPlace(placesIn(box), (rect) =>
      pages ? rect.left - left + 2 >= column * laid.current.step : rect.bottom > top + 4,
    );
  };

  /** Notes what is on screen, once it has been moved to. */
  const settle = (keep: boolean) => {
    if (!here || !stage.current) return;
    const { column, across, columns } = laid.current;
    const at = placeAt(column);
    const from = lettersBefore(units, here, at);
    const end = parts[after ? n + 2 : n + 1]?.start ?? letters;
    const to = pages
      ? column + across < columns
        ? lettersBefore(units, here, placeAt(column + across))
        : end
      : Math.min(end, from + 900);
    const next = { from, to: Math.max(to, from + 1) };
    setSeen(next);
    const page = inView.current;
    // The same page laid out anew goes on being read.
    if (page && (!keep || page.from === from)) page.to = next.to;
    else countPage(next);
    if (!keep) return;
    target.current = { unit: here.first + at.n, char: at.char };
    keepPlace(here.first + at.n, at.char);
  };

  /** Sets the columns for the room there is, and goes to the place that is wanted. */
  const lay = () => {
    const [box, view] = [flow.current, stage.current];
    if (!box || !view || !here || !blocks) return;
    const size = SIZES[text.size];
    const column = BOOK_WIDTHS[text.width] * Math.max(1, size * 0.95);
    const two = pages && view.clientWidth >= 900;
    const room = Math.min(view.clientWidth - 2 * SIDE, two ? 2 * column + BETWEEN : column);
    const width = two ? (room - BETWEEN) / 2 : room;
    const gap = two ? BETWEEN : 2 * SIDE;
    // Computed from the window, so they are not design values.
    Object.assign(box.style, {
      width: `${String(room)}px`,
      columnWidth: pages ? `${String(width)}px` : 'auto',
      columnGap: `${String(gap)}px`,
      transform: 'none',
    });
    box.parentElement?.style.setProperty('width', `${String(room)}px`);
    const step = width + gap;
    laid.current = {
      step,
      across: two ? 2 : 1,
      own: 1,
      columns: pages ? Math.max(1, Math.round((box.scrollWidth + gap) / step)) : 1,
      column: 0,
    };
    const left = box.getBoundingClientRect().left;
    const following = box.querySelector('[data-following]')?.getBoundingClientRect().left;
    const { columns } = laid.current;
    const own = following === undefined ? columns : Math.round((following - left) / step);
    laid.current.own = own;
    const all = placesIn(box);
    const wanted = target.current;
    if (pages && 'back' in wanted && wanted.back > own && n > 0) {
      // Further back than this part goes: on into the one before it.
      target.current = { back: wanted.back - own };
      setN(n - 1);
      return;
    }
    if ('page' in wanted || 'back' in wanted) {
      const last = 'back' in wanted;
      if (pages) move(Math.max(0, last ? own - wanted.back : wanted.page), false);
      else view.scrollTop = last ? view.scrollHeight : 0;
      moved.current = false;
      settle(true);
      return;
    }
    const at = within(units, here, wanted);
    const unit = all[at.n];
    const rect = unit && rectAt(unit, at.char);
    if (pages) move(rect ? Math.max(0, Math.floor((rect.left - left + 2) / step)) : 0, false);
    else if (rect && at.n + at.char > 0) {
      view.scrollTop += rect.top - view.getBoundingClientRect().top - 8;
    } else view.scrollTop = 0;
    settle(moved.current);
    moved.current = false;
  };

  /** Goes to a place anywhere in the book, which is then where the owner is. */
  const go = (to: Target, into: number) => {
    target.current = to;
    moved.current = true;
    if (into === n) lay();
    else setN(into);
  };
  const turn = (by: 1 | -1) => {
    const view = stage.current;
    if (!view || !here || !blocks) return;
    setFound(null);
    document.getSelection()?.removeAllRanges();
    if (!panel) setQuiet(true);
    if (pages) {
      const { column, across, own, columns } = laid.current;
      const next = column + by * across;
      if (next >= 0 && next < own) {
        move(next, true);
        settle(true);
      } else if (by > 0) {
        // Into the next part, past those of its pages already seen; or over it, if all were.
        if (next < columns && parts[n + 1]) go({ page: next - own }, n + 1);
        else if (parts[n + 1] && !after) go({ page: 0 }, n + 1);
        else if (parts[n + 2]) go({ page: 0 }, n + 2);
      } else if (parts[n - 1]) go({ back: -next }, n - 1);
      else go({ page: 0 }, n);
      return;
    }
    const most = view.scrollHeight - view.clientHeight - 2;
    if (by > 0 ? view.scrollTop < most : view.scrollTop > 0) {
      view.scrollBy({ top: by * view.clientHeight * 0.88, behavior: 'smooth' });
    } else if (parts[n + by]) go(by > 0 ? { page: 0 } : { back: 0 }, n + by);
  };
  /** Goes elsewhere, with a way back to here. */
  const jump = (to: Spot) => {
    setBack((was) => was ?? seen.from);
    setQuiet(false);
    go(to, partOf(parts, to));
  };
  // What the text and the window call when they change, as it is at the last drawing. The text
  // itself gets the same two functions all along, so that it is not drawn again for them.
  const latest = useRef({ lay, jump });
  useLayoutEffect(() => {
    latest.current = { lay, jump };
  });
  const goTo = useCallback((unit: number) => {
    latest.current.jump({ unit, char: 0 });
  }, []);
  const drawAgain = useCallback(() => {
    latest.current.lay();
  }, []);
  // Its size changes with the window and with the panel beside it.
  useLayoutEffect(() => {
    latest.current.lay();
    // A highlight's sign takes room in its line.
  }, [blocks, after, text, n, own]);
  useEffect(() => {
    const view = stage.current;
    if (!view) return;
    const watch = new ResizeObserver(() => {
      latest.current.lay();
    });
    watch.observe(view);
    const fonts = () => {
      latest.current.lay();
    };
    // A font that comes late sets every line anew.
    document.fonts.addEventListener('loadingdone', fonts);
    return () => {
      watch.disconnect();
      document.fonts.removeEventListener('loadingdone', fonts);
    };
  }, []);

  const ended = typeof until === 'number' && seen.from < until && seen.to >= until;
  useEffect(() => {
    if (ended) bookDone(book.id, until);
  }, [ended, book.id, until]);

  const mark = marks.find((one) => one.at >= seen.from && one.at < seen.to);
  const toggleMark = () => {
    const wrong = (error: unknown) => {
      if (!refused(error)) say('The bookmark was not changed. Try again.');
    };
    if (mark) {
      api.removeBookmark(book.id, mark.id).then(setMarks, wrong);
      return;
    }
    if (!here) return;
    const at = within(units, here, { at: seen.from });
    api.addBookmark(book.id, { unit: here.first + at.n, char: at.char }).then(setMarks, wrong);
  };
  const open = (name: PanelName) => {
    setPanel(panel === name ? null : name);
    setQuiet(false);
    if (panel === name) return;
    if (name === 'search') focusWhenDrawn('book-search');
    if (name === 'ask') focusWhenDrawn('book-ask');
  };
  const leave = () => {
    void navigate('/books');
  };

  const onKey = useEffectEvent((e: KeyboardEvent) => {
    if (e.key === 'Escape' && !e.defaultPrevented && !document.querySelector('dialog[open]')) {
      if (panel) setPanel(null);
      else leave();
      return;
    }
    const key = shortcutKey(e);
    if (key === null) return;
    const on = e.target instanceof Element ? e.target : null;
    // A button is pressed with the space bar, and the slider moved with the arrows.
    if ((key === ' ' && on?.closest('button, a')) || on?.closest('[role=slider]')) return;
    const moves: Record<string, () => void> = {
      ArrowRight: () => {
        turn(1);
      },
      ArrowLeft: () => {
        turn(-1);
      },
      PageDown: () => {
        turn(1);
      },
      PageUp: () => {
        turn(-1);
      },
      ' ': () => {
        turn(e.shiftKey ? -1 : 1);
      },
    };
    const letters: Record<string, () => void> = {
      j: () => {
        turn(1);
      },
      k: () => {
        turn(-1);
      },
      b: toggleMark,
      ...Object.fromEntries(
        PANELS.map(({ name, key }) => [
          key,
          () => {
            open(name);
          },
        ]),
      ),
    };
    const act = moves[key] ?? (theme.shortcuts === 'On' ? letters[key.toLowerCase()] : undefined);
    if (!act) return;
    e.preventDefault();
    act();
  });
  useEffect(() => {
    document.addEventListener('keydown', onKey);
    return () => {
      document.removeEventListener('keydown', onKey);
    };
  }, []);

  // Scrolled to: told once it pauses, so that nothing is drawn while it moves.
  const pause = useRef(0);
  const onScroll = () => {
    if (pages) return;
    clearTimeout(pause.current);
    pause.current = window.setTimeout(() => {
      settle(true);
    }, 150);
  };
  // The wheel turns one page for one push of it, however many events that push is.
  const wheel = useRef(0);
  const press = useRef(0);

  const unitNow = here ? here.first + within(units, here, { at: seen.from }).n : 0;
  const chapter = here?.title ?? '';
  const end = chapterEnd(parts, n, letters);
  const measures = [
    `${readingTime(end - seen.from)} left in chapter`,
    `${readingTime(letters - seen.from)} left in book`,
    percent(seen.from, letters),
  ];
  const place = `Page ${String(pageAt(seen.from))} of ${String(pagesIn(letters))} · ${measures[foot] ?? ''}`;
  const next = parts[n + 1];
  const bar = cx(
    'absolute inset-x-0 z-5 bg-panel motion-safe:transition-opacity',
    quiet && 'pointer-events-none opacity-0',
  );

  return (
    <main
      aria-label={book.title}
      data-ground={GROUNDS[text.ground]}
      className="flex min-h-0 flex-1 bg-bg text-ink"
    >
      <title>{`${book.title} · Munim`}</title>
      <div
        className="relative flex min-w-0 flex-1 flex-col"
        onPointerMove={(e) => {
          if (!quiet || e.pointerType !== 'mouse') return;
          const box = e.currentTarget.getBoundingClientRect();
          if (e.clientY < box.top + 44 || e.clientY > box.bottom - 44) setQuiet(false);
        }}
      >
        <header inert={quiet} className={cx(bar, '@container top-0 border-b border-line')}>
          {/* Beside a panel in a narrow window the title and the keys give way to the buttons. */}
          <div className="flex h-46 items-center gap-8 px-16 @max-[760px]:gap-4 @max-[760px]:[&_kbd]:hidden">
            <Link to="/books" className={buttonClass({ size: 'md' })}>
              <span aria-hidden="true">‹</span> Books
            </Link>
            <h1 className="mr-auto min-w-0 truncate px-8 @max-[760px]:invisible @max-[760px]:flex-1">
              <span className="font-semibold">{book.title}</span>
              {chapter && <span className="text-mute"> · {chapter}</span>}
            </h1>
            {PANELS.map(({ name, key, says }) => (
              <Button
                key={name}
                aria-pressed={panel === name}
                aria-keyshortcuts={key}
                variant={name === 'ask' ? 'ai' : 'ghost'}
                className={cx(
                  name === 'ask'
                    ? 'aria-pressed:border-ai'
                    : 'aria-pressed:border-ink aria-pressed:bg-card',
                )}
                onClick={() => {
                  open(name);
                }}
              >
                {says}
                <Kbd aria-hidden="true">{key.toUpperCase()}</Kbd>
              </Button>
            ))}
            <Button
              aria-pressed={mark !== undefined}
              aria-keyshortcuts="b"
              className="aria-pressed:border-ink aria-pressed:bg-card"
              onClick={toggleMark}
            >
              {mark ? 'Bookmarked' : 'Bookmark'}
              <Kbd aria-hidden="true">B</Kbd>
            </Button>
          </div>
        </header>
        <p
          aria-hidden="true"
          className={cx(
            'pointer-events-none absolute inset-x-0 top-20 px-40 text-center text-sm text-mute',
            !quiet && 'opacity-0',
          )}
        >
          <span className="block truncate">{chapter}</span>
        </p>
        {quiet && mark && (
          <span
            aria-hidden="true"
            className="absolute top-0 right-32 h-32 w-20 bg-accent [clip-path:polygon(0_0,100%_0,100%_100%,50%_76%,0_100%)]"
          />
        )}

        {/* What a mouse does here the keys and the arrows beside it do too. */}
        {/* eslint-disable-next-line jsx-a11y/click-events-have-key-events, jsx-a11y/no-static-element-interactions */}
        <div
          ref={stage}
          onScroll={onScroll}
          onWheel={(e) => {
            const by = Math.abs(e.deltaX) > Math.abs(e.deltaY) ? e.deltaX : e.deltaY;
            if (!pages || Math.abs(by) < 12 || e.timeStamp - wheel.current < 450) return;
            wheel.current = e.timeStamp;
            turn(by > 0 ? 1 : -1);
          }}
          onClick={(e) => {
            clearTimeout(press.current);
            const link =
              e.target instanceof Element && e.target.closest('a, button, mark[data-pressable]');
            if (link || !document.getSelection()?.isCollapsed) return;
            const box = flow.current?.parentElement?.getBoundingClientRect();
            if (pages && box && e.clientX < box.left) turn(-1);
            else if (pages && box && e.clientX > box.right) turn(1);
            // It waits a moment: a second press selects a word.
            else {
              press.current = window.setTimeout(() => {
                if (document.getSelection()?.isCollapsed) setQuiet(!quiet && !panel);
              }, 280);
            }
          }}
          className={cx(
            'absolute inset-x-0 top-58 bottom-58',
            pages ? 'overflow-clip' : 'overflow-y-auto',
          )}
        >
          <div className={cx('mx-auto', pages && 'h-full overflow-clip')}>
            <div
              ref={flow}
              data-highlight-book={book.id}
              lang={book.language || undefined}
              style={{
                fontFamily: FACES[text.face],
                fontSize: SIZE * SIZES[text.size],
                lineHeight: 1.6 + SPACINGS[text.spacing],
              }}
              className={cx('wrap-anywhere', pages ? 'book-pages' : 'pb-40')}
            >
              {[blocks, after].map((some, k) => {
                const its = parts[n + k];
                return (
                  some &&
                  its && (
                    <div
                      key={n + k}
                      data-following={k || undefined}
                      className={cx(k > 0 && 'break-before-column')}
                    >
                      <BookPage
                        blocks={some}
                        first={its.first}
                        marks={drawn[k] ?? []}
                        found={found}
                        onGo={goTo}
                        onPicture={drawAgain}
                      />
                    </div>
                  )
                );
              })}
            </div>
            {!pages && blocks && (
              <div className="flex justify-between gap-16 border-t border-line pt-16 pb-40">
                {parts[n - 1] ? (
                  <Button
                    size="md"
                    onClick={() => {
                      go({ back: 0 }, n - 1);
                    }}
                  >
                    Previous
                  </Button>
                ) : (
                  <span />
                )}
                {next && (
                  <Button
                    size="md"
                    onClick={() => {
                      go({ page: 0 }, n + 1);
                    }}
                  >
                    {next.begins && next.title ? `Next: ${next.title}` : 'Go on'}
                  </Button>
                )}
              </div>
            )}
          </div>
          {part.isPending && (
            <div className="absolute inset-0">
              <LoadingRows what="the page" />
            </div>
          )}
          {part.isError && <ErrorState what="the page" onRetry={() => void part.refetch()} />}
        </div>
        {pages && (
          <>
            <Arrow
              name="Previous page"
              disabled={seen.from === 0}
              onPress={() => {
                turn(-1);
              }}
            />
            <Arrow
              name="Next page"
              disabled={seen.to >= letters}
              onPress={() => {
                turn(1);
              }}
            />
          </>
        )}

        {ended && !on && (
          <div
            className={cx(
              'absolute left-1/2 z-5 flex -translate-x-1/2 items-center overflow-hidden rounded-pill border border-dim bg-card text-sm font-semibold',
              // With the bars away it lies in the margin under the page, and covers no words.
              quiet ? 'bottom-10' : 'bottom-76',
            )}
          >
            <span role="status" className="px-16 whitespace-nowrap">
              That was your sitting
            </span>
            <Link
              to="/"
              className="grid min-h-36 place-items-center border-l border-line px-16 whitespace-nowrap hover:bg-panel"
            >
              Back to Today
            </Link>
            <button
              type="button"
              aria-label="Keep reading"
              title="Keep reading"
              className="min-h-36 cursor-pointer border-l border-line px-16 hover:bg-panel"
              onClick={() => {
                setOn(true);
              }}
            >
              <span aria-hidden="true">✕</span>
            </button>
          </div>
        )}
        {back !== null && !quiet && (!ended || on) && (
          <div className="absolute bottom-76 left-1/2 z-5 flex -translate-x-1/2 overflow-hidden rounded-pill border border-dim bg-card text-sm font-semibold">
            <button
              type="button"
              className="min-h-36 cursor-pointer px-16 hover:bg-panel"
              onClick={() => {
                setBack(null);
                setFound(null);
                go({ at: back }, partOf(parts, { at: back }));
              }}
            >
              Back to page {pageAt(back)}
            </button>
            <button
              type="button"
              aria-label="Stay here"
              title="Stay here"
              className="min-h-36 cursor-pointer border-l border-line px-16 hover:bg-panel"
              onClick={() => {
                setBack(null);
              }}
            >
              <span aria-hidden="true">✕</span>
            </button>
          </div>
        )}
        <p
          aria-hidden="true"
          className={cx(
            'pointer-events-none absolute inset-x-0 bottom-20 text-center text-sm text-mute',
            !quiet && 'opacity-0',
          )}
        >
          {place}
        </p>
        <footer inert={quiet} className={cx(bar, 'bottom-0 border-t border-line px-16 pt-4 pb-8')}>
          <Scrubber
            book={book}
            at={seen.from}
            says={place}
            onPick={(at) => {
              jump({ at });
            }}
          />
          <div className="flex justify-center">
            <button
              type="button"
              title="Show another measure"
              className="min-h-28 cursor-pointer px-8 text-sm text-mute hover:text-ink"
              onClick={() => {
                setFoot((foot + 1) % measures.length);
              }}
            >
              {place}
            </button>
          </div>
        </footer>
      </div>
      <SelectionHighlight
        onAsk={(words, unit) => {
          const cut = words.length > 120 ? `${words.slice(0, 120)}…` : words;
          setBegun((was) => ({
            question: `What does “${cut}” mean here?`,
            unit,
            times: (was?.times ?? 0) + 1,
          }));
          setPanel('ask');
          setQuiet(false);
          focusWhenDrawn('book-ask');
        }}
      />
      {panel && (
        <BookPanel
          name={panel}
          book={book}
          at={seen.from}
          marks={marks}
          highlights={own}
          ask={{ upto: seen.to, unit: unitNow, begun }}
          text={text}
          onText={setText}
          onJump={jump}
          onFound={(hit) => {
            setFound(hit);
            jump({ unit: hit.unit, char: hit.start });
          }}
          onUnmark={(one) => {
            api.removeBookmark(book.id, one).then(setMarks, (error: unknown) => {
              if (!refused(error)) say('The bookmark was not removed. Try again.');
            });
          }}
          onClose={() => {
            setPanel(null);
          }}
        />
      )}
    </main>
  );
}

function Arrow({
  name,
  disabled,
  onPress,
}: {
  name: 'Previous page' | 'Next page';
  disabled: boolean;
  onPress: () => void;
}) {
  const back = name === 'Previous page';
  return (
    <button
      type="button"
      aria-label={name}
      disabled={disabled}
      onClick={onPress}
      className={cx(
        'absolute top-58 bottom-58 grid w-48 cursor-pointer place-items-center text-headline text-dim hover:text-ink disabled:cursor-default disabled:opacity-30',
        back ? 'left-4' : 'right-4',
      )}
    >
      <span aria-hidden="true">{back ? '‹' : '›'}</span>
    </button>
  );
}

/** With more chapters than this their marks run together and say nothing. */
const MOST_TICKS = 60;

/** The whole book as a line, with where its chapters begin: pressed or dragged, it goes there. */
function Scrubber({
  book,
  at,
  says,
  onPick,
}: {
  book: BookDetail;
  at: number;
  says: string;
  onPick: (at: number) => void;
}) {
  const [held, setHeld] = useState<number | null>(null);
  const share = (letters: number) => `${String((letters / Math.max(1, book.letters)) * 100)}%`;
  const now = held ?? at;
  const chapters = book.parts.filter((part) => part.begins && part.start > 0);
  const under = (e: PointerEvent<HTMLElement>) => {
    const box = e.currentTarget.getBoundingClientRect();
    const way = Math.max(0, Math.min(1, (e.clientX - box.left) / box.width));
    return Math.min(book.letters - 1, Math.round(way * book.letters));
  };
  const step = (by: number) => {
    onPick(Math.max(0, Math.min(book.letters - 1, at + by)));
  };
  return (
    <div
      role="slider"
      tabIndex={0}
      aria-label="Place in the book"
      aria-valuemin={1}
      aria-valuemax={pagesIn(book.letters)}
      aria-valuenow={pageAt(now)}
      aria-valuetext={says}
      onPointerDown={(e) => {
        if (e.button !== 0) return;
        e.currentTarget.setPointerCapture(e.pointerId);
        setHeld(under(e));
      }}
      onPointerMove={(e) => {
        if (held !== null) setHeld(under(e));
      }}
      onPointerUp={() => {
        if (held !== null) onPick(held);
        setHeld(null);
      }}
      onPointerCancel={() => {
        setHeld(null);
      }}
      onKeyDown={(e) => {
        const by = {
          ArrowRight: 1500,
          ArrowUp: 1500,
          ArrowLeft: -1500,
          ArrowDown: -1500,
          PageUp: 15_000,
          PageDown: -15_000,
          Home: -Infinity,
          End: Infinity,
        }[e.key];
        if (by === undefined) return;
        e.preventDefault();
        step(by);
      }}
      className="relative h-22 cursor-pointer touch-none select-none"
    >
      <span className="absolute inset-x-0 top-9 h-4 rounded-pill bg-line" />
      <span
        className="absolute top-9 left-0 h-4 rounded-pill bg-accent"
        style={{ width: share(now) }}
      />
      {chapters.length <= MOST_TICKS &&
        chapters.map((part) => (
          <span
            key={part.first}
            className="absolute top-7 h-8 w-px bg-dim"
            style={{ left: share(part.start) }}
          />
        ))}
      <span
        className="absolute top-4 -ml-7 size-14 rounded-pill bg-accent ring-3 ring-panel"
        style={{ left: share(now) }}
      />
      {held !== null && (
        <span
          className="absolute bottom-full max-w-320 -translate-x-1/2 truncate rounded-5 border border-dim bg-card px-8 py-4 text-sm"
          style={{ left: `clamp(160px, ${share(held)}, 100% - 160px)` }}
        >
          Page {pageAt(held)} · {book.parts[partOf(book.parts, { at: held })]?.title}
        </span>
      )}
    </div>
  );
}
