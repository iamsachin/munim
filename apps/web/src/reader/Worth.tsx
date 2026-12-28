import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useRef, useState } from 'react';
import { Link } from 'react-router';
import { api, reason, sessionOver, type Worth, type WorthOf } from '../api/client';
import { AiBadge, Writing } from '../ui/atoms';
import { Button, buttonClass } from '../ui/Button';
import { AiSheet, Card } from '../ui/Card';
import { cx } from '../ui/cx';
import { Wrong } from '../ui/Field';
import { Toggle } from '../ui/Toggle';
import type { Marks } from './units';

/** What a model called a passage, in the order the card names them. */
export const KINDS = {
  good: 'Worth it',
  fluff: 'Fluff',
  selling: 'Selling',
  low: 'Low quality',
} as const;
type Kind = keyof typeof KINDS;

const BAR: Record<Kind | 'none', string> = {
  good: 'bg-ok',
  fluff: 'bg-mute',
  selling: 'bg-a4',
  low: 'bg-a3',
  none: 'bg-line',
};

/**
 * Whether something is worth reading, once the owner asks (owner's request, designed and
 * approved 2026-12-26; not in the handoff). Asking is the only thing here that reaches a model:
 * reading where it stands sends nothing.
 */
export function useWorth(of: WorthOf | undefined) {
  const queries = useQueryClient();
  const key = ['worth', of?.item_id ?? of?.url];
  const [on, setOn] = useState(true);
  const stands = useQuery({
    queryKey: key,
    queryFn: () => api.worth(of ?? {}),
    enabled: of !== undefined,
    retry: false,
    refetchInterval: (query) => (query.state.data?.status === 'asked' ? 1000 : false),
  });
  const put = async (now: Worth) => {
    // An answer still on its way says what was so before.
    await queries.cancelQueries({ queryKey: key });
    queries.setQueryData(key, now);
  };
  const ask = useMutation({ mutationFn: () => api.askWorth(of ?? {}), onSuccess: put });
  const stop = useMutation({ mutationFn: () => api.stopWorth(of ?? {}), onSuccess: put });
  const status = stands.data?.status;
  // Judged while it was open: its row in the lists says so too.
  const was = useRef(status);
  useEffect(() => {
    if (was.current === 'asked' && status === 'done') {
      void queries.invalidateQueries({ queryKey: ['items'] });
    }
    was.current = status;
  }, [status, queries]);
  const wrong = [ask, stop].find((sent) => sent.isError && !sessionOver(sent.error));
  return {
    data: stands.data,
    on,
    setOn,
    ask: () => {
      ask.mutate();
    },
    stop: () => {
      stop.mutate();
    },
    busy: ask.isPending,
    wrong: wrong ? reason(wrong.error) : null,
  };
}
export type AskedWorth = ReturnType<typeof useWorth>;

/** What asking costs, said before it is asked. */
export const sends = ({ words, tokens }: Worth, what: string) =>
  `Sends this ${what}’s ${words.toLocaleString('en')} words, about ${tokens.toLocaleString('en')} tokens, and only when pressed.`;

/** The marks of an item's text and replies, with what a model said of each passage. */
export function withWorth(marks: Marks[][], { data, on }: AskedWorth): Marks[][] {
  if (!on || !data?.marks.length) return marks;
  const out = marks.map((units) => units.map((unit) => ({ ...unit })));
  for (const { reply, unit, start, end, kind, why } of data.marks) {
    const at = out[reply === null ? 0 : reply + 1]?.[unit];
    if (at) at.judged = [...(at.judged ?? []), { range: [start, end], kind, why }];
  }
  return out;
}

/** The line beside a passage of each kind (Gutter.tsx). */
export const LINE: Record<Kind, string> = {
  good: 'w-4 rounded-2 bg-ok',
  fluff: 'w-2 rounded-2 bg-dim',
  selling: 'dashes w-4',
  low: 'w-4 rounded-2 bg-a3',
};
/** What its words are tinted with while its reason is shown. */
export const TINT: Record<Kind, string> = {
  good: 'bg-ok/17',
  fluff: 'bg-mute/17',
  selling: 'bg-a4/18',
  low: 'bg-a3/20',
};

const BUBBLE =
  'M3 2.5h12A1.5 1.5 0 0116.5 4v7a1.5 1.5 0 01-1.5 1.5H8.5L5 16v-3.5H3A1.5 1.5 0 011.5 11V4A1.5 1.5 0 013 2.5z';
/** Each verdict in a list: its colour, and how lit each line of its small page is. */
const VERDICT: Record<string, { tone: string; lines?: readonly number[]; struck?: true }> = {
  'Read it all': { tone: 'text-ok', lines: [1, 1, 1, 1] },
  'Skim it': { tone: 'text-accent', lines: [1, 0.3, 1, 0.3] },
  'Skip it': { tone: 'text-dim', lines: [0.55, 0.55, 0.55, 0.55], struck: true },
  'Read the replies': { tone: 'text-a2' },
};

/**
 * What a model said of an item when the owner asked if it is worth reading, as a small picture
 * in a list (owner's request, mocked and approved 2026-12-27; the iPhone's `VerdictIcon`). An
 * item never asked about has none.
 */
export function VerdictIcon({ verdict }: { verdict: string }) {
  const look = VERDICT[verdict];
  if (!look) return null;
  return (
    <svg
      role="img"
      aria-label={verdict}
      viewBox="0 0 18 18"
      className={cx('inline-block size-16 flex-none align-text-bottom', look.tone)}
    >
      <title>{verdict}</title>
      {look.lines?.map((lit, n) => (
        <rect
          key={n}
          x={1}
          y={1.8 + 4 * n}
          width={n === 3 ? 10 : 16}
          height={2.4}
          rx={1.2}
          className="fill-current"
          opacity={lit}
        />
      ))}
      {look.struck && <path d="M2 16.5L16 1.5" className="stroke-current stroke-2" />}
      {!look.lines && (
        <path d={BUBBLE} className="fill-none stroke-current stroke-2" strokeLinejoin="round" />
      )}
    </svg>
  );
}

/** Brings the answer into view, for one pressed above a text that was scrolled. */
export function showWorth(from: HTMLElement) {
  from
    .closest('aside, article, main')
    ?.querySelector('[data-worth]')
    ?.scrollIntoView({ block: 'start' });
}

/** Brings the first passage worth reading into view, in the pane the card is in. */
function goToGood(from: HTMLElement) {
  const mark = from
    .closest('[role=dialog], [data-page], aside, article, main')
    ?.querySelector<HTMLElement>('[data-judged=good]');
  mark?.scrollIntoView({ block: 'center' });
  mark?.focus({ preventScroll: true });
}

/** The button that asks, where the answer comes in its place: a linked page, a discussion. */
export function WorthButton({
  worth,
  of,
  children,
}: {
  worth: AskedWorth;
  of: string;
  children: string;
}) {
  if (worth.data?.status !== 'ready' && worth.data?.status !== 'failed') return null;
  return (
    <Button variant="ai" className="self-start" title={sends(worth.data, of)} onClick={worth.ask}>
      {children}
    </Button>
  );
}

/** The answer, above the text it is about: or why there is none, or that it is on its way. */
export function WorthCard({
  worth,
  label = 'Is it worth reading',
}: {
  worth: AskedWorth;
  label?: string;
}) {
  const { data, on, setOn, ask, stop, wrong } = worth;
  if (!data || data.status === 'none' || data.status === 'ready') {
    return wrong ? <Wrong>{wrong}</Wrong> : null;
  }
  const good = data.marks.find((mark) => mark.kind === 'good');
  const lead = data.lead && <span className="text-note">{data.lead}</span>;
  return (
    <section aria-label={label} data-worth className="flex flex-col gap-8">
      {data.status === 'asked' && (
        <Card>
          <div className="flex items-center gap-8">
            <Writing />
            <span role="status" className="text-mute">
              <strong className="font-semibold text-ink">
                Reading {data.words.toLocaleString('en')} words…
              </strong>{' '}
              You can go on reading.
            </span>
            <Button className="ml-auto" onClick={stop}>
              Stop
            </Button>
          </div>
        </Card>
      )}
      {data.status === 'failed' && (
        <Card>
          <div className="flex flex-wrap items-center gap-8">
            <span role="alert" className="text-mute">
              <strong className="font-semibold text-ink">
                {data.needs === 'model'
                  ? 'No model is chosen for this.'
                  : data.needs === 'limit'
                    ? 'AI is paused.'
                    : 'Nothing was marked.'}
              </strong>{' '}
              {data.problem}
            </span>
            {data.needs ? (
              <Link to="/ai" className={cx(buttonClass(), 'ml-auto')}>
                Open AI settings
              </Link>
            ) : (
              <Button className="ml-auto" onClick={ask}>
                Try again
              </Button>
            )}
          </div>
        </Card>
      )}
      {data.status === 'done' && (
        <AiSheet
          under={
            data.marks.length > 0 ? (
              <>
                {lead}
                <div
                  role="img"
                  aria-label="Where each kind is, from the start to the end"
                  className="flex h-12 gap-2"
                >
                  {data.strip.map(({ kind, size }, n) => (
                    <span key={n} className={cx('rounded-2', BAR[kind])} style={{ flex: size }} />
                  ))}
                </div>
                <div className="flex flex-wrap gap-x-16 gap-y-4 text-note">
                  {(Object.keys(KINDS) as Kind[]).map((kind) => {
                    const many = data.marks.filter((mark) => mark.kind === kind).length;
                    return many ? (
                      <span key={kind} className="flex items-center gap-4">
                        <span aria-hidden="true" className={cx('h-14', LINE[kind])} />
                        {many} {KINDS[kind]}
                      </span>
                    ) : null;
                  })}
                </div>
                <div className="flex flex-wrap items-center gap-8">
                  {good && on && (
                    <Button
                      onClick={(event) => {
                        goToGood(event.currentTarget);
                      }}
                    >
                      Go to the first good {good.reply === null ? 'part' : 'reply'}
                    </Button>
                  )}
                  <span className="ml-auto flex min-h-28 items-center gap-8 text-note">
                    <span aria-hidden="true">Marks</span>
                    <Toggle on={on} label="Marks" onChange={setOn} />
                  </span>
                </div>
              </>
            ) : (
              lead
            )
          }
        >
          <div className="flex flex-col gap-8" role="status">
            <div className="flex items-center gap-8">
              <AiBadge />
              <strong className="text-headline leading-headline font-semibold">
                {data.verdict}
              </strong>
            </div>
            <p className="max-w-[60ch] text-prose text-pretty">{data.why}</p>
          </div>
          <p className="text-meta text-mute">
            {data.partly > 0 &&
              `Only its first ${data.partly.toLocaleString('en')} words were read, of ${data.words.toLocaleString('en')}. `}
            A model’s opinion of the words; the facts are not checked.
          </p>
        </AiSheet>
      )}
      {wrong && <Wrong>{wrong}</Wrong>}
    </section>
  );
}
