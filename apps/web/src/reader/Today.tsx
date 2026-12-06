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
import { buttonClass } from '../ui/Button';
import { Card } from '../ui/Card';
import { Cited } from './Cited';
import { EmptyState, ErrorState, LoadingRows } from '../ui/States';
import { EMPTY, lastChecked } from './copy';
import { itemPlace } from './links';
import { Left, started } from './progress';
import { age, useCounts, useDigests, useHighlights, useItems, useWatches } from './queries';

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
      <span className="truncate font-mono text-code text-mute">{item.origin}</span>
    </Link>
  );
}

export function Today() {
  const highlights = useHighlights();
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
  const bySource = SOURCE_ORDER.map((source) => ({
    source,
    rows: fresh.filter((item) => item.source === source),
  })).filter((group) => group.rows.length > 0);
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

  return (
    <main className="flex min-h-0 flex-1 flex-col overflow-y-auto">
      <ScreenHeader title="Today">
        <span className="font-mono text-meta text-mute">{DATE.format(now)}</span>
        {checked && (
          <Link
            to="/activity"
            className="ml-auto flex items-center gap-6 font-mono text-meta text-mute hover:text-ink"
          >
            <StatusDot tone={checked.problems ? 'a3' : 'ok'} />
            Last checked {age(checked.at, now)} ago
            {checked.problems > 0 &&
              ` · ${String(checked.problems)} ${checked.problems === 1 ? 'source has' : 'sources have'} a problem`}
          </Link>
        )}
      </ScreenHeader>
      {/* What is begun and not finished comes first, the nearest to its end on the left
          (owner's request, 2026-12-06): it is what is most likely to be wanted next. */}
      {begun.data && begun.data.length > 0 && (
        <section
          aria-label="Continue reading"
          className="flex max-w-1600 flex-col gap-8 px-16 pt-16"
        >
          <SectionLabel>Continue reading</SectionLabel>
          <div className="grid grid-cols-4 gap-12">
            {begun.data.map((item) => (
              <Link
                key={item.id}
                to={`/stream?item=${String(item.id)}`}
                className="flex min-w-0 flex-col gap-6 rounded-6 border border-line bg-panel p-12 text-ink hover:bg-card"
              >
                <span className="line-clamp-2 font-semibold text-pretty">{item.title}</span>
                <Left item={item} />
                <span className="truncate font-mono text-meta text-mute">{item.origin}</span>
              </Link>
            ))}
          </div>
        </section>
      )}
      {/* Two even columns across the width there is (owner's request, after the right side
          stood empty): the digest and the videos, then what is new and what the owner keeps. */}
      <div className="grid max-w-1600 grid-cols-2 items-start gap-12 p-16">
        <div className="flex min-w-0 flex-col gap-12">
          <Card tone="ai" className="gap-8">
            <div className="flex items-center gap-8">
              <AiBadge />
              <h2 className="font-semibold">
                {/* Said as this morning's only if it is today's. */}
                {daily && daily.day !== today ? 'The last digest' : "This morning's digest"}
              </h2>
              <Link to="/digest" className={`${buttonClass()} ml-auto`}>
                Open digest
              </Link>
            </div>
            {digests.isPending && <LoadingRows what="the digest" rows={2} />}
            {digests.isError && (
              <ErrorState what="the digest" onRetry={() => void digests.refetch()} />
            )}
            {digests.data && (
              <div className="text-prose leading-prose text-pretty">
                {daily
                  ? daily.lead || daily.problem
                  : digests.data.on
                    ? EMPTY.digest
                    : 'Digest is off. Switch it on under Digest.'}
              </div>
            )}
            {picks.length > 0 && (
              <div className="flex flex-col gap-2">
                <SectionLabel as="h3">Drawn from</SectionLabel>
                {picks.map((cite) => (
                  <Cited key={cite.item_id} cite={cite} />
                ))}
              </div>
            )}
          </Card>

          {videos.length > 0 && (
            <Section label="New videos" to="/stream/yt" action="Open YouTube">
              <div className="grid grid-cols-5 gap-10 px-6 pt-2">
                {videos.map((item) => (
                  <Video key={item.id} item={item} />
                ))}
              </div>
            </Section>
          )}
        </div>

        <div className="flex min-w-0 flex-col gap-12">
          <Section label="New since yesterday" to="/stream" action="Open stream">
            {items.isPending && <LoadingRows what="new items" rows={3} />}
            {items.isError && <ErrorState what="new items" onRetry={() => void items.refetch()} />}
            {items.isSuccess && bySource.length === 0 && (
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
              <div className="flex flex-wrap gap-x-14 gap-y-2 px-6 pb-4 font-mono text-meta">
                {bySource.map(({ source, rows }) => (
                  <Link
                    key={source}
                    to={`/stream/${source.toLowerCase()}`}
                    className="text-mute hover:text-ink"
                  >
                    {SOURCES[source].name} {rows.length}
                  </Link>
                ))}
              </div>
            )}
            {top.map((item) => (
              <Link
                key={item.id}
                to={itemPlace(item.id)}
                className="grid grid-cols-[30px_minmax(0,1fr)_auto_28px] items-baseline gap-x-10 rounded-5 px-6 py-dn-3 text-ink hover:bg-card"
              >
                <SourceTag src={item.source} icon={item.icon} />
                <span className="truncate">{item.title}</span>
                <span className="font-mono text-meta text-mute">
                  {item.replies > 0 &&
                    `${item.replies.toLocaleString('en-US')} ${item.replies === 1 ? 'reply' : 'replies'}`}
                </span>
                <span className="text-right font-mono text-meta text-mute">
                  {age(item.published_at, now)}
                </span>
              </Link>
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
                <div className="flex items-baseline gap-10 px-6 py-dn-3">
                  <span className="font-medium">{w.name}</span>
                  <span className="font-mono text-meta text-accent">{w.week} new</span>
                  <span className="ml-auto font-mono text-meta text-mute">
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
                      className="grid grid-cols-[30px_minmax(0,1fr)_auto] items-center gap-x-10 rounded-5 px-6 py-dn-2 text-mute hover:bg-card hover:text-ink"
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
                className="grid grid-cols-[30px_minmax(0,1fr)_auto] items-baseline gap-x-10 rounded-5 px-6 py-dn-3 text-ink hover:bg-card"
              >
                <SourceTag src={item.source} icon={item.icon} />
                <span className="truncate">{item.title}</span>
                {started(item) ? (
                  <Left item={item} />
                ) : (
                  <span className="font-mono text-meta text-mute">{item.minutes} min</span>
                )}
              </Link>
            ))}
          </Section>

          <Section label="Recent highlights" to="/highlights" action="All highlights">
            {highlights.isPending && <LoadingRows what="highlights" rows={2} />}
            {highlights.isError && (
              <ErrorState what="the highlights" onRetry={() => void highlights.refetch()} />
            )}
            {highlights.data?.length === 0 && <EmptyState compact>{EMPTY.highlights}</EmptyState>}
            {highlights.data?.slice(0, 2).map((h) => {
              const said = (
                <>
                  <Highlight>{h.quote}</Highlight>
                  <div className="flex items-center gap-6 pt-3 font-mono text-code text-mute">
                    {!h.source && <AiBadge />}
                    {h.title} · {h.origin}
                  </div>
                </>
              );
              // An item's highlight opens the item at it; an answer's has no such place.
              return h.item_id === null ? (
                <div key={h.id} className="p-6">
                  {said}
                </div>
              ) : (
                <Link
                  key={h.id}
                  to={itemPlace(h.item_id, h.quote, h.reply)}
                  className="block rounded-5 p-6 text-ink hover:bg-card"
                >
                  {said}
                </Link>
              );
            })}
          </Section>
        </div>
      </div>
    </main>
  );
}
