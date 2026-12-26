import { useQuery } from '@tanstack/react-query';
import { useState, type ReactNode } from 'react';
import { Link } from 'react-router';
import { api, type Item } from '../api/client';
import { ScreenHeader } from '../shell/ScreenHeader';
import {
  AiBadge,
  Highlight,
  SectionLabel,
  SourceTag,
  SOURCES,
  StatusDot,
  type Source,
} from '../ui/atoms';
import { Button, buttonClass } from '../ui/Button';
import { AiSheet, Card } from '../ui/Card';
import { Cited } from './Cited';
import { EmptyState, ErrorState, LoadingRows } from '../ui/States';
import { EMPTY, lastChecked } from './copy';
import { itemPlace } from './links';
import { Left, started } from './progress';
import {
  age,
  useChangeItem,
  useCounts,
  useDigests,
  useTodaysHighlights,
  useItems,
  useWatches,
} from './queries';

const SOURCE_ORDER: Source[] = ['X', 'HN', 'YT', 'RSS', 'WEB', 'NL'];
const DAY_MS = 24 * 60 * 60 * 1000;
const DATE = new Intl.DateTimeFormat('en-GB', { weekday: 'long', day: 'numeric', month: 'long' });

function Section({
  label,
  to,
  action,
  children,
}: {
  label: string;
  to?: string;
  action?: string;
  children: ReactNode;
}) {
  return (
    <Card className="gap-4">
      <div className="flex items-center justify-between pb-4">
        <SectionLabel as="h2">{label}</SectionLabel>
        {to && (
          <Link to={to} className={buttonClass()}>
            {action}
          </Link>
        )}
      </div>
      {children}
    </Card>
  );
}

/** A new video by its still, which opens it. Its title and who posted it are under it. */
function Video({ item }: { item: Item }) {
  const [noStill, setNoStill] = useState(false);
  return (
    <Link to={itemPlace(item.id)} className="group flex min-w-0 flex-col gap-4 text-ink">
      <span className="stripes relative block aspect-video overflow-hidden rounded-6 border border-line group-hover:border-accent">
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
      </span>
      <span className="line-clamp-2 text-note text-pretty">{item.title}</span>
      <span className="truncate text-code text-mute">{item.origin}</span>
    </Link>
  );
}

/**
 * Keeping an item from its row, without opening it. The buttons lie over the row's right end
 * while it is pointed at or one of them has the keyboard, and take no room otherwise.
 */
function Keep({ item }: { item: Item }) {
  const change = useChangeItem();
  return (
    <span className="pointer-events-none absolute inset-y-0 right-0 flex items-center gap-4 rounded-5 bg-card pr-4 pl-8 opacity-0 group-focus-within:pointer-events-auto group-focus-within:opacity-100 group-hover:pointer-events-auto group-hover:opacity-100">
      <Button
        aria-label={`${item.saved_at ? 'Saved' : 'Save'}: ${item.title}`}
        aria-pressed={item.saved_at !== null}
        onClick={() => {
          change.mutate({ id: item.id, saved: !item.saved_at });
        }}
      >
        {item.saved_at ? 'Saved' : 'Save'}
      </Button>
      <Button
        aria-label={`${item.later_at ? 'In Read later' : 'Read later'}: ${item.title}`}
        aria-pressed={item.later_at !== null}
        onClick={() => {
          change.mutate({ id: item.id, later: !item.later_at });
        }}
      >
        {item.later_at ? 'In Read later' : 'Read later'}
      </Button>
    </span>
  );
}

export function Today() {
  const highlights = useTodaysHighlights();
  const digests = useDigests();
  const daily = digests.data?.daily;
  const items = useItems();
  const counts = useCounts();
  const later = useItems({ show: 'later' });
  const begun = useItems({ show: 'started', limit: 4 });
  const [now] = useState(() => Date.now());
  // The owner's own date, as a digest's day is written: 2026-11-15.
  const today = new Date(now).toLocaleDateString('en-CA');

  // "New since yesterday": what was published in the last day, grouped by where it came from.
  const fresh = (items.data ?? []).filter((item) => now - Date.parse(item.published_at) < DAY_MS);
  // How many of each is the server's count: a busy day has more than the list holds.
  const bySource = SOURCE_ORDER.map((source) => ({
    source,
    count: counts.data?.fresh[source] ?? 0,
  })).filter((group) => group.count > 0);
  // What to open first: the most discussed of them, and where nobody replied, the newest.
  // Videos are shown by their stills, below.
  const newest = (a: Item, b: Item) => Date.parse(b.published_at) - Date.parse(a.published_at);
  const top = fresh
    .filter((item) => item.media !== 'Video')
    .sort((a, b) => b.replies - a.replies || newest(a, b))
    .slice(0, 8);
  const videos = fresh.filter((item) => item.media === 'Video').slice(0, 5);
  // The items the digest says it drew on, each once.
  const picks = (daily?.sections ?? [])
    .flatMap((section) => section.cites)
    .filter(
      (cite, i, all) =>
        cite.item_id !== null && all.findIndex((c) => c.item_id === cite.item_id) === i,
    )
    .slice(0, 4);
  const watching = useWatches();
  const watches = (watching.data?.watches ?? []).filter((w) => w.on && w.week > 0).slice(0, 4);
  // When a source was last checked, and whether the last look at any of them went wrong.
  const log = useQuery({ queryKey: ['activity', 'all'], queryFn: () => api.activity('all') });
  const checked = lastChecked(log.data ?? []);

  const digestHead = (
    <>
      <h2 className="font-semibold">
        {/* Said as this morning's only if it is today's. */}
        {daily && daily.day !== today ? 'The last digest' : "This morning's digest"}
      </h2>
      <Link to="/digest" className={`${buttonClass()} ml-auto`}>
        Open digest
      </Link>
    </>
  );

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
      {/* Two even columns across the width there is (owner's request, after the right side
          stood empty): the digest and the videos, then what is new and what the owner keeps. */}
      <div className="grid max-w-1600 grid-cols-2 items-start gap-16 p-16">
        <div className="flex min-w-0 flex-col gap-16">
          {daily?.lead ? (
            <AiSheet
              under={
                picks.length > 0 && (
                  <>
                    <SectionLabel as="h3">Drawn from</SectionLabel>
                    {picks.map((cite) => (
                      <Cited key={cite.item_id} cite={cite} />
                    ))}
                  </>
                )
              }
            >
              <div className="flex items-center gap-8">
                <AiBadge />
                {digestHead}
              </div>
              <div className="text-prose leading-prose text-pretty">{daily.lead}</div>
            </AiSheet>
          ) : (
            <Card className="gap-8">
              <div className="flex items-center gap-8">{digestHead}</div>
              {digests.isPending && <LoadingRows what="the digest" rows={2} />}
              {digests.isError && (
                <ErrorState what="the digest" onRetry={() => void digests.refetch()} />
              )}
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
          )}

          {videos.length > 0 && (
            <Section label="New videos" to="/stream/yt" action="Open YouTube">
              <div className="grid grid-cols-5 gap-8 px-8 pt-2">
                {videos.map((item) => (
                  <Video key={item.id} item={item} />
                ))}
              </div>
            </Section>
          )}
          {/* What is begun and not finished ends the first column, which is the shorter of the two,
          the nearest to its end first (owner's requests, 2026-12-06 and 2026-12-08: at the top
          it stood before the day's own news, and under both columns it left a gap above it). */}
          {begun.data && begun.data.length > 0 && (
            <section aria-label="Continue reading" className="flex flex-col gap-8">
              <SectionLabel>Continue reading</SectionLabel>
              <div className="grid grid-cols-2 gap-16">
                {begun.data.map((item) => (
                  <Link
                    key={item.id}
                    to={`/stream?item=${String(item.id)}`}
                    className="flex min-w-0 flex-col gap-8 rounded-6 border border-line bg-panel p-16 text-ink hover:bg-card"
                  >
                    <span className="line-clamp-2 font-semibold text-pretty">{item.title}</span>
                    <Left item={item} />
                    <span className="truncate text-meta text-mute">{item.origin}</span>
                  </Link>
                ))}
              </div>
            </section>
          )}
        </div>

        <div className="flex min-w-0 flex-col gap-16">
          <Section label="New since yesterday" to="/stream" action="Open stream">
            {items.isPending && <LoadingRows what="new items" rows={3} />}
            {items.isError && <ErrorState what="new items" onRetry={() => void items.refetch()} />}
            {items.isSuccess && fresh.length === 0 && (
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
                  EMPTY.newItems
                )}
              </EmptyState>
            )}
            {bySource.length > 0 && (
              // How much is new from each source, each a way into that source's stream.
              <div className="flex flex-wrap gap-x-16 gap-y-2 px-8 pb-4 text-meta">
                {bySource.map(({ source, count }) => (
                  <Link
                    key={source}
                    to={`/stream/${source.toLowerCase()}`}
                    className="text-mute hover:text-ink"
                  >
                    {SOURCES[source].name} {count}
                  </Link>
                ))}
              </div>
            )}
            {top.map((item) => (
              <div key={item.id} className="group relative">
                <Link
                  to={itemPlace(item.id)}
                  className="grid grid-cols-[30px_minmax(0,1fr)_auto_28px] items-baseline gap-x-8 rounded-5 px-8 py-dn-3 text-ink group-hover:bg-card"
                >
                  <SourceTag src={item.source} icon={item.icon} />
                  <span className="truncate">{item.title}</span>
                  <span className="text-meta text-mute">
                    {item.replies > 0 &&
                      `${item.replies.toLocaleString('en-US')} ${item.replies === 1 ? 'reply' : 'replies'}`}
                  </span>
                  <span className="text-right text-meta text-mute">
                    {age(item.published_at, now)}
                  </span>
                </Link>
                <Keep item={item} />
              </div>
            ))}
          </Section>

          <Section label="Watches" to="/watches" action="All watches">
            {watching.isPending && <LoadingRows what="watches" rows={2} />}
            {watching.isError && (
              <ErrorState what="the watches" onRetry={() => void watching.refetch()} />
            )}
            {watching.isSuccess && watches.length === 0 && (
              <EmptyState compact>{EMPTY.matches}</EmptyState>
            )}
            {watches.map((w) => (
              <div key={w.name} className="flex flex-col">
                <div className="flex items-baseline gap-8 px-8 py-dn-3">
                  <span>{w.name}</span>
                  <span className="text-meta text-accent">{w.week} new</span>
                  <span className="ml-auto text-meta text-mute">
                    {w.last && `${age(w.last, now)} ago`}
                  </span>
                </div>
                {/* Its newest matches, to open from here. A topic's are a model's judgement. */}
                {(watching.data?.matches ?? [])
                  .filter((m) => m.watch === w.name)
                  .slice(0, 2)
                  .map((m) => (
                    <Link
                      key={m.item_id}
                      to={itemPlace(m.item_id)}
                      className="grid grid-cols-[30px_minmax(0,1fr)_auto] items-center gap-x-8 rounded-5 px-8 py-dn-2 text-mute hover:bg-card hover:text-ink"
                    >
                      <SourceTag src={m.source} icon={m.icon} />
                      <span className="truncate">{m.title}</span>
                      {m.judged && <AiBadge />}
                    </Link>
                  ))}
              </div>
            ))}
          </Section>

          <Section label="Read later" to="/later" action="Open queue">
            {later.isPending && <LoadingRows what="the queue" rows={3} />}
            {later.isError && <ErrorState what="the queue" onRetry={() => void later.refetch()} />}
            {later.data?.length === 0 && <EmptyState compact>{EMPTY.later}</EmptyState>}
            {later.data?.slice(0, 3).map((item) => (
              <Link
                key={item.id}
                to={itemPlace(item.id)}
                className="grid grid-cols-[30px_minmax(0,1fr)_auto] items-baseline gap-x-8 rounded-5 px-8 py-dn-3 text-ink hover:bg-card"
              >
                <SourceTag src={item.source} icon={item.icon} />
                <span className="truncate">{item.title}</span>
                {started(item) ? (
                  <Left item={item} />
                ) : (
                  <span className="text-meta text-mute">{item.minutes} min</span>
                )}
              </Link>
            ))}
          </Section>

          <Section label="From your highlights" to="/highlights" action="All highlights">
            {highlights.isPending && <LoadingRows what="highlights" rows={2} />}
            {highlights.isError && (
              <ErrorState what="the highlights" onRetry={() => void highlights.refetch()} />
            )}
            {highlights.data?.length === 0 && <EmptyState compact>{EMPTY.highlights}</EmptyState>}
            {highlights.data?.map((h) => {
              const said = (
                <>
                  <Highlight>{h.quote}</Highlight>
                  <div className="flex items-center gap-8 pt-4 text-code text-mute">
                    {!h.source && <AiBadge />}
                    {h.title} · {h.origin}
                  </div>
                </>
              );
              // An item's highlight opens the item at it; an answer's has no such place.
              return h.item_id === null ? (
                <div key={h.id} className="p-8">
                  {said}
                </div>
              ) : (
                <Link
                  key={h.id}
                  to={itemPlace(h.item_id, h.quote, h.reply)}
                  className="block rounded-5 p-8 text-ink hover:bg-card"
                >
                  {said}
                </Link>
              );
            })}
            {highlights.data && highlights.data.length > 0 && (
              <p className="px-8 text-meta text-mute">
                Three a day, the same three all day, those you have not seen for longest first.
              </p>
            )}
          </Section>
        </div>
      </div>
    </main>
  );
}
