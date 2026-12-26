import { useMutation, useQueryClient } from '@tanstack/react-query';
import { useMemo, useRef, useState } from 'react';
import { useSearchParams } from 'react-router';
import { api, reason, sessionOver, type Feed } from '../api/client';
import { useTheme } from '../settings';
import { focusWhenDrawn, useKeys } from '../shell/keys';
import { Kbd } from '../ui/atoms';
import { Button, buttonClass } from '../ui/Button';
import { Chip } from '../ui/Chip';
import { cx } from '../ui/cx';
import { Input } from '../ui/Input';
import { Confirm } from '../ui/Confirm';
import { Field } from '../ui/Field';
import { Older, useOlder } from '../ui/Older';
import { PaneEdge, PaneFill, usePane } from '../ui/pane';
import { EmptyState, ErrorState, LoadingRows } from '../ui/States';
import { AiToolsButton, AskCard } from './AskCard';
import { useFacts } from './Facts';
import { useWorth, VerdictIcon, withWorth, WorthCard } from './Worth';
import { TextSettings, TextSettingsButton } from './TextSettings';
import { Blocks } from './Blocks';
import { ContentsButton, ContentsCard, useContents } from './Contents';
import { Tags } from './Tags';
import { Ending } from './Ending';
import { EMPTY, removalOf } from './copy';
import { MarkControls, useMarking } from './Marking';
import { MuteButton, MuteCard } from './Muting';
import { SiteList, SitePane, TopicSearch, useSites } from './Suggested';
import { Left, LeftNow, lengthOf, ProgressLine, started, useProgress } from './progress';
import {
  age,
  PAGE,
  useAiTools,
  useChangeItem,
  useFeeds,
  useItem,
  useItems,
  useTagItem,
} from './queries';
import { MarginNotes } from './Pencil';
import { hasNotes, marksFor } from './units';

export function Rss() {
  const { theme } = useTheme();
  const queries = useQueryClient();
  const feeds = useFeeds();
  const change = useChangeItem();
  // An address like /rss?feed=3 opens that feed, as the command palette sends one.
  const sent = Number(useSearchParams()[0].get('feed')) || undefined;
  const [chosenFeed, setChosenFeed] = useState(sent);
  const [seen, setSeen] = useState(sent);
  if (sent !== seen) {
    setSeen(sent);
    setChosenFeed(sent);
  }
  const [pane, paneGrid] = usePane('rss', 460);
  const ai = useAiTools();
  const tag = useTagItem();
  // The card that sets the text, closed until asked for.
  const [setting, setSetting] = useState(false);
  const [muting, setMuting] = useState(false);
  const [chosen, setChosen] = useState<number | undefined>(undefined);
  const [url, setUrl] = useState('');
  const [missing, setMissing] = useState(false);
  // Ages are worked out against one moment, so they do not change while the screen is open.
  const [now] = useState(() => Date.now());

  // Until one is chosen, the first feed and its newest article are shown.
  const feed = feeds.data?.find((f) => f.id === chosenFeed) ?? feeds.data?.[0];
  const older = useOlder(PAGE, String(feed?.id));
  const articles = useItems({ feed: feed?.id, limit: older.ask }, feed !== undefined);
  // Only the unread, unless switched off (owner's request, 2026-12-26). What was opened
  // meanwhile stays listed, or opening one would take it from under the owner's eyes.
  const [onlyUnread, setOnlyUnread] = useState(true);
  const [keptOpen, setKeptOpen] = useState<ReadonlySet<number>>(new Set());
  const listed = (articles.data ?? []).filter((a) => !onlyUnread || a.unread || keptOpen.has(a.id));
  const current = listed.find((a) => a.id === chosen) ?? listed[0];
  const marking = useMarking({ feed: feed?.id }, listed, false);
  const article = useItem(current?.id);
  const worth = useWorth(article.data && { item_id: article.data.id });
  const facts = useFacts(article.data?.id);
  // A long article is opened where it was left, on whichever device that was.
  const reading = useRef<HTMLElement>(null);
  // Its headings to move by, if it has enough of them.
  const contents = useContents(article.data?.contents ?? [], reading);
  const read = useProgress(reading, article.data);
  const marks = useMemo(
    () =>
      article.data
        ? withWorth(
            marksFor([article.data.blocks], article.data.highlights, [], undefined, facts.data),
            worth,
          )[0]
        : [],
    // What it says and whether it is shown, not the object, which is made anew each time.
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [article.data, worth.data, worth.on, facts.data],
  );
  const drawings = useMemo(
    () => article.data?.highlights.filter((h) => h.kind === 'picture') ?? [],
    [article.data],
  );
  // Expanded, the article has a margin for the notes made in it.
  const beside = pane.filled && hasNotes([marks ?? []], drawings);

  // Sites that could be followed. One chosen takes the room of the articles and the article.
  const sites = useSites();
  const site = sites.chosen;
  // Removing a feed deletes articles, so it is asked about first.
  const [removing, setRemoving] = useState(false);
  const remove = useMutation({
    mutationFn: api.removeFeed,
    onSuccess: () => {
      setRemoving(false);
      setChosenFeed(undefined);
      setChosen(undefined);
      // Its articles leave the stream and the counts; what was kept stays in them.
      return Promise.all(
        ['feeds', 'items', 'counts'].map((key) => queries.invalidateQueries({ queryKey: [key] })),
      );
    },
  });

  const add = useMutation({
    mutationFn: api.addFeed,
    onSuccess: (added: Feed) => {
      setUrl('');
      setChosenFeed(added.id);
      setChosen(undefined);
      // The new feed's articles are in the stream and the counts too.
      return Promise.all(
        ['feeds', 'items', 'counts'].map((key) => queries.invalidateQueries({ queryKey: [key] })),
      );
    },
  });

  /** Opens an article and marks it read. Only a deliberate choice does this. */
  const open = (id: number) => {
    setChosen(id);
    setKeptOpen((kept) => new Set(kept).add(id));
    if (listed.find((a) => a.id === id)?.unread) change.mutate({ id, read: true });
  };
  const move = (step: number) => {
    const at = listed.findIndex((a) => a.id === current?.id);
    const next = listed[at < 0 ? 0 : Math.min(listed.length - 1, Math.max(0, at + step))];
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
      a: () => {
        // The AI box may be hidden: it is shown, and its field takes the cursor once drawn.
        ai.show();
        focusWhenDrawn('item-ask');
      },
      f: pane.toggle,
    },
    theme.shortcuts === 'On',
  );

  return (
    <main
      ref={paneGrid}
      style={pane.style}
      className={cx(
        'grid min-h-0 flex-1',
        pane.filled
          ? 'grid-cols-1'
          : pane.width === null
            ? 'grid-cols-[220px_minmax(0,1fr)_minmax(0,1.2fr)]'
            : 'grid-cols-[220px_minmax(240px,1fr)_minmax(0,var(--pane))]',
      )}
    >
      <title>RSS · Munim</title>
      <div
        className={cx(
          'flex min-h-0 flex-col gap-2 border-r border-line px-8 py-16',
          pane.filled && 'hidden',
        )}
      >
        <h1 className="mb-8 px-8 text-title font-semibold">RSS</h1>
        <div className="flex min-h-0 flex-col gap-2 overflow-y-auto">
          {feeds.isPending && <LoadingRows what="feeds" rows={3} />}
          {feeds.isError && <ErrorState what="your feeds" onRetry={() => void feeds.refetch()} />}
          {feeds.data?.length === 0 && <EmptyState compact>{EMPTY.feeds}</EmptyState>}
          {feeds.data?.map((f) => (
            <button
              key={f.id}
              type="button"
              aria-current={(!site && f.id === feed?.id) || undefined}
              onClick={() => {
                sites.choose(undefined);
                setChosenFeed(f.id);
                setChosen(undefined);
                // A complaint about the last address typed has nothing to do with this feed.
                add.reset();
              }}
              className={cx(
                'flex cursor-pointer justify-between gap-8 rounded-5 px-8 py-dn-3 text-left hover:bg-card',
                !site && f.id === feed?.id ? 'bg-card text-ink' : 'text-mute',
              )}
            >
              <span className="truncate">{f.title}</span>
              <span className="text-meta text-mute">{f.articles || ''}</span>
            </button>
          ))}
          <SiteList sites={sites} />
        </div>
        <div className="mt-auto">
          <TopicSearch sites={sites} />
        </div>
        <form
          className="flex flex-col gap-8 px-2 pt-8"
          onSubmit={(e) => {
            e.preventDefault();
            // The button is always live: pressed with nothing typed, it says what is missing.
            setMissing(!url.trim());
            if (url.trim() && !add.isPending) add.mutate(url.trim());
          }}
        >
          <Field
            label="Feed URL"
            error={
              missing
                ? 'Type a feed\u2019s address'
                : add.isError && !sessionOver(add.error)
                  ? reason(add.error)
                  : null
            }
          >
            <Input
              size="md"
              aria-label="Feed URL"
              value={url}
              onChange={(e) => {
                setUrl(e.target.value);
                setMissing(false);
                add.reset();
              }}
            />
          </Field>
          <Button type="submit" size="md" disabled={add.isPending}>
            Add feed
          </Button>
        </form>
      </div>

      {site && (
        <SitePane
          // A new site starts afresh: what the last one's Follow said is not this one's.
          key={site.key}
          site={site}
          sites={sites}
          className={pane.filled ? undefined : 'col-span-2'}
          onFollowed={(followed) => {
            setChosenFeed(followed.id);
            setChosen(undefined);
          }}
        />
      )}
      <div
        className={cx(
          'min-h-0 overflow-y-auto border-r border-line',
          (pane.filled || site) && 'hidden',
        )}
      >
        {feed && (
          <div className="flex items-center gap-8 border-b border-rule px-16 py-dn-4">
            <span className="text-meta text-mute">
              {feed.articles} {feed.articles === 1 ? 'article' : 'articles'}
            </span>
            <Button
              danger
              className="ml-auto"
              aria-label={`Remove feed: ${feed.title}`}
              onClick={() => {
                remove.reset();
                setRemoving(true);
              }}
            >
              Remove feed
            </Button>
          </div>
        )}
        {feed && (
          <div className="flex flex-wrap items-center gap-8 border-b border-rule px-16 py-dn-4">
            {marking.selected === null && (
              <Chip
                on={onlyUnread}
                onClick={() => {
                  setOnlyUnread(!onlyUnread);
                  setKeptOpen(new Set());
                }}
              >
                Unread
              </Chip>
            )}
            <MarkControls marking={marking} />
          </div>
        )}
        {feed?.problem && (
          <p role="status" className="border-b border-rule px-16 py-8 text-note text-a3">
            Could not refresh this feed. {feed.problem}
          </p>
        )}
        {feed && articles.isPending && <LoadingRows what="articles" />}
        {articles.isError && (
          <ErrorState what="the articles" onRetry={() => void articles.refetch()} />
        )}
        {articles.data?.length === 0 && <EmptyState>{EMPTY.articles}</EmptyState>}
        {articles.data && articles.data.length > 0 && listed.length === 0 && (
          <EmptyState>{EMPTY.filter}</EmptyState>
        )}
        {listed.map((a) => (
          <button
            key={a.id}
            type="button"
            // While articles are being selected a row is a box to tick, and says whether it is.
            role={marking.selected ? 'checkbox' : undefined}
            aria-checked={marking.selected ? marking.selected.has(a.id) : undefined}
            aria-current={a.id === current?.id || undefined}
            onClick={() => {
              if (marking.selected) marking.toggle(a.id);
              else open(a.id);
            }}
            className={cx(
              'block w-full cursor-pointer border-b border-rule px-16 py-dn-6 text-left hover:bg-card',
              a.id === current?.id && 'row-bar bg-card',
              marking.selected?.has(a.id) && 'bg-card',
            )}
          >
            <span className="flex items-center gap-8 text-code text-mute">
              {marking.selected && (
                <span
                  aria-hidden="true"
                  className={cx(
                    'grid size-16 place-items-center rounded-4 border text-code leading-none',
                    marking.selected.has(a.id) ? 'border-accent bg-accent text-bg' : 'border-dim',
                  )}
                >
                  {marking.selected.has(a.id) && '✓'}
                </span>
              )}
              <VerdictIcon verdict={a.verdict} />
              {age(a.published_at, now)} ·{' '}
              {started(a) ? <Left item={a} /> : `${String(a.minutes)} min`}
            </span>
            <span className={cx('block', a.unread && 'font-semibold')}>{a.title}</span>
            {a.opening && <span className="line-clamp-2 text-note text-mute">{a.opening}</span>}
          </button>
        ))}
        {feed && <Older older={older} held={articles.data?.length} busy={articles.isFetching} />}
      </div>

      {/* The line that says how far it has been read stays at the top while the text moves. */}
      <div className={cx('relative flex min-h-0 min-w-0 flex-col', site && 'hidden')}>
        {read !== null && <ProgressLine place={read} className="absolute inset-x-0 top-0 z-1" />}
        <article
          ref={reading}
          className={cx(
            'relative flex min-h-0 flex-1 flex-col gap-16 overflow-y-auto bg-panel px-24 py-24',
            // Expanded, the text keeps a line length that is easy to read, in the middle.
            pane.filled &&
              (beside
                ? 'px-[max(40px,calc((100%-88ch-284px)/2))]'
                : 'px-[max(40px,calc((100%-88ch)/2))]'),
          )}
        >
          <PaneEdge pane={pane} />
          {/* Expanded, the "RSS" heading is put away with the lists; it is still said. */}
          {pane.filled && <h1 className="sr-only">RSS</h1>}
          {current && feed ? (
            <>
              {/* In a narrow pane the feed and age have a line of their own above the buttons. */}
              <div className="@container">
                <div className="flex flex-wrap items-center gap-8 text-meta text-mute">
                  <span className="flex min-w-0 basis-full items-center gap-8 @md:flex-1 @md:basis-0">
                    <span className="text-a2">RSS</span>
                    <span className="min-w-0 truncate">
                      {feed.title} · {age(current.published_at, now)} · {lengthOf(current)}
                      {read !== null && <LeftNow place={read} item={current} />}
                    </span>
                  </span>
                  <Button
                    aria-pressed={current.saved_at !== null}
                    aria-keyshortcuts="s"
                    onClick={() => {
                      change.mutate({ id: current.id, saved: !current.saved_at });
                    }}
                  >
                    {current.saved_at ? 'Saved' : 'Save'}
                    <Kbd aria-hidden="true">S</Kbd>
                  </Button>
                  <Button
                    aria-pressed={current.later_at !== null}
                    aria-keyshortcuts="l"
                    onClick={() => {
                      change.mutate({ id: current.id, later: !current.later_at });
                    }}
                  >
                    {current.later_at ? 'In Read later' : 'Read later'}
                    <Kbd aria-hidden="true">L</Kbd>
                  </Button>
                  {article.data?.url ? (
                    <a
                      href={article.data.url}
                      target="_blank"
                      rel="noreferrer"
                      data-direct
                      className={`${buttonClass()} `}
                    >
                      Open original
                    </a>
                  ) : null}
                  <MuteButton item={current} shown={muting} show={setMuting} />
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
              <h2 className="text-headline leading-headline font-semibold text-pretty">
                {current.title}
              </h2>
              <Tags
                tags={current.tags}
                onChange={(tags) => {
                  tag.mutate({ id: current.id, tags });
                }}
              />
              {ai.shown && <AskCard what="article" item={current.id} worth={worth} />}
              <WorthCard worth={worth} />
              {muting && <MuteCard key={current.id} item={current} show={setMuting} />}
              {setting && <TextSettings />}
              <ContentsCard contents={contents} />
              {article.isPending && <LoadingRows what="the article" rows={4} />}
              {article.isError && (
                <ErrorState what="the article" onRetry={() => void article.refetch()} />
              )}
              {article.data && (
                <div className="flex gap-24" data-notes={beside || undefined}>
                  <div className="min-w-0 flex-1">
                    <Blocks
                      blocks={article.data.blocks}
                      where={{ item: article.data.id, reply: null }}
                      marks={marks}
                      drawings={drawings}
                      links={article.data.links}
                      className="max-w-[calc(var(--read-width)+2ch)]"
                    />
                  </div>
                  {beside && <MarginNotes marks={[marks ?? []]} pictures={drawings} />}
                </div>
              )}
              {article.data && article.data.blocks.length > 0 && <Ending item={article.data} />}
            </>
          ) : (
            feeds.data?.length === 0 && (
              <EmptyState compact>Add a feed by its address to start reading.</EmptyState>
            )
          )}
        </article>
      </div>

      {removing && feed && (
        <Confirm
          label="Remove feed"
          title={`Remove ${feed.title}?`}
          action="Remove feed"
          busy={remove.isPending}
          error={remove.isError && !sessionOver(remove.error) ? reason(remove.error) : null}
          onConfirm={() => {
            remove.mutate(feed.id);
          }}
          onClose={() => {
            setRemoving(false);
          }}
        >
          Munim stops following this feed. {removalOf(feed)}
        </Confirm>
      )}
    </main>
  );
}
