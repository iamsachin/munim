import {
  Fragment,
  useEffect,
  useEffectEvent,
  useMemo,
  useRef,
  useState,
  type CSSProperties,
  type RefObject,
} from 'react';
import { Navigate, useParams, useSearchParams } from 'react-router';
import type { Item } from '../api/client';
import { useTheme } from '../settings';
import { focusWhenDrawn, useKeys } from '../shell/keys';
import { ScreenHeader } from '../shell/ScreenHeader';
import { Found, Kbd, MediaThumb, SaveDot, SourceTag, SOURCES, type Source } from '../ui/atoms';
import { Button } from '../ui/Button';
import { Chip } from '../ui/Chip';
import { cx } from '../ui/cx';
import { Input } from '../ui/Input';
import { Older, useOlder } from '../ui/Older';
import { PaneEdge, PaneFill, usePane, type Pane } from '../ui/pane';
import { EmptyState, ErrorState, LoadingRows } from '../ui/States';
import { Cell, RowButton, Table, TableBody, TableHeader, TableRow, Th } from '../ui/Table';
import { AiToolsButton, AskCard } from './AskCard';
import { LinkedPages } from './LinkedPages';
import { useFacts } from './Facts';
import { useWorth, VerdictIcon, withWorth, WorthButton, WorthCard } from './Worth';
import { onlyLinksTo } from './links';
import { Tags } from './Tags';
import { TextSettings, TextSettingsButton } from './TextSettings';
import { Blocks } from './Blocks';
import { ContentsButton, ContentsCard, useContents } from './Contents';
import { EMPTY, X_REPLIES } from './copy';
import { foldsOf, linesOf } from './folds';
import { MarkControls, SelectBox, useMarking } from './Marking';
import { RemovePage } from './RemovePage';
import { AlsoButton, AlsoIn, AlsoRows } from './Story';
import { Left, LeftNow, lengthOf, ProgressLine, started, useProgress } from './progress';
import { MarginNotes } from './Pencil';
import { hasNotes, marksFor, unitsOf, type Cited } from './units';
import { Described } from './Described';
import { Ending } from './Ending';
import { GetTranscript } from './GetTranscript';
import { MediaPreview } from './MediaPreview';
import { MuteButton, MuteCard } from './Muting';
import { OpenOriginal } from './OpenOriginal';
import {
  age,
  PAGE,
  TEXTS,
  useAiTools,
  useChangeItem,
  useFoldReply,
  useItem,
  useItems,
  useSettled,
  useTagItem,
} from './queries';

// The first column is the source's icon, with room before it for the dot of an unread row.
const COLS = 'grid-cols-[32px_minmax(0,1fr)_56px_36px_16px]';
// A list of newsletters alone has no envelope on every row (owner's request, 2026-12-09): it
// said nothing the screen's name had not. Its first column is only the room an unread dot has.
const BARE = 'grid-cols-[0px_minmax(0,1fr)_56px_36px_16px]';
const FILTERS = ['All', 'Unread', 'Saved', 'Video'] as const;
type Filter = (typeof FILTERS)[number];

const isSource = (code: string): code is Source => Object.hasOwn(SOURCES, code);

export function Stream() {
  const param = useParams().source?.toUpperCase();
  const source = param !== undefined && isSource(param) ? param : undefined;
  const { theme } = useTheme();
  // Until one is chosen the list is what is unread (owner's request, 2026-12-26), and a search
  // looks through everything, read or not.
  const [picked, setFilter] = useState<Filter>();
  // The list keeps the width its header needs: title, filters and the search field.
  const [pane, paneGrid] = usePane('stream', 440);
  const ai = useAiTools();
  // An address like /stream?item=7 is a link to one item, which then opens.
  // It may also name words in the item, or in one of its replies: a citation's.
  const [address] = useSearchParams();
  // A search made in the top bar arrives as /stream?q=words, and can be changed here.
  const sent = address.get('q') ?? '';
  const [query, setQuery] = useState(sent);
  const [seen, setSeen] = useState(sent);
  if (sent !== seen) {
    setSeen(sent);
    setQuery(sent);
  }
  const filter = picked ?? (query.trim() ? 'All' : 'Unread');
  const linked = Number(address.get('item')) || undefined;
  const quote = address.get('quote');
  const reply = address.get('reply');
  const cited = quote ? { quote, reply: reply === null ? null : Number(reply) } : undefined;
  const [chosen, setChosen] = useState(linked);
  // An item opened from another's "Also in": it has no row of its own to be found by.
  const [elsewhere, setElsewhere] = useState<number>();
  // The stories whose other places are shown.
  const [unfolded, setUnfolded] = useState<ReadonlySet<number>>(new Set());
  // The item shown large. `play` starts its video at once: choosing a card is choosing to watch.
  const [zoom, setZoom] = useState<{ id: number; play: boolean } | null>(null);
  // YouTube is looked at as much as read, so its page opens as cards of stills. The choice
  // between that and the list is kept in this browser.
  const [view, setView] = useState<View>(storedView);
  const cards = source === 'YT' && view === 'Cards';
  // Ages are worked out against one moment, so they do not change while the screen is open.
  const [now] = useState(() => Date.now());

  // Items opened while the Unread filter is on. They stay listed until the filter changes:
  // without this, opening an unread item would remove it from under the owner's eyes.
  const [keptOpen, setKeptOpen] = useState<ReadonlySet<number>>(new Set());

  // What is asked of the server is what was typed once the typing has paused.
  const asked = useSettled(query.trim(), 250);
  // How many are asked for: a page, and another each time the owner asks for older ones. It
  // starts again with each list.
  const list = `${source ?? ''}|${filter === 'Saved' ? 'saved' : 'all'}|${asked}`;
  const older = useOlder(PAGE, list);
  const items = useItems({
    source,
    show: filter === 'Saved' ? 'saved' : 'all',
    q: asked,
    limit: older.ask,
  });
  const change = useChangeItem();
  // The list holds still (owner's request, 2026-12-06): what arrives while it is on screen
  // waits, counted, until asked for, so that no row moves from under the pointer.
  const shown = `${list}|${String(older.limit)}`;
  const [held, setHeld] = useState<{ shown: string; ids: ReadonlySet<number> }>();
  const all = items.data ?? [];
  // An empty list says why: a filter hides everything, or nothing is in.
  const nothing = query.trim()
    ? EMPTY.search
    : filter === 'Saved' || filter === 'Video' || all.length > 0
      ? EMPTY.filter
      : source === 'WEB'
        ? EMPTY.pages
        : source === 'NL'
          ? EMPTY.newsletters
          : EMPTY.stream;
  // Taken once the list is fresh: arriving at the screen shows the newest there is.
  if (items.isSuccess && !items.isFetching && !items.isPlaceholderData && held?.shown !== shown) {
    setHeld({ shown, ids: new Set(all.map((item) => item.id)) });
  }
  const steady = held?.shown === shown ? held.ids : undefined;
  const waiting = steady ? all.filter((item) => !steady.has(item.id)).length : 0;
  // Video (which the server has no notion of yet) and Unread are narrowed here.
  const rows = all.filter(
    (item) =>
      (!steady || steady.has(item.id)) &&
      (filter !== 'Video' || item.media === 'Video') &&
      (filter !== 'Unread' || item.unread || keptOpen.has(item.id)),
  );
  // Mark all reaches the whole list on the server, unless a search or a filter of this
  // screen's own has narrowed the rows: then it means the rows.
  const marking = useMarking(
    { source },
    rows,
    asked !== '' || filter === 'Saved' || filter === 'Video',
  );
  // Without icons, unless rows are being selected: the box to tick stands where the icon would.
  const bare = source === 'NL' && !marking.selected;
  const cols = bare ? BARE : COLS;
  const tail = <Older older={older} held={items.data?.length} busy={items.isFetching} />;
  const arrived = waiting > 0 && (
    <div className="flex justify-center border-b border-line py-8">
      <Button
        variant="primary"
        onClick={() => {
          setHeld({ shown, ids: new Set(all.map((item) => item.id)) });
        }}
      >
        {waiting} new {waiting === 1 ? 'item' : 'items'} · show
      </Button>
    </div>
  );
  // The open item is the one chosen, if it is in the list on screen; otherwise the first row.
  // An item linked to is open even if it is not listed: it may be too old to be.
  const unlisted = chosen !== undefined && (chosen === linked || chosen === elsewhere);
  const current = rows.find((item) => item.id === chosen) ?? (unlisted ? undefined : rows[0]);
  const openId = current?.id ?? (unlisted ? chosen : undefined);
  const zoomed = rows.find((item) => item.id === zoom?.id);

  /**
   * Opens an item and marks it read. Only a deliberate choice does this: the row shown by
   * default stays unread, or opening the Unread filter would read its way down the list.
   */
  const open = (id: number) => {
    setChosen(id);
    if (filter === 'Unread') setKeptOpen((kept) => new Set(kept).add(id));
    if (rows.find((item) => item.id === id)?.unread) change.mutate({ id, read: true });
  };
  /** Opens another of the places a story is in. */
  const openPlace = (id: number) => {
    setElsewhere(id);
    if (rows.some((item) => item.id === id)) {
      open(id);
      return;
    }
    setChosen(id);
    const row = rows.find((item) => item.also?.some((place) => place.id === id));
    if (filter === 'Unread' && row) setKeptOpen((kept) => new Set(kept).add(row.id));
    change.mutate({ id, read: true });
  };
  const move = (step: number) => {
    // From one of a story's other places, the way on is from the story's row.
    const at = rows.findIndex(
      (item) => item.id === openId || (!current && item.also?.some((p) => p.id === openId)),
    );
    const next = rows[at < 0 ? 0 : Math.min(rows.length - 1, Math.max(0, at + step))];
    if (next) open(next.id);
  };
  useKeys(
    {
      j: () => {
        move(1);
      },
      k: () => {
        move(-1);
      },
      s: () => {
        if (current) change.mutate({ id: current.id, saved: !current.saved_at });
      },
      l: () => {
        if (current) change.mutate({ id: current.id, later: !current.later_at });
      },
      u: () => {
        if (current && !current.unread) change.mutate({ id: current.id, read: false });
      },
      a: () => {
        // The AI box may be hidden: it is shown, and its field takes the cursor once drawn.
        ai.show();
        focusWhenDrawn('item-ask');
      },
      f: pane.toggle,
      x: () => {
        if (current && !cards) marking.toggle(current.id);
      },
      // Only while rows are being selected: Esc is otherwise left to whatever is open.
      ...(marking.selected && { r: marking.markSelected, Escape: marking.stop }),
    },
    theme.shortcuts === 'On',
  );
  // Keep the selected row in view when it is moved with the keyboard.
  useEffect(() => {
    document.querySelector('main [aria-current="true"]')?.scrollIntoView({ block: 'nearest' });
  }, [current?.id]);

  // An address like /stream/mastodon names no source we have.
  if (param !== undefined && !source) return <Navigate to="/today" replace />;

  return (
    <div
      ref={paneGrid}
      style={pane.style}
      className={cx(
        'grid min-h-0 flex-1',
        pane.filled
          ? 'grid-cols-1'
          : pane.width === null
            ? 'grid-cols-[minmax(0,1.5fr)_minmax(280px,0.8fr)]'
            : 'grid-cols-[minmax(440px,1fr)_minmax(0,var(--pane))]',
      )}
    >
      {/* Expanded, the pane has the area to itself; j and k still move through the list. */}
      <main className={cx('flex min-h-0 min-w-0 flex-col', pane.filled && 'hidden')}>
        <ScreenHeader title={source ? SOURCES[source].name : 'Stream'}>
          {marking.selected && <MarkControls marking={marking} keys />}
          {!marking.selected &&
            FILTERS.map((f) => (
              <Chip
                key={f}
                on={filter === f}
                onClick={() => {
                  setFilter(f);
                  setKeptOpen(new Set());
                }}
              >
                {f}
              </Chip>
            ))}
          {!marking.selected && <MarkControls marking={marking} keys select={!cards} />}
          {!marking.selected && source === 'YT' && (
            <div role="group" aria-label="View" className="ml-auto flex gap-8">
              {VIEWS.map((v) => (
                <Chip
                  key={v}
                  on={view === v}
                  onClick={() => {
                    setView(v);
                    try {
                      localStorage.setItem(VIEW_KEY, v);
                    } catch {
                      // Storage can be switched off; the choice then lasts until the page is left.
                    }
                  }}
                >
                  {v}
                </Chip>
              ))}
            </div>
          )}
          {!marking.selected && (
            <Input
              aria-label="Search the stream"
              placeholder="Search the stream"
              value={query}
              onChange={(e) => {
                setQuery(e.target.value);
              }}
              className={cx('max-w-220 flex-[1_1_100px]', source !== 'YT' && 'ml-auto')}
            />
          )}
        </ScreenHeader>
        {cards ? (
          <div
            role="list"
            aria-label="Stream"
            className="grid min-h-0 flex-1 auto-rows-max grid-cols-[repeat(auto-fill,minmax(210px,1fr))] gap-16 overflow-y-auto p-16"
          >
            {rows.map((item) => (
              <VideoCard
                key={item.id}
                item={item}
                now={now}
                selected={item.id === current?.id}
                onOpen={() => {
                  // Opened like a row (it is the one in the thread pane, and is read), and
                  // shown large to be watched.
                  open(item.id);
                  setZoom({ id: item.id, play: true });
                }}
                onSave={() => {
                  change.mutate({ id: item.id, saved: !item.saved_at });
                }}
              />
            ))}
            <div className="col-span-full empty:hidden">
              {items.isPending && <LoadingRows what="the stream" />}
              {items.isError && (
                <ErrorState what="the stream" onRetry={() => void items.refetch()} />
              )}
              {items.isSuccess && rows.length === 0 && <p className="py-8 text-mute">{nothing}</p>}
            </div>
          </div>
        ) : (
          <Table label="Stream" className="flex min-h-0 flex-1 flex-col">
            <TableHeader className={cols}>
              <Th>
                <span className="sr-only">Source</span>
              </Th>
              <Th>Item</Th>
              <Th className="text-right">Replies</Th>
              <Th className="text-right">Age</Th>
              <Th>
                <span className="sr-only">Saved</span>
              </Th>
            </TableHeader>
            <TableBody className="min-h-0 flex-1 overflow-y-auto">
              {arrived}
              {rows.map((item) => (
                <Fragment key={item.id}>
                  <TableRow
                    selected={item.id === current?.id}
                    className={cx(cols, 'min-h-44 items-center')}
                  >
                    <Cell className="relative pl-8">
                      {item.unread && (
                        <span
                          aria-hidden="true"
                          className="absolute top-1/2 -left-5 size-5 -translate-y-1/2 rounded-pill bg-accent"
                        />
                      )}
                      {marking.selected ? (
                        <SelectBox item={item} marking={marking} />
                      ) : (
                        !bare && <SourceTag src={item.source} icon={item.icon} />
                      )}
                    </Cell>
                    <Cell className="flex min-w-0 items-center gap-8">
                      {item.media && (
                        <MediaThumb
                          kind={item.media}
                          src={item.thumb}
                          onClick={() => {
                            setZoom({ id: item.id, play: false });
                          }}
                        />
                      )}
                      <span
                        className={cx(
                          'flex min-w-0 flex-1 flex-col',
                          (item.match || item.opening || !!item.also?.length) && 'gap-2 py-4',
                        )}
                      >
                        <RowButton
                          onClick={() => {
                            open(item.id);
                          }}
                          className={cx('min-w-0 truncate', item.unread && 'font-semibold')}
                        >
                          {item.title}{' '}
                          <span className="pl-8 text-meta font-normal text-mute">
                            {[
                              item.origin,
                              item.sub,
                              // What is read says how long it takes, unless it says what is left.
                              item.opening && !started(item) && `${String(item.minutes)} min`,
                            ]
                              .filter(Boolean)
                              .join(' · ')}
                          </span>
                        </RowButton>
                        {/* In a search: the words round the match, when the title has none. */}
                        {item.match && (
                          <span className="truncate text-note text-mute">
                            {item.match.reply && 'In a reply: '}
                            {item.match.text.slice(0, item.match.start)}
                            <Found>{item.match.text.slice(item.match.start, item.match.end)}</Found>
                            {item.match.text.slice(item.match.end)}
                          </span>
                        )}
                        {/* How an email, an article or a saved page begins (owner's request,
                          2026-12-09): a title alone did not say whether to open it. */}
                        {!item.match && item.opening && (
                          <span className="truncate text-note text-mute">{item.opening}</span>
                        )}
                        <AlsoButton
                          item={item}
                          open={unfolded.has(item.id)}
                          onToggle={() => {
                            setUnfolded((was) => {
                              const next = new Set(was);
                              if (!next.delete(item.id)) next.add(item.id);
                              return next;
                            });
                          }}
                        />
                      </span>
                      {/* A long item that was begun says how much of it is left. */}
                      {started(item) && <Left item={item} />}
                      {/* What a model said when the owner asked if it is worth reading. */}
                      <VerdictIcon verdict={item.verdict} />
                    </Cell>
                    <Cell className="text-right text-meta text-mute">{item.replies || ''}</Cell>
                    <Cell className="text-right text-meta text-mute">
                      {age(item.published_at, now)}
                    </Cell>
                    <Cell>
                      <SaveDot
                        saved={item.saved_at !== null}
                        onToggle={() => {
                          change.mutate({ id: item.id, saved: !item.saved_at });
                        }}
                      />
                    </Cell>
                  </TableRow>
                  {unfolded.has(item.id) && (
                    <AlsoRows
                      item={item}
                      current={openId}
                      now={now}
                      className={cols}
                      onOpen={openPlace}
                    />
                  )}
                </Fragment>
              ))}
              {items.isPending && (
                <div role="row">
                  <Cell>
                    <LoadingRows what="the stream" />
                  </Cell>
                </div>
              )}
              {items.isError && (
                <div role="row">
                  <Cell>
                    <ErrorState what="the stream" onRetry={() => void items.refetch()} />
                  </Cell>
                </div>
              )}
              {tail}
              {items.isSuccess && rows.length === 0 && (
                <div role="row">
                  <Cell className="px-16 py-24 text-mute">{nothing}</Cell>
                </div>
              )}
            </TableBody>
            {/* The keys for moving about, where the eye already is (owner's request, 2026-12-06). */}
            <div
              aria-hidden="true"
              className="flex flex-none items-center gap-16 border-t border-line px-16 py-4 text-meta text-mute"
            >
              <span>
                <Kbd>J</Kbd> <Kbd>K</Kbd> move
              </span>
              <span>
                <Kbd>S</Kbd> save
              </span>
              <span>
                <Kbd>L</Kbd> read later
              </span>
              <span>
                <Kbd>/</Kbd> search
              </span>
              <span>
                <Kbd>?</Kbd> all keys
              </span>
            </div>
          </Table>
        )}
      </main>

      {openId !== undefined ? (
        <Thread
          key={openId}
          id={openId}
          unread={current?.unread}
          now={now}
          q={asked}
          cited={openId === linked ? cited : undefined}
          pane={pane}
          screen={source ? SOURCES[source].name : 'Stream'}
          onOpen={openPlace}
        />
      ) : (
        <aside aria-label="Thread" className="border-l border-line bg-panel" />
      )}

      {zoomed && (
        <MediaPreview
          item={zoomed}
          play={zoom?.play ?? false}
          now={now}
          onOpenThread={() => {
            open(zoomed.id);
            setZoom(null);
          }}
          onClose={() => {
            setZoom(null);
          }}
        />
      )}
    </div>
  );
}

const VIEWS = ['Cards', 'List'] as const;
type View = (typeof VIEWS)[number];
const VIEW_KEY = 'munim.youtube-view';
/** The view chosen last time in this browser. Anything else found there means the default. */
function storedView(): View {
  try {
    return localStorage.getItem(VIEW_KEY) === 'List' ? 'List' : 'Cards';
  } catch {
    return 'Cards';
  }
}

/**
 * A video as a card: its still with its length, its title, and who posted it when. Choosing it
 * opens it large, playing.
 */
function VideoCard({
  item,
  now,
  selected,
  onOpen,
  onSave,
}: {
  item: Item;
  now: number;
  selected: boolean;
  onOpen: () => void;
  onSave: () => void;
}) {
  const [noStill, setNoStill] = useState(false);
  // "video 18:24" in a row; on a still, just the length.
  const length = item.sub.replace(/^video\s*/, '');
  return (
    <div role="listitem" className="flex min-w-0 flex-col gap-4">
      <button
        type="button"
        aria-current={selected || undefined}
        onClick={onOpen}
        className="group flex cursor-pointer flex-col gap-8 text-left"
      >
        <span
          className={cx(
            'stripes relative block aspect-video overflow-hidden rounded-6 border',
            selected ? 'border-accent' : 'border-line group-hover:border-accent',
          )}
        >
          {item.thumb && !noStill && (
            <img
              src={item.thumb}
              alt=""
              loading="lazy"
              onError={() => {
                setNoStill(true);
              }}
              className="size-full object-cover"
            />
          )}
          {length && (
            <span className="absolute right-4 bottom-4 rounded-4 bg-scrim px-4 text-code text-ink">
              {length}
            </span>
          )}
        </span>
        <span className={cx('line-clamp-2 text-pretty', item.unread && 'font-semibold')}>
          {item.title}
        </span>
      </button>
      <div className="flex items-center gap-8 text-meta text-mute">
        <span className="min-w-0 flex-1 truncate">
          {item.origin} · {age(item.published_at, now)}
        </span>
        <SaveDot saved={item.saved_at !== null} onToggle={onSave} />
      </div>
    </div>
  );
}

/**
 * The words a search matched in the open item: how many, where each is down the text (0 at the
 * top, 1 at the bottom), which one the owner is at, and a way to go to another. They are found
 * in the page itself, by the mark each one is drawn with.
 */
function useFoundMarks(
  scroller: RefObject<HTMLDivElement | null>,
  text: RefObject<HTMLDivElement | null>,
  key: string,
) {
  const [tops, setTops] = useState<readonly number[]>([]);
  const [at, setAt] = useState(0);
  const marks = () => [...(text.current?.querySelectorAll<HTMLElement>('mark[data-found]') ?? [])];
  const place = (mark: HTMLElement, within: HTMLElement) =>
    mark.getBoundingClientRect().top - within.getBoundingClientRect().top + within.scrollTop;

  const go = (to: number) => {
    const all = marks();
    const within = scroller.current;
    if (!within || all.length === 0) return;
    const index = (to + all.length) % all.length;
    all.forEach((mark, n) => mark.toggleAttribute('data-current', n === index));
    const mark = all[index];
    // A third of the way down, so what leads up to the match can be read too.
    if (mark) within.scrollTo({ top: place(mark, within) - within.clientHeight / 3 });
    setAt(index);
  };
  const measure = () => {
    const within = scroller.current;
    if (within) setTops(marks().map((mark) => place(mark, within) / within.scrollHeight));
  };
  const onChange = useEffectEvent(() => {
    measure();
    go(0);
  });
  const onResize = useEffectEvent(measure);

  useEffect(() => {
    // After the marks are drawn: the first match is brought into view.
    const frame = requestAnimationFrame(onChange);
    return () => {
      cancelAnimationFrame(frame);
    };
  }, [key, scroller, text]);
  useEffect(() => {
    // An image arriving, or the window changing size, moves every match.
    const watcher = new ResizeObserver(onResize);
    if (scroller.current) watcher.observe(scroller.current);
    if (text.current) watcher.observe(text.current);
    return () => {
      watcher.disconnect();
    };
  }, [key, scroller, text]);

  return { count: tops.length, tops, at, go };
}

/** The open item: a question field, its text and replies, and where to go next. Keyed by item. */
function Thread({
  id,
  unread,
  now,
  q,
  cited,
  pane,
  screen,
  onOpen,
}: {
  id: number;
  /** As its row says, which knows first; an item in no list says it itself. */
  unread?: boolean;
  now: number;
  q: string;
  /** Words the item was opened at: they are marked and brought into view, as a match is. */
  cited?: Cited;
  pane: Pane;
  /** The screen's name, which is its heading while the list is put away. */
  screen: string;
  /** Opens another of the places its story is in. */
  onOpen: (id: number) => void;
}) {
  const item = useItem(id, q);
  const worth = useWorth(item.data && { item_id: id });
  const facts = useFacts(item.data && id);
  const scroller = useRef<HTMLDivElement>(null);
  const text = useRef<HTMLDivElement>(null);
  // A long item is opened where it was left, unless it is opened at words a search or a
  // citation points at.
  const read = useProgress(scroller, item.data, !q && !cited);
  // Counted again whenever the text or what was searched for changes.
  const matches = useFoundMarks(
    scroller,
    text,
    // And whenever a reply is folded or unfolded: its matches go and come with it.
    `${String(id)} ${JSON.stringify(item.data?.found)} ${cited?.quote ?? ''} ${
      item.data?.comments.map((c) => (c.folded ? 1 : 0)).join('') ?? ''
    }`,
  );
  // What to mark in the text and in each reply: highlights, and what the search matched.
  const marks = useMemo(() => {
    const opened = item.data;
    if (!opened) return [];
    const parts = [opened.blocks, ...opened.comments.map((comment) => comment.blocks)];
    return withWorth(marksFor(parts, opened.highlights, opened.found, cited, facts.data), worth);
    // The words cited are compared, not the object, which is made anew each time.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [item.data, cited?.quote, cited?.reply, worth.data, worth.on, facts.data]);
  // Drawings are on the item's own pictures. Expanded, the pane has a margin for the notes.
  const drawings = useMemo(
    () => item.data?.highlights.filter((h) => h.kind === 'picture') ?? [],
    [item.data],
  );
  const beside = pane.filled && hasNotes(marks, drawings);
  const change = useChangeItem();
  const fold = useFoldReply();
  const tag = useTagItem();
  const ai = useAiTools();
  // The card that sets the text, closed until asked for.
  const [setting, setSetting] = useState(false);
  const [muting, setMuting] = useState(false);
  // The item's headings to move by, if it has enough of them.
  const contents = useContents(item.data?.contents ?? [], scroller);
  // How each reply is drawn. One a search matched in, or a citation points at, is never hidden.
  const folds = useMemo(() => {
    const replies = item.data?.comments ?? [];
    const open = replies.flatMap((_, n) => (marks[n + 1]?.some((u) => u.found.length) ? [n] : []));
    return foldsOf(replies, new Set(open));
  }, [item.data, marks]);
  const lines = useMemo(() => linesOf(item.data?.comments ?? []), [item.data]);
  // The reply whose line is under the pointer, or has the keyboard: it is lit all the way down.
  const [hot, setHot] = useState<number | null>(null);
  const frame = cx(
    'relative flex min-h-0 min-w-0 flex-col gap-16 border-l border-line bg-panel p-16',
    // Expanded, the text keeps a line length that is easy to read, in the middle.
    pane.filled &&
      (beside ? 'px-[max(40px,calc((100%-88ch-284px)/2))]' : 'px-[max(40px,calc((100%-88ch)/2))]'),
  );

  // Expanded, the list and its heading are put away, so this is the page's main part, and it
  // says which screen it is to those who cannot see that.
  const Frame = pane.filled ? 'main' : 'aside';
  const heading = pane.filled && <h1 className="sr-only">{screen}</h1>;

  if (!item.data) {
    return (
      <Frame aria-label="Thread" className={frame}>
        {heading}
        <PaneEdge pane={pane} />
        {item.isError ? (
          <ErrorState what="this item" onRetry={() => void item.refetch()} />
        ) : (
          <LoadingRows what="this item" rows={4} />
        )}
      </Frame>
    );
  }
  const it = item.data;
  const isArticle = TEXTS.includes(it.source);
  // A Hacker News discussion: whether its comments are worth reading is asked beside them.
  const discussed = it.source === 'HN' && it.comments.length > 0;
  // The pages shown in cards under the text, and whether a block is only a link to one.
  const shownBelow = it.pages.map((page) => page.href);
  const onlyALink = (block: (typeof it.blocks)[number]) =>
    block.type === 'paragraph' && onlyLinksTo(block.spans, shownBelow);

  return (
    <Frame aria-label="Thread" className={frame}>
      {heading}
      <PaneEdge pane={pane} />
      {read !== null && <ProgressLine place={read} className="absolute inset-x-0 top-0" />}
      {/* In a narrow pane the source and age have a line of their own above the buttons;
          with room, they share one. */}
      <div className="@container">
        <div className="flex flex-wrap items-center gap-8 text-meta text-mute">
          <span className="flex min-w-0 basis-full items-center gap-8 @md:flex-1 @md:basis-0">
            <SourceTag src={it.source} icon={it.icon} inheritSize />
            <span className="min-w-0 truncate">
              {it.origin} · {age(it.published_at, now)}
              {/* How long it is, and once begun, how much is left. A video says its own length. */}
              {it.media !== 'Video' && ` · ${lengthOf(it)}`}
              {read !== null && <LeftNow place={read} item={it} />}
            </span>
          </span>
          <Button
            aria-pressed={it.saved_at !== null}
            aria-keyshortcuts="s"
            onClick={() => {
              change.mutate({ id, saved: !it.saved_at });
            }}
          >
            {it.saved_at ? 'Saved' : 'Save'}
            <Kbd aria-hidden="true">S</Kbd>
          </Button>
          <Button
            aria-pressed={it.later_at !== null}
            aria-keyshortcuts="l"
            onClick={() => {
              change.mutate({ id, later: !it.later_at });
            }}
          >
            {it.later_at ? 'In Read later' : 'Read later'}
            <Kbd aria-hidden="true">L</Kbd>
          </Button>
          {it.url ? <OpenOriginal url={it.url} /> : null}
          {!(unread ?? it.unread) && (
            <Button
              aria-keyshortcuts="u"
              onClick={() => {
                change.mutate({ id, read: false });
              }}
            >
              Mark as unread
              <Kbd aria-hidden="true">U</Kbd>
            </Button>
          )}
          <MuteButton item={it} shown={muting} show={setMuting} />
          <AiToolsButton ai={ai} />
          <TextSettingsButton
            shown={setting}
            toggle={() => {
              setSetting((shown) => !shown);
            }}
          />
          <ContentsButton contents={contents} />
          <PaneFill pane={pane} />
        </div>
      </div>
      <h2 className="text-title leading-title font-semibold text-pretty">{it.title}</h2>
      <Tags
        tags={it.tags}
        onChange={(tags) => {
          tag.mutate({ id: it.id, tags });
        }}
      />

      {ai.shown && (
        <AskCard
          what={isArticle ? 'article' : 'thread'}
          item={it.id}
          worth={discussed ? null : worth}
        />
      )}
      {muting && <MuteCard key={it.id} item={it} show={setMuting} />}
      {setting && <TextSettings />}
      <ContentsCard contents={contents} />

      {matches.count > 0 && (
        <div className="flex items-center gap-8 text-meta text-mute">
          <span role="status">
            Match {matches.at + 1} of {matches.count}
          </span>
          <Button
            className="ml-auto"
            aria-label="Previous match"
            onClick={() => {
              matches.go(matches.at - 1);
            }}
          >
            ↑
          </Button>
          <Button
            aria-label="Next match"
            onClick={() => {
              matches.go(matches.at + 1);
            }}
          >
            ↓
          </Button>
        </div>
      )}

      <div className="relative flex min-h-0 flex-1 flex-col">
        {/* As far as the pane's edge, for what is drawn beside the text. */}
        <div
          ref={scroller}
          className={cx(
            'min-h-0 flex-1 overflow-y-auto',
            pane.filled ? '-ml-40 pl-40' : '-ml-14 pl-14',
          )}
        >
          <AlsoIn also={it.also} onOpen={onOpen} />
          <div className="pb-16 empty:hidden">{!discussed && <WorthCard worth={worth} />}</div>
          <div className="flex gap-24" data-notes={beside || undefined}>
            <div ref={text} className="@container flex min-w-0 flex-1 flex-col">
              {/* An article is read here, in the reading size the RSS screen uses. */}
              {/* A post that is nothing but a link to a page shown below has no text to draw. */}
              {it.described === 0 && it.blocks.some((block) => !onlyALink(block)) && (
                <Blocks
                  blocks={it.blocks}
                  where={{ item: it.id, reply: null }}
                  marks={marks[0]}
                  drawings={drawings}
                  links={it.links}
                  without={shownBelow}
                  className="pb-16"
                />
              )}
              {/* A video with a long description: the player, the description folded to a few
                lines, then whatever follows it, which is the transcript. */}
              {it.described > 0 && (
                <div className="flex flex-col gap-16 pb-16">
                  <Blocks
                    blocks={it.blocks.slice(0, 1)}
                    where={{ item: it.id, reply: null }}
                    marks={marks[0]}
                    drawings={drawings}
                  />
                  <Described
                    key={it.id}
                    open={marks[0]
                      ?.slice(0, unitsOf(it.blocks.slice(0, 1 + it.described)).length)
                      .some((unit) => unit.marked.length + unit.found.length > 0)}
                  >
                    <Blocks
                      blocks={it.blocks.slice(1, 1 + it.described)}
                      where={{ item: it.id, reply: null }}
                      marks={marks[0]}
                      drawings={drawings}
                      links={it.links}
                    />
                  </Described>
                  <Blocks
                    blocks={it.blocks.slice(1 + it.described)}
                    from={unitsOf(it.blocks.slice(0, 1 + it.described)).length}
                    where={{ item: it.id, reply: null }}
                    marks={marks[0]}
                    drawings={drawings}
                    links={it.links}
                  />
                </div>
              )}
              {it.transcript && it.transcript !== 'kept' && (
                <GetTranscript id={it.id} state={it.transcript} why={it.transcript_why} />
              )}
              <LinkedPages pages={it.pages} pending={it.pages_pending} />
              {discussed && (
                <div className="mb-16 flex flex-col gap-8">
                  <WorthButton worth={worth} of="discussion">
                    Are the comments worth reading?
                  </WorthButton>
                  <WorthCard worth={worth} label="Are the comments worth reading" />
                </div>
              )}
              {isArticle && it.blocks.length > 0 && it.comments.length === 0 && (
                <Ending item={it} />
              )}
              {it.comments.map((c, n) => {
                const drawn = folds[n];
                if (!drawn || drawn.hidden) return null;
                return (
                  <div key={n} className="flex">
                    {/* The thread lines: each is the fold control of the reply it runs down
                      from, here and beside every reply under that one. */}
                    {lines[n]?.map((owner, level) => {
                      const own = owner === n;
                      const lit = hot === owner;
                      const over = {
                        onPointerEnter: () => {
                          setHot(owner);
                        },
                        onPointerLeave: () => {
                          setHot(null);
                        },
                      };
                      const look = cx(
                        'relative shrink-0 cursor-pointer outline-none before:absolute before:inset-y-0 before:left-0',
                        lit ? 'before:w-2 before:bg-accent' : 'before:w-px before:bg-line',
                      );
                      return own ? (
                        <button
                          key={level}
                          type="button"
                          aria-expanded={!drawn.folded}
                          aria-label={`${drawn.folded ? 'Unfold' : 'Fold'} reply by ${c.who}`}
                          // Folded, a plus stands where the line was.
                          className={cx(
                            look,
                            'w-11 text-left text-code',
                            drawn.folded && 'before:hidden',
                            lit ? 'text-accent' : 'text-mute',
                          )}
                          onClick={() => {
                            fold.mutate({ id: it.id, reply: n, folded: !drawn.folded });
                          }}
                          // By keyboard the line is lit as it is under the pointer.
                          onFocus={(e) => {
                            if (e.currentTarget.matches(':focus-visible')) setHot(n);
                          }}
                          onBlur={() => {
                            setHot(null);
                          }}
                          {...over}
                        >
                          {drawn.folded && '+'}
                        </button>
                      ) : (
                        // For the pointer: the keyboard has each reply's own line.
                        <button
                          key={level}
                          type="button"
                          tabIndex={-1}
                          aria-hidden="true"
                          className={cx(look, 'w-16')}
                          onClick={() => {
                            fold.mutate({ id: it.id, reply: owner, folded: true });
                          }}
                          {...over}
                        />
                      );
                    })}
                    <div className="min-w-0 flex-1 border-b border-b-rule py-dn-4">
                      {/* The whole line folds, as on an iPhone: the thread's line is a thin one to
                        hit. The keyboard has that one, which is named. */}
                      {/* eslint-disable-next-line jsx-a11y/click-events-have-key-events, jsx-a11y/no-static-element-interactions */}
                      <div
                        className="-my-4 flex cursor-pointer items-baseline gap-8 py-4"
                        onClick={() => {
                          // Words of it may be chosen without folding it.
                          if (getSelection()?.isCollapsed === false) return;
                          fold.mutate({ id: it.id, reply: n, folded: !drawn.folded });
                        }}
                        onPointerEnter={() => {
                          setHot(n);
                        }}
                        onPointerLeave={() => {
                          setHot(null);
                        }}
                      >
                        <span className="font-semibold text-a2">{c.who}</span>
                        {/* Folded, a reply is this one line; the replies under it go with it. */}
                        <span className="text-code text-mute">
                          {c.meta}
                          {drawn.folded && ` · ${String(drawn.hides)} hidden`}
                        </span>
                      </div>
                      {!drawn.folded && (
                        <Blocks
                          compact
                          blocks={c.blocks}
                          where={{ item: it.id, reply: n }}
                          marks={marks[n + 1]}
                          links={it.links}
                        />
                      )}
                    </div>
                  </div>
                );
              })}
              {/* A feed article has no replies to wait for, so it does not say "none yet". */}
              {it.comments.length === 0 && !isArticle && (
                <EmptyState compact>
                  {it.source === 'YT'
                    ? EMPTY.youtubeComments
                    : it.source === 'X'
                      ? X_REPLIES
                      : EMPTY.replies}
                </EmptyState>
              )}
            </div>
            {beside && <MarginNotes marks={marks} pictures={drawings} />}
          </div>
        </div>
        {/* Where the matches are, down the edge of the text. For the pointer: the keyboard has
            the two buttons above. It sits in the pane's own margin, so the text does not move. */}
        {matches.count > 0 && (
          <div aria-hidden="true" className="absolute inset-y-0 -right-12 w-8">
            {matches.tops.map((top, n) => (
              <button
                key={n}
                type="button"
                tabIndex={-1}
                style={{ '--at': top } as CSSProperties}
                className="found-tick absolute h-3 w-8 cursor-pointer rounded-pill bg-a2"
                onClick={() => {
                  matches.go(n);
                }}
              />
            ))}
          </div>
        )}
      </div>

      {(it.source === 'WEB' || it.source === 'NL') && (
        <div className="flex items-center gap-8">
          <RemovePage id={it.id} email={it.source === 'NL'} />
        </div>
      )}
    </Frame>
  );
}
