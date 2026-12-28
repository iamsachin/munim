import { useQuery } from '@tanstack/react-query';
import { useMemo, useState, type ReactNode } from 'react';
import { Link } from 'react-router';
import { api, type Book, type Digests, type Item } from '../api/client';
import { ScreenHeader } from '../shell/ScreenHeader';
import { AiBadge, SectionLabel, StatusDot } from '../ui/atoms';
import { Button } from '../ui/Button';
import { AiSheet, Card } from '../ui/Card';
import { EmptyState, ErrorState, LoadingRows } from '../ui/States';
import { BookDetails } from './BookForms';
import { useBooks, useBookSitting } from './bookQueries';
import { EMPTY, lastChecked } from './copy';
import { Cover } from './Cover';
import { Left as LeftOf, useBegun } from './Going';
import { highlightPlace, itemPlace } from './links';
import { Quoted } from './Pencil';
import { Picture } from './Picture';
import { Left, started } from './progress';
import {
  age,
  useChangeItem,
  useCounts,
  useDigests,
  useItems,
  useTodaysHighlights,
  useWatches,
} from './queries';
import { choices, timeOf } from './sitting';
import { Stretch } from './Stretch';
import { useSitting } from './useSitting';
import { YourReading } from './YourReading';

const DAY_MS = 24 * 60 * 60 * 1000;
const DATE = new Intl.DateTimeFormat('en-GB', { weekday: 'long', day: 'numeric', month: 'long' });

const replied = (n: number) =>
  n > 0 && `${n.toLocaleString('en-US')} ${n === 1 ? 'reply' : 'replies'}`;

/** A part of the day: what it is, the way to all of it, and what is in it. */
function Part({
  label,
  to,
  all,
  children,
}: {
  label: string;
  to: string;
  all: string;
  children: ReactNode;
}) {
  return (
    <section aria-label={label} className="flex min-w-0 flex-col gap-8">
      <div className="flex items-center justify-between gap-16">
        <h2 className="text-read font-semibold">{label}</h2>
        <All to={to}>{all}</All>
      </div>
      {children}
    </section>
  );
}

const All = ({ to, children }: { to: string; children: ReactNode }) => (
  <Link
    to={to}
    className="flex min-h-28 items-center text-note whitespace-nowrap text-mute underline underline-offset-4 hover:text-ink"
  >
    {children}
  </Link>
);

/** Something new, by its picture. */
function Tile({ item }: { item: Item }) {
  const change = useChangeItem();
  return (
    <div className="flex min-w-0 flex-col items-start gap-8">
      <Link to={itemPlace(item.id)} className="group flex w-full flex-col gap-8 text-ink">
        <Picture
          src={item.picture}
          source={item.source}
          icon={item.icon}
          className="aspect-video w-full rounded-14"
        >
          <span className="absolute right-8 bottom-8 rounded-pill bg-scrim px-8 py-2 text-sm">
            {timeOf(item)}
          </span>
        </Picture>
        <span className="line-clamp-2 text-read leading-title font-semibold text-pretty group-hover:underline">
          {item.title}
        </span>
        <span className="truncate text-sm text-mute">
          {[item.origin, replied(item.replies)].filter(Boolean).join(' · ')}
        </span>
      </Link>
      <Button
        aria-label={`${item.later_at ? 'In Read later' : 'Read later'}: ${item.title}`}
        aria-pressed={item.later_at !== null}
        onClick={() => {
          change.mutate({ id: item.id, later: !item.later_at });
        }}
      >
        {item.later_at ? 'In Read later' : 'Read later'}
      </Button>
    </div>
  );
}

/** The morning's digest, and the first of the items it says it drew on. */
function DigestToday({
  digests,
  today,
  onRetry,
}: {
  digests: { data?: Digests | undefined; isPending: boolean; isError: boolean };
  today: string;
  onRetry: () => void;
}) {
  const daily = digests.data?.daily;
  // The items the digest says it drew on, each once.
  const picks = (daily?.sections ?? [])
    .flatMap((section) => section.cites)
    .filter(
      (cite, i, all) =>
        cite.item_id !== null && all.findIndex((c) => c.item_id === cite.item_id) === i,
    )
    .slice(0, 4);
  const head = (
    <>
      <h2 className="text-read font-semibold">
        {/* Said as this morning's only if it is today's. */}
        {daily && daily.day !== today ? 'The last digest' : "This morning's digest"}
      </h2>
      <span className="ml-auto">
        <All to="/digest">Open digest</All>
      </span>
    </>
  );
  if (daily?.lead) {
    return (
      <AiSheet
        under={
          picks.length > 0 && (
            <>
              <SectionLabel as="h3">Drawn from</SectionLabel>
              <div className="grid grid-cols-4 gap-8">
                {picks.map((cite) => (
                  <Link
                    key={cite.item_id}
                    to={itemPlace(cite.item_id ?? 0)}
                    title={cite.title}
                    className="group flex min-w-0 flex-col gap-4 text-ink"
                  >
                    <Picture
                      src={cite.thumb}
                      source={cite.source}
                      icon={cite.site_icon ?? cite.icon}
                      className="aspect-video rounded-8"
                    />
                    <span className="line-clamp-2 text-sm group-hover:underline">{cite.title}</span>
                  </Link>
                ))}
              </div>
            </>
          )
        }
      >
        <div className="flex items-center gap-8">
          <AiBadge />
          {head}
        </div>
        <div className="max-w-[60ch] text-prose leading-prose text-pretty">{daily.lead}</div>
      </AiSheet>
    );
  }
  return (
    <Card className="gap-8">
      <div className="flex items-center gap-8">{head}</div>
      {digests.isPending && <LoadingRows what="the digest" rows={2} />}
      {digests.isError && <ErrorState what="the digest" onRetry={onRetry} />}
      {digests.data && (
        <div className="text-prose leading-prose text-pretty">
          {daily
            ? daily.problem
            : digests.data.on
              ? EMPTY.digest
              : 'Digest is off. Switch it on under Digest.'}
        </div>
      )}
    </Card>
  );
}

/** What waits in Read later and is not in the sitting already. */
function Waiting({ items, queued }: { items: readonly Item[]; queued: number }) {
  if (items.length === 0) {
    return (
      <EmptyState compact>{queued ? 'All of it is in your sitting.' : EMPTY.later}</EmptyState>
    );
  }
  return items.slice(0, 4).map((item) => (
    <Link
      key={item.id}
      to={itemPlace(item.id)}
      className="group grid grid-cols-[112px_minmax(0,1fr)] items-center gap-16 text-ink"
    >
      <Picture
        src={item.picture}
        source={item.source}
        icon={item.icon}
        className="aspect-video rounded-14"
      />
      <span className="flex min-w-0 flex-col gap-4">
        <span className="line-clamp-2 font-semibold text-pretty group-hover:underline">
          {item.title}
        </span>
        {started(item) ? (
          <Left item={item} />
        ) : (
          <span className="truncate text-sm text-mute">
            {timeOf(item)} · {item.origin}
          </span>
        )}
      </span>
    </Link>
  ));
}

/** The day's three highlights, one at a time. */
function OneHighlight({
  all,
}: {
  all: NonNullable<ReturnType<typeof useTodaysHighlights>['data']>;
}) {
  const [at, setAt] = useState(0);
  const h = all[at % all.length];
  if (!h) return <EmptyState compact>{EMPTY.highlights}</EmptyState>;
  const said = (
    <>
      <span className="text-title leading-read text-pretty">
        <Quoted h={h} />
      </span>
      <span className="flex items-center gap-8 text-sm">
        {!h.source && typeof h.book_id !== 'number' && <AiBadge />}
        {[h.title, h.origin].filter(Boolean).join(' · ')}
      </span>
    </>
  );
  // An answer's highlight has no place to open.
  const to = highlightPlace(h);
  const look = 'flex min-h-160 flex-col justify-between gap-16 rounded-20 bg-panel p-16 text-ink';
  return (
    <>
      {to === null ? (
        <div className={look}>{said}</div>
      ) : (
        <Link to={to} className={`${look} hover:bg-card`}>
          {said}
        </Link>
      )}
      {all.length > 1 && (
        <div className="flex items-center justify-between gap-8">
          <span className="text-note text-mute">
            {(at % all.length) + 1} of {all.length} for today
          </span>
          <Button
            onClick={() => {
              setAt(at + 1);
            }}
          >
            Next highlight
          </Button>
        </div>
      )}
    </>
  );
}

/**
 * Where a day starts: how long the owner has and what fits in it, then what is new, the
 * morning's digest, and what they keep (owner's choice, 2026-12-27).
 */
export function Today() {
  const highlights = useTodaysHighlights();
  const digests = useDigests();
  const items = useItems();
  const counts = useCounts();
  const later = useItems({ show: 'later' });
  const begun = useItems({ show: 'started', limit: 4 });
  const [now] = useState(() => Date.now());
  // The owner's own date, as a digest's day is written: 2026-11-15.
  const today = new Date(now).toLocaleDateString('en-CA');

  // "New since yesterday": what was published in the last day.
  const fresh = useMemo(
    () => (items.data ?? []).filter((item) => now - Date.parse(item.published_at) < DAY_MS),
    [items.data, now],
  );
  const shelf = useBooks();
  const going = useBegun(4);
  const offer = useBookSitting();
  const lists = [items, later, begun];
  // The books are waited for, but the sitting does without them if they cannot be had.
  const ready = lists.every((list) => list.isSuccess) && !shelf.isPending && !offer.isPending;
  const from = useMemo(
    () =>
      ready
        ? choices({ begun: (begun.data ?? []).filter(started), fresh, later: later.data ?? [] })
        : null,
    [ready, begun.data, fresh, later.data],
  );
  const sat = useSitting(from, offer.data ?? null, today);
  const sitting = new Set(sat?.items.map((item) => item.id));
  const books = shelf.data ?? [];
  const nothing = sat !== null && sat.items.length === 0 && !sat.more && !sat.book;
  // What came by mail in the last day and was not begun yet.
  const mailed = books
    .filter((b) => b.mailed && b.shelf === 'want' && now - Date.parse(b.added_at) < DAY_MS)
    .slice(0, 3);
  const [shown, setShown] = useState<Book | null>(null);
  const others = fresh
    // What was queued before this page was opened stands in its own list below; what is queued
    // from here keeps its place.
    .filter(
      (item) =>
        item.unread && !sitting.has(item.id) && !(item.later_at && Date.parse(item.later_at) < now),
    )
    .sort((a, b) => b.replies - a.replies || Number(!!b.picture) - Number(!!a.picture))
    .slice(0, 3 - mailed.length);

  const watching = useWatches();
  const watches = (watching.data?.watches ?? []).filter((w) => w.on && w.week > 0).slice(0, 4);
  // When a source was last checked, and whether the last look at any of them went wrong.
  const log = useQuery({ queryKey: ['activity', 'all'], queryFn: () => api.activity('all') });
  const checked = lastChecked(log.data ?? []);

  return (
    <main className="flex min-h-0 flex-1 flex-col overflow-y-auto">
      <ScreenHeader title="Today">
        <span className="text-meta text-mute">{DATE.format(now)}</span>
        {checked && (
          <Link
            to="/activity"
            className="ml-auto flex items-center gap-8 text-meta text-mute hover:text-ink"
          >
            <StatusDot tone={checked.problems ? 'a3' : 'ok'} />
            Last checked {age(checked.at, now)} ago
            {checked.problems > 0 &&
              ` · ${String(checked.problems)} ${checked.problems === 1 ? 'source has' : 'sources have'} a problem`}
          </Link>
        )}
      </ScreenHeader>
      <div className="flex max-w-1600 flex-col gap-24 px-16 py-24">
        <div className="flex flex-col gap-16">
          <h2 className="text-headline leading-headline font-semibold">How long have you got?</h2>
          {!sat &&
            (lists.some((list) => list.isError) ? (
              <ErrorState
                what="what to read"
                onRetry={() => {
                  for (const list of lists) if (list.isError) void list.refetch();
                }}
              />
            ) : (
              <LoadingRows what="what to read" rows={5} />
            ))}
          {sat && !nothing && <Stretch sat={sat} books={books} />}
          {nothing && (
            <div className="grid h-220 place-items-center rounded-20 bg-panel p-24 text-center">
              <EmptyState compact>
                {/* A new install has nothing at all yet, and says where things come from. */}
                {counts.data?.stream === 0 ? (
                  <>
                    Nothing here yet. Switch on a source under{' '}
                    <Link to="/connections" className="text-accent underline underline-offset-2">
                      Connections
                    </Link>
                    , or add a feed under{' '}
                    <Link to="/rss" className="text-accent underline underline-offset-2">
                      RSS
                    </Link>
                    .
                  </>
                ) : (
                  'Nothing is waiting. New items show up here as they come in.'
                )}
              </EmptyState>
            </div>
          )}
        </div>

        {going.list.length > 0 && (
          <div className="border-t border-line pt-24">
            <Part label="Continue reading" to="/continue" all="See all">
              <div className="grid grid-cols-4 gap-16">
                {going.list.map((one) => (
                  <Link
                    key={one.key}
                    to={one.to}
                    className="group flex min-w-0 flex-col justify-between gap-16 rounded-6 border border-line bg-panel p-16 text-ink"
                  >
                    <span className="line-clamp-2 font-semibold text-pretty group-hover:underline">
                      {one.title}
                    </span>
                    <LeftOf of={one} />
                  </Link>
                ))}
              </div>
            </Part>
          </div>
        )}

        <div className="grid grid-cols-[minmax(0,7fr)_minmax(0,5fr)] items-start gap-24 border-t border-line pt-24">
          <Part label="New since yesterday" to="/stream" all="Open Stream">
            {items.isPending && <LoadingRows what="new items" rows={3} />}
            {items.isError && <ErrorState what="new items" onRetry={() => void items.refetch()} />}
            {items.isSuccess && others.length + mailed.length === 0 && (
              <EmptyState compact>
                {fresh.some((item) => sitting.has(item.id))
                  ? 'All of it is in your sitting, or read.'
                  : EMPTY.newItems}
              </EmptyState>
            )}
            <div className="grid grid-cols-3 gap-16">
              {mailed.map((book) => (
                <button
                  key={book.id}
                  type="button"
                  title="Details of this book"
                  onClick={() => {
                    setShown(book);
                  }}
                  className="group flex min-w-0 cursor-pointer flex-col gap-8 text-left"
                >
                  <span className="grid aspect-video w-full place-items-center overflow-hidden rounded-14 bg-panel">
                    {/* Too small for the words of a drawn one, which are under it. */}
                    <Cover
                      book={{ ...book, title: '', author: '' }}
                      className="h-108 shadow-none!"
                    />
                  </span>
                  <span className="line-clamp-2 text-read leading-title font-semibold text-pretty group-hover:underline">
                    {book.title}
                  </span>
                  <span className="truncate text-sm text-mute">
                    {[book.author, 'by mail'].filter(Boolean).join(' · ')}
                  </span>
                </button>
              ))}
              {others.map((item) => (
                <Tile key={item.id} item={item} />
              ))}
            </div>
          </Part>
          <DigestToday digests={digests} today={today} onRetry={() => void digests.refetch()} />
        </div>

        <YourReading />

        <div className="grid grid-cols-3 items-start gap-24 border-t border-line pt-24">
          <Part label="Also in Read later" to="/later" all="Open Read later">
            {later.isPending && <LoadingRows what="the queue" rows={3} />}
            {later.isError && <ErrorState what="the queue" onRetry={() => void later.refetch()} />}
            {later.data && (
              <Waiting
                items={later.data.filter((item) => !sitting.has(item.id))}
                queued={later.data.length}
              />
            )}
          </Part>

          <Part label="Watches" to="/watches" all="All watches">
            {watching.isPending && <LoadingRows what="watches" rows={2} />}
            {watching.isError && (
              <ErrorState what="the watches" onRetry={() => void watching.refetch()} />
            )}
            {watching.isSuccess && watches.length === 0 && (
              <EmptyState compact>{EMPTY.matches}</EmptyState>
            )}
            {watches.map((w) => {
              // Its newest match, to open from here. A topic's is a model's judgement.
              const match = (watching.data?.matches ?? []).find((m) => m.watch === w.name);
              return (
                <div key={w.id} className="grid grid-cols-[40px_minmax(0,1fr)] items-center gap-16">
                  <span
                    aria-hidden="true"
                    className="text-right text-headline font-semibold text-accent"
                  >
                    {w.week}
                  </span>
                  <span className="flex min-w-0 flex-col">
                    <Link
                      to={`/watches/${String(w.id)}`}
                      className="flex min-h-28 items-center gap-4 text-ink hover:underline"
                    >
                      <span className="truncate font-semibold">{w.name}</span>
                      <span className="whitespace-nowrap text-mute">
                        <span className="sr-only">{w.week} </span>new this week
                      </span>
                    </Link>
                    {match && (
                      <Link
                        to={itemPlace(match.item_id)}
                        className="flex min-h-28 items-center gap-8 text-note text-mute hover:text-ink"
                      >
                        {match.judged && <AiBadge />}
                        <span className="truncate">{match.title}</span>
                        {w.last && <span className="ml-auto">{age(w.last, now)}</span>}
                      </Link>
                    )}
                  </span>
                </div>
              );
            })}
          </Part>

          <Part label="From your highlights" to="/highlights" all="All highlights">
            {highlights.isPending && <LoadingRows what="highlights" rows={2} />}
            {highlights.isError && (
              <ErrorState what="the highlights" onRetry={() => void highlights.refetch()} />
            )}
            {highlights.data && <OneHighlight all={highlights.data} />}
          </Part>
        </div>
      </div>
      {shown && (
        <BookDetails
          id={shown.id}
          title={shown.title}
          onClose={() => {
            setShown(null);
          }}
        />
      )}
    </main>
  );
}
