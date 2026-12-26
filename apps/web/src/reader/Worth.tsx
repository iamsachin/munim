import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useRef, useState, type ReactNode } from 'react';
import { Link } from 'react-router';
import { api, reason, sessionOver, type Worth, type WorthOf } from '../api/client';
import { AiBadge } from '../ui/atoms';
import { Button, buttonClass } from '../ui/Button';
import { Card } from '../ui/Card';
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
    if (at)
      at.judged = [...(at.judged ?? []), { range: [start, end], kind, why, named: !at.judged }];
  }
  return out;
}

/** What each kind looks like in the text: by its line or its fill, never by colour alone. */
export const LOOK: Record<Kind, string> = {
  good: 'bg-transparent text-inherit underline decoration-ok decoration-2 underline-offset-4',
  fluff: 'bg-transparent text-mute',
  selling:
    'bg-transparent text-inherit underline decoration-a4 decoration-2 decoration-dashed underline-offset-4',
  low: 'rounded-2 bg-low text-inherit',
};

/**
 * A passage a model marked. Its reason shows when it is pointed at or has the keyboard. Both the
 * reason and the name beside a wide text are drawn by CSS, so that the text keeps its own
 * characters and a highlight in it stays where it was made.
 */
export function Judged({
  kind,
  why,
  first,
  named,
  children,
}: {
  kind: Kind;
  why: string;
  /** Whether this is where the passage begins: a link or a highlight in it cuts it in pieces. */
  first: boolean;
  /** Whether its name stands beside the text. */
  named: boolean;
  children: ReactNode;
}) {
  return (
    <mark
      data-judged={kind}
      data-name={first && named ? KINDS[kind] : undefined}
      data-why={`${KINDS[kind]}: ${why}`}
      aria-description={`${KINDS[kind]}: ${why}`}
      // The keyboard reaches the reason as the pointer does.
      // eslint-disable-next-line jsx-a11y/no-noninteractive-tabindex
      tabIndex={first ? 0 : undefined}
      className={cx('judged', LOOK[kind])}
    >
      {children}
    </mark>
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
    .closest('[role=dialog], aside, article, main')
    ?.querySelector<HTMLElement>('[data-judged=good][tabindex]');
  mark?.scrollIntoView({ block: 'center' });
  mark?.focus({ preventScroll: true });
}

/** The answer, above the text it is about: or why there is none, or that it is on its way. */
export function WorthCard({ worth }: { worth: AskedWorth }) {
  const { data, on, setOn, ask, stop, wrong } = worth;
  if (!data || data.status === 'none' || data.status === 'ready') {
    return wrong ? <Wrong>{wrong}</Wrong> : null;
  }
  const good = data.marks.find((mark) => mark.kind === 'good');
  return (
    <Card tone="ai" aria-label="Is it worth reading" data-worth className="gap-16">
      {data.status === 'asked' && (
        <>
          <div className="flex flex-col gap-8" role="status">
            <div className="flex items-center gap-8">
              <AiBadge />
              <strong className="font-semibold">
                Reading {data.words.toLocaleString('en')} words…
              </strong>
            </div>
            <span className="text-mute">
              You can go on reading. The marks appear when it is done.
            </span>
          </div>
          <Button className="self-start" onClick={stop}>
            Stop
          </Button>
        </>
      )}
      {data.status === 'failed' && (
        <>
          <div className="flex flex-col gap-8" role="alert">
            <div className="flex items-center gap-8">
              <AiBadge />
              <strong className="font-semibold">
                {data.needs === 'model'
                  ? 'No model is chosen for this'
                  : data.needs === 'limit'
                    ? 'AI is paused'
                    : 'Nothing was marked'}
              </strong>
            </div>
            <span className="text-mute">{data.problem}</span>
          </div>
          {data.needs ? (
            <Link to="/ai" className={cx(buttonClass(), 'self-start')}>
              Open AI settings
            </Link>
          ) : (
            <Button className="self-start" onClick={ask}>
              Try again
            </Button>
          )}
        </>
      )}
      {data.status === 'done' && (
        <>
          <div className="flex flex-col gap-8" role="status">
            <div className="flex flex-wrap items-center gap-8">
              <AiBadge />
              <strong className="text-headline leading-headline font-semibold">
                {data.verdict}
              </strong>
              <span className="text-mute">{data.lead}</span>
            </div>
            <p className="max-w-[60ch] text-prose text-pretty">{data.why}</p>
          </div>
          {good && on && (
            <Button
              variant="primary"
              compact
              className="self-start"
              onClick={(event) => {
                goToGood(event.currentTarget);
              }}
            >
              Go to the first good {good.reply === null ? 'part' : 'reply'}
            </Button>
          )}
          {data.marks.length > 0 && (
            <div className="flex flex-col gap-8">
              <div
                role="img"
                aria-label="Where each kind is, from the start to the end"
                className="flex h-12 gap-2"
              >
                {data.strip.map(({ kind, size }, n) => (
                  <span key={n} className={cx('rounded-2', BAR[kind])} style={{ flex: size }} />
                ))}
              </div>
              <div
                aria-hidden="true"
                className="flex justify-between text-meta leading-none text-mute"
              >
                <span>Start</span>
                <span>End</span>
              </div>
              <div className="flex flex-wrap items-center gap-x-16 gap-y-8 text-note">
                {(Object.keys(KINDS) as Kind[]).map((kind) => {
                  const many = data.marks.filter((mark) => mark.kind === kind).length;
                  return many ? (
                    <span key={kind}>
                      {many}{' '}
                      <span className={cx(LOOK[kind], kind === 'low' && 'px-4')}>
                        {KINDS[kind]}
                      </span>
                    </span>
                  ) : null;
                })}
                <span className="ml-auto flex min-h-28 items-center gap-8">
                  <span aria-hidden="true">Marks</span>
                  <Toggle on={on} label="Marks" onChange={setOn} />
                </span>
              </div>
            </div>
          )}
          <p className="text-meta text-mute">
            {data.partly > 0 &&
              `Only its first ${data.partly.toLocaleString('en')} words were read, of ${data.words.toLocaleString('en')}. `}
            A model’s opinion of the words; the facts are not checked. Kept, so opening this again
            costs nothing.
          </p>
        </>
      )}
      {wrong && <Wrong>{wrong}</Wrong>}
    </Card>
  );
}
