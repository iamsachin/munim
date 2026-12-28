import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useEffectEvent, useState, type ReactNode } from 'react';
import { Link, useNavigate, useParams } from 'react-router';
import {
  api,
  reason,
  sessionOver,
  type DiscoverIn,
  type Discovery,
  type Piece,
} from '../api/client';
import { removeLater, say, useHidden } from '../shell/Undo';
import { AiBadge, Writing } from '../ui/atoms';
import { Button, buttonClass } from '../ui/Button';
import { AiSheet, Card } from '../ui/Card';
import { Chip } from '../ui/Chip';
import { cx } from '../ui/cx';
import { Field, Wrong } from '../ui/Field';
import { ErrorState, LoadingRows } from '../ui/States';
import { Toggle } from '../ui/Toggle';
import { itemPlace } from './links';
import { PagePreview } from './LinkPreview';
import { age } from './queries';
import { SitesToFollow } from './Suggested';

// Discover (owner's request, mocked and approved 2026-12-28): things to read, found on the
// internet by a model when the owner asks, and sites to follow, which needs no model.

const KINDS = ['Articles', 'Long reads', 'Papers', 'Discussions'] as const;
const SINCE = { any: 'Any time', year: 'This year', month: 'This month' } as const;
const LEVEL = { new: 'New to it', familiar: 'Familiar', deep: 'Deep in it' } as const;
const SIZE = { few: 'A few', shelf: 'A full shelf' } as const;
const COSTS = {
  few: 'About 6 pieces, from up to 8 searches.',
  shelf: 'About 15 pieces, from up to 20 searches.',
} as const;

const DAY = new Intl.DateTimeFormat('en-GB', { day: 'numeric', month: 'short', year: 'numeric' });

/** What was looked for, and ideas; asked again while one is being looked for. */
const useDiscoveries = () =>
  useQuery({
    queryKey: ['discoveries'],
    queryFn: api.discoveries,
    refetchInterval: (query) =>
      query.state.data?.earlier.some((one) => one.looking) ? 3000 : false,
  });

/** Puts an answer where it is shown, over one that was on its way. */
function useTook() {
  const queries = useQueryClient();
  return async (now: Discovery) => {
    const queryKey = ['discovery', now.id];
    await queries.cancelQueries({ queryKey });
    queries.setQueryData(queryKey, now);
    void queries.invalidateQueries({ queryKey: ['discoveries'] });
  };
}

const wrongOf = (sent: { isError: boolean; error: unknown }) =>
  sent.isError && !sessionOver(sent.error) ? reason(sent.error) : null;

export function Discover() {
  const { id } = useParams();
  const one = id === 'sites' ? undefined : Number(id) || undefined;
  return (
    <main className="grid min-h-0 flex-1 grid-cols-[212px_minmax(0,1fr)]">
      <title>Discover · Munim</title>
      <Earlier now={one} />
      {one === undefined ? (
        <div className="min-h-0 overflow-y-auto">
          <div className="mx-auto flex max-w-680 flex-col gap-24 px-24 py-24">
            <h1 className="sr-only">Discover</h1>
            <nav aria-label="What to find" className="flex gap-8">
              <Way to="/discover" on={id !== 'sites'}>
                Things to read
              </Way>
              <Way to="/discover/sites" on={id === 'sites'}>
                Sites to follow
              </Way>
            </nav>
            {id === 'sites' ? <SitesToFollow /> : <Start />}
          </div>
        </div>
      ) : (
        <Found key={one} id={one} />
      )}
    </main>
  );
}

const Way = ({ to, on, children }: { to: string; on: boolean; children: string }) => (
  <Link
    to={to}
    aria-current={on ? 'page' : undefined}
    className={cx(
      'inline-flex min-h-28 items-center rounded-pill border px-16 text-sm',
      on ? 'border-ink bg-card font-semibold text-ink' : 'border-dim text-mute',
    )}
  >
    {children}
  </Link>
);

function Earlier({ now }: { now: number | undefined }) {
  const all = useDiscoveries();
  const hidden = useHidden();
  const [at] = useState(() => Date.now());
  const list = (all.data?.earlier ?? []).filter((one) => !hidden.has(`found:${String(one.id)}`));
  return (
    <nav
      aria-label="Earlier searches"
      className="flex min-h-0 flex-col gap-16 overflow-y-auto border-r border-line px-8 py-16"
    >
      <Link to="/discover" className={buttonClass()}>
        New search
      </Link>
      {all.isError && <ErrorState what="earlier searches" onRetry={() => void all.refetch()} />}
      {list.length > 0 && (
        <div className="flex flex-col gap-2">
          <h2 className="px-8 pb-4 text-sm font-semibold text-mute">Earlier</h2>
          {list.map((one) => (
            <Link
              key={one.id}
              to={`/discover/${String(one.id)}`}
              aria-current={one.id === now ? 'page' : undefined}
              className={cx(
                'flex flex-col gap-2 rounded-5 px-8 py-8 hover:bg-card',
                one.id === now ? 'bg-card text-ink' : 'text-mute',
              )}
            >
              <span className="line-clamp-2">{one.question}</span>
              <span className="text-meta text-mute">
                {one.looking
                  ? 'Looking…'
                  : `${String(one.pieces)} ${one.pieces === 1 ? 'piece' : 'pieces'} · ${age(one.asked_at, at)}`}
                {one.keep && ' · Weekly'}
              </span>
            </Link>
          ))}
        </div>
      )}
    </nav>
  );
}

function Choice({ label, children }: { label: string; children: ReactNode }) {
  return (
    <div role="group" aria-label={label} className="flex flex-wrap items-center gap-8">
      <span className="w-40 text-mute">{label}</span>
      {children}
    </div>
  );
}

const FIELD =
  'field-sizing-content max-h-160 min-h-40 w-full resize-none rounded-6 border border-dim bg-bg px-8 py-8 text-input outline-none focus-visible:border-ai';

function Start() {
  const ideas = useDiscoveries().data?.ideas ?? [];
  const took = useTook();
  const navigate = useNavigate();
  const [question, setQuestion] = useState('');
  const [missing, setMissing] = useState(false);
  const [asked, setAsked] = useState<Required<Omit<DiscoverIn, 'question'>>>({
    kinds: ['Articles', 'Long reads'],
    since: 'any',
    level: 'new',
    size: 'few',
  });
  const start = useMutation({
    mutationFn: api.discover,
    onSuccess: async (now) => {
      if (!now.id) return;
      await took(now);
      void navigate(`/discover/${String(now.id)}`);
    },
  });
  const refused = start.data?.status === 'failed' ? start.data : null;
  const one = <K extends 'since' | 'level' | 'size'>(
    name: K,
    names: Record<NonNullable<DiscoverIn[K]>, string>,
  ) =>
    (Object.entries(names) as [NonNullable<DiscoverIn[K]>, string][]).map(([key, said]) => (
      <Chip
        key={key}
        on={asked[name] === key}
        onClick={() => {
          setAsked({ ...asked, [name]: key });
        }}
      >
        {said}
      </Chip>
    ));
  return (
    <>
      <form
        className="flex flex-col gap-16"
        onSubmit={(e) => {
          e.preventDefault();
          setMissing(!question.trim());
          if (question.trim() && !start.isPending) start.mutate({ ...asked, question });
        }}
      >
        <Field
          label="What do you want to read about?"
          hint="A question, a subject, or a feeling for one."
          error={missing ? 'Say what you want to read about' : wrongOf(start)}
        >
          <textarea
            id="discover-question"
            aria-label="What do you want to read about?"
            rows={2}
            maxLength={500}
            value={question}
            className={FIELD}
            onChange={(e) => {
              setQuestion(e.target.value);
              setMissing(false);
            }}
            onKeyDown={(e) => {
              if (e.key !== 'Enter' || e.shiftKey || e.nativeEvent.isComposing) return;
              e.preventDefault();
              e.currentTarget.form?.requestSubmit();
            }}
          />
        </Field>
        <div className="flex flex-col gap-8">
          <Choice label="Kind">
            {KINDS.map((kind) => (
              <Chip
                key={kind}
                on={asked.kinds.includes(kind)}
                onClick={() => {
                  setAsked({
                    ...asked,
                    kinds: asked.kinds.includes(kind)
                      ? asked.kinds.filter((was) => was !== kind)
                      : [...asked.kinds, kind],
                  });
                }}
              >
                {kind}
              </Chip>
            ))}
          </Choice>
          <Choice label="From">{one('since', SINCE)}</Choice>
          <Choice label="I am">{one('level', LEVEL)}</Choice>
          <Choice label="Bring">{one('size', SIZE)}</Choice>
        </div>
        <div className="flex items-center gap-16">
          <Button type="submit" variant="ai" size="md" disabled={start.isPending}>
            Discover
          </Button>
          <span className="text-meta text-mute">
            {COSTS[asked.size]} Your provider charges for each search and for what the model reads.
          </span>
        </div>
      </form>
      {refused && <Refused found={refused} />}
      {ideas.length > 0 && (
        <section aria-label="Ideas from your own reading" className="flex flex-col gap-8">
          <h2 className="text-read font-semibold">Ideas from your own reading</h2>
          <div className="flex flex-col">
            {ideas.map((idea) => (
              <button
                key={idea.why}
                type="button"
                className="flex cursor-pointer flex-col gap-2 border-t border-rule py-8 text-left hover:text-ai"
                onClick={() => {
                  setQuestion(idea.question);
                  setMissing(false);
                  document.getElementById('discover-question')?.focus();
                }}
              >
                <span className="text-meta text-mute">{idea.why}</span>
                <span className="font-semibold">{idea.question}</span>
              </button>
            ))}
          </div>
        </section>
      )}
    </>
  );
}

function Refused({ found, onRetry }: { found: Discovery; onRetry?: () => void }) {
  return (
    <Card>
      <div className="flex flex-wrap items-center gap-8">
        <span role="alert" className="text-mute">
          <strong className="font-semibold text-ink">
            {found.needs === 'model'
              ? 'No model is chosen for this.'
              : found.needs === 'limit'
                ? 'AI is paused.'
                : 'The search did not finish.'}
          </strong>{' '}
          {found.problem}
        </span>
        {found.needs ? (
          <Link to="/ai" className={cx(buttonClass(), 'ml-auto')}>
            Open AI settings
          </Link>
        ) : (
          onRetry && (
            <Button className="ml-auto" onClick={onRetry}>
              Try again
            </Button>
          )
        )}
      </div>
    </Card>
  );
}

const DID = {
  searched: 'Searched',
  opened: 'Opened',
  left: 'Could not open',
  choosing: 'Choosing',
} as const;

function Looking({ found, onStop }: { found: Discovery; onStop: () => void }) {
  const choosing = found.steps.at(-1)?.did === 'choosing';
  return (
    <Card className="gap-16">
      <div className="flex items-center gap-8">
        <Writing />
        <strong role="status" className="font-semibold">
          {choosing ? 'Choosing the best…' : 'Looking and reading…'}
        </strong>
        <Button className="ml-auto" onClick={onStop}>
          Stop
        </Button>
      </div>
      {found.steps.length > 0 && (
        <ol className="flex flex-col">
          {found.steps
            .filter((step) => step.did !== 'choosing')
            .map((step, n) => (
              <li
                key={n}
                className="grid grid-cols-[110px_minmax(0,1fr)] gap-8 border-t border-rule py-8"
              >
                <span className="text-mute">{DID[step.did]}</span>
                <span className="truncate">{step.what}</span>
              </li>
            ))}
        </ol>
      )}
      <p className="text-meta text-mute">You can go on reading. It will be here, under Earlier.</p>
    </Card>
  );
}

/** The parts of a reading path, in their order. */
const PARTS = [
  ['start', 'Start here'],
  ['deeper', 'Go deeper'],
  ['other', 'Another view'],
] as const;

function parts(pieces: readonly Piece[]): { name: string; pieces: Piece[] }[] {
  const later = new Map<string, Piece[]>();
  for (const piece of pieces) {
    const name = piece.group === 'week' ? 'New this week' : piece.group === 'more' && piece.asked;
    if (name) later.set(name, [...(later.get(name) ?? []), piece]);
  }
  return [
    ...[...later].map(([name, held]) => ({ name, pieces: held })),
    ...PARTS.map(([group, name]) => ({
      name,
      pieces: pieces.filter((piece) => piece.group === group),
    })),
  ].filter((part) => part.pieces.length > 0);
}

const LIST = 'munim.discover.list';

function Found({ id }: { id: number }) {
  const queries = useQueryClient();
  const navigate = useNavigate();
  const took = useTook();
  const found = useQuery({
    queryKey: ['discovery', id],
    queryFn: () => api.discovery(id),
    refetchInterval: (query) => (query.state.data?.status === 'asked' ? 1000 : false),
  });
  const [open, setOpen] = useState<string | null>(null);
  const [left, setLeft] = useState(false);
  const [wants, setWants] = useState('');
  // How the results are laid out is remembered by this browser.
  const [asList, setAsList] = useState(() => localStorage.getItem(LIST) === 'yes');
  const again = useMutation({
    mutationFn: (what: string) => api.discoverAgain(id, what),
    onSuccess: async (now) => {
      setWants('');
      await took(now);
    },
  });
  const change = useMutation({
    mutationFn: (patch: Parameters<typeof api.changeDiscovery>[1]) =>
      api.changeDiscovery(id, patch),
    onSuccess: took,
  });
  const stop = useMutation({
    mutationFn: () => api.stopDiscovery(id),
    onSuccess: async (now) => {
      if (now) {
        await took(now);
        return;
      }
      void queries.invalidateQueries({ queryKey: ['discoveries'] });
      void navigate('/discover');
    },
  });
  const allLater = useMutation({
    mutationFn: async (pieces: readonly Piece[]) => {
      // One after another: each may ask its site for the page again.
      for (const piece of pieces) await api.savePage(piece.url, 'later');
    },
    onSuccess: () => {
      say('All of them are in Read later.');
    },
    onSettled: () =>
      Promise.all(
        ['items', 'counts', 'discovery'].map((key) =>
          queries.invalidateQueries({ queryKey: [key] }),
        ),
      ),
  });
  // Once it has been looked for, the list of earlier ones says what came of it.
  const status = found.data?.status;
  useEffect(() => {
    if (status) void queries.invalidateQueries({ queryKey: ['discoveries'] });
  }, [status, queries]);
  const escape = useEffectEvent((event: KeyboardEvent) => {
    if (event.key === 'Escape' && open && !event.defaultPrevented) setOpen(null);
  });
  useEffect(() => {
    window.addEventListener('keydown', escape);
    return () => {
      window.removeEventListener('keydown', escape);
    };
  }, []);
  const data = found.data;
  if (!data)
    return (
      <div className="p-24">
        {found.isError ? (
          <ErrorState what="this search" onRetry={() => void found.refetch()} />
        ) : (
          <LoadingRows what="this search" />
        )}
      </div>
    );
  const { pieces } = data;
  const row = (piece: Piece, big: boolean) => (
    <PieceRow
      key={piece.url}
      piece={piece}
      big={big}
      on={open === piece.url}
      onOpen={() => {
        if (piece.item_id === null) setOpen(piece.url);
        else void navigate(itemPlace(piece.item_id));
      }}
      onGone={() => {
        change.mutate({ gone: piece.url });
        if (open === piece.url) setOpen(null);
        say('Not shown again here. The next look avoids pieces like it.', () => {
          change.mutate({ back: piece.url });
        });
      }}
    />
  );
  const wrong = [again, change, stop, allLater].map(wrongOf).find(Boolean) ?? null;
  const more = (what: string) => {
    if (!again.isPending) again.mutate(what);
  };
  return (
    <div className={cx('grid min-h-0', open && 'grid-cols-[minmax(0,1fr)_minmax(0,1fr)]')}>
      <div className="min-h-0 overflow-y-auto">
        <div className="mx-auto flex max-w-[860px] flex-col gap-24 px-24 py-24">
          <h1 className="text-headline leading-headline font-semibold text-pretty">
            {data.question}
          </h1>
          {data.status === 'asked' && (
            <Looking
              found={data}
              onStop={() => {
                stop.mutate();
              }}
            />
          )}
          {data.status === 'failed' && (
            <Refused
              found={data}
              onRetry={() => {
                more(pieces.length ? 'More' : '');
              }}
            />
          )}
          {data.status === 'done' && pieces.length === 0 && (
            <Card className="gap-8">
              <h2 className="text-title font-semibold">Nothing worth your time</h2>
              <p className="max-w-[60ch] text-mute">
                {data.looked === 0
                  ? 'The search returned no page to open.'
                  : `${String(data.looked)} ${data.looked === 1 ? 'page was' : 'pages were'} looked at, and none was good enough to bring.`}{' '}
                Try other words, or a wider question.
              </p>
              <Link to="/discover" className={cx(buttonClass(), 'self-start')}>
                Ask something else
              </Link>
            </Card>
          )}
          {data.lead && (
            <AiSheet>
              <div className="flex items-center gap-8">
                <h2 className="text-read font-semibold">What was found</h2>
                <AiBadge />
              </div>
              <p className="max-w-[60ch] text-read leading-prose">{data.lead}</p>
            </AiSheet>
          )}
          {pieces.length > 0 && (
            <div className="flex flex-wrap items-center gap-8">
              <span className="mr-auto text-meta text-mute">
                {pieces.length} {pieces.length === 1 ? 'piece' : 'pieces'} ·{' '}
                {pieces.reduce((n, piece) => n + piece.minutes, 0)} min · {data.looked} pages looked
                at
              </span>
              <Chip
                on={!asList}
                onClick={() => {
                  setAsList(false);
                  localStorage.setItem(LIST, 'no');
                }}
              >
                Reading path
              </Chip>
              <Chip
                on={asList}
                onClick={() => {
                  setAsList(true);
                  localStorage.setItem(LIST, 'yes');
                }}
              >
                List
              </Chip>
              <Button
                disabled={allLater.isPending}
                onClick={() => {
                  allLater.mutate(pieces);
                }}
              >
                {allLater.isPending ? 'Adding…' : 'All to Read later'}
              </Button>
            </div>
          )}
          {asList ? (
            <div className="flex flex-col">{pieces.map((piece) => row(piece, false))}</div>
          ) : (
            parts(pieces).map((part) => (
              <section key={part.name} aria-label={part.name} className="flex flex-col gap-8">
                <h2 className="text-read font-semibold">{part.name}</h2>
                {part.name === 'Start here' && !open ? (
                  <div className="grid grid-cols-2 gap-16">
                    {part.pieces.map((piece) => row(piece, true))}
                  </div>
                ) : (
                  <div className="flex flex-col">
                    {part.pieces.map((piece) => row(piece, false))}
                  </div>
                )}
              </section>
            ))
          )}
          {data.left.length > 0 && data.status !== 'asked' && (
            <div className="flex flex-col gap-8">
              <button
                type="button"
                aria-expanded={left}
                className="min-h-28 cursor-pointer self-start text-mute underline underline-offset-4 hover:text-ink"
                onClick={() => {
                  setLeft(!left);
                }}
              >
                {left ? 'Hide' : 'Show'} what was left out, and why
              </button>
              {left && (
                <ul className="flex flex-col">
                  {data.left.map((one) => (
                    <li key={one.url} className="flex flex-col gap-2 border-t border-rule py-8">
                      <a href={one.url} target="_blank" rel="noreferrer" className="wrap-anywhere">
                        {one.title}
                      </a>
                      <span className="text-meta text-mute">{one.why || 'Not chosen.'}</span>
                    </li>
                  ))}
                </ul>
              )}
            </div>
          )}
          {data.status !== 'asked' && pieces.length > 0 && (
            <form
              className="flex flex-col gap-16 border-t border-line pt-24"
              onSubmit={(e) => {
                e.preventDefault();
                if (wants.trim()) more(wants);
              }}
            >
              <h2 className="text-read font-semibold">Not quite it?</h2>
              <div className="flex flex-wrap gap-8">
                {['Newer', 'Shorter', 'More technical', 'More like the first'].map((what) => (
                  <Button
                    key={what}
                    variant="ai"
                    title="Looks again, which your provider charges for"
                    disabled={again.isPending}
                    onClick={() => {
                      more(what);
                    }}
                  >
                    {what}
                  </Button>
                ))}
              </div>
              <Field label="Or say what to look for instead">
                <textarea
                  aria-label="Say what to look for instead"
                  rows={1}
                  maxLength={300}
                  value={wants}
                  className={FIELD}
                  onChange={(e) => {
                    setWants(e.target.value);
                  }}
                />
              </Field>
              <Button type="submit" variant="ai" className="self-start" disabled={again.isPending}>
                Look again
              </Button>
              <div className="flex items-center gap-16 border-t border-rule pt-16">
                <div className="flex flex-1 flex-col gap-2">
                  <strong className="font-semibold">Keep looking</strong>
                  <span className="max-w-[60ch] text-mute">
                    Looks again every Monday and adds only what is new. Your provider charges for
                    each look.
                  </span>
                </div>
                <Toggle
                  label="Keep looking"
                  on={data.keep}
                  onChange={(keep) => {
                    change.mutate({ keep });
                  }}
                />
              </div>
              <Button
                danger
                className="self-start"
                onClick={() => {
                  removeLater('Search removed', [`found:${String(id)}`], async () => {
                    await api.removeDiscovery(id);
                    await queries.invalidateQueries({ queryKey: ['discoveries'] });
                  });
                  void navigate('/discover');
                }}
              >
                Remove search
              </Button>
            </form>
          )}
          <Wrong>{wrong}</Wrong>
        </div>
      </div>
      {open && (
        <aside aria-label="Preview" className="flex min-h-0 flex-col border-l border-line">
          <PagePreview
            key={open}
            href={open}
            className="flex-1"
            onClose={() => {
              setOpen(null);
            }}
          />
        </aside>
      )}
    </div>
  );
}

function PieceRow({
  piece,
  big,
  on,
  onOpen,
  onGone,
}: {
  piece: Piece;
  big: boolean;
  on: boolean;
  onOpen: () => void;
  onGone: () => void;
}) {
  const queries = useQueryClient();
  const [failed, setFailed] = useState(false);
  const refresh = (...keys: string[]) =>
    Promise.all(keys.map((key) => queries.invalidateQueries({ queryKey: [key] })));
  const later = useMutation({
    mutationFn: () => api.savePage(piece.url, 'later'),
    onSuccess: () => refresh('items', 'counts', 'discovery'),
  });
  const follow = useMutation({
    mutationFn: () => api.addFeed(piece.feed),
    onSuccess: (feed) => {
      say(`Following ${feed.title}.`);
      return refresh('feeds', 'items', 'counts', 'suggestions');
    },
  });
  const wrong = wrongOf(later) ?? wrongOf(follow);
  return (
    <article
      className={cx('flex min-w-0 gap-16', big ? 'flex-col gap-8' : 'border-t border-rule py-16')}
    >
      {piece.picture && !failed && (
        <img
          src={piece.picture}
          alt=""
          loading="lazy"
          onError={() => {
            setFailed(true);
          }}
          className={cx(
            'rounded-14 bg-card object-cover',
            big ? 'aspect-video w-full' : 'h-80 w-128 flex-none',
          )}
        />
      )}
      <div className="flex min-w-0 flex-1 flex-col items-start gap-4">
        <button
          type="button"
          aria-pressed={on}
          onClick={onOpen}
          className={cx(
            'cursor-pointer text-left text-read leading-title font-semibold text-pretty hover:underline',
            on && 'text-accent',
          )}
        >
          {piece.title}
        </button>
        <span className="text-meta text-mute">
          {[
            piece.site,
            `${String(piece.minutes)} min`,
            piece.date && DAY.format(new Date(`${piece.date}T12:00:00`)),
          ]
            .filter(Boolean)
            .join(' · ')}
          {piece.item_id !== null && <strong className="text-ok"> · In Munim</strong>}
        </span>
        <p className="max-w-[60ch]">
          <AiBadge /> {piece.why}
        </p>
        <div className="flex flex-wrap items-center gap-8 pt-4">
          {piece.item_id === null && (
            <Button
              aria-label={`Read later: ${piece.title}`}
              disabled={later.isPending}
              onClick={() => {
                later.mutate();
              }}
            >
              {later.isPending ? 'Adding…' : 'Read later'}
            </Button>
          )}
          {piece.feed && (
            <Button
              aria-label={`Follow site: ${piece.site}`}
              disabled={follow.isPending || follow.isSuccess}
              onClick={() => {
                follow.mutate();
              }}
            >
              {follow.isSuccess ? 'Following' : 'Follow site'}
            </Button>
          )}
          <button
            type="button"
            aria-label={`Not for me: ${piece.title}`}
            className="min-h-28 cursor-pointer px-4 text-mute hover:text-ink"
            onClick={onGone}
          >
            Not for me
          </button>
        </div>
        <Wrong>{wrong}</Wrong>
      </div>
    </article>
  );
}
