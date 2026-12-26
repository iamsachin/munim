import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useEffectEvent, useRef } from 'react';
import { Link } from 'react-router';
import { api, reason, sessionOver, type Fact, type FactPlace } from '../api/client';
import { AiBadge, Writing } from '../ui/atoms';
import { Button, buttonClass } from '../ui/Button';
import { AiSheet, Card } from '../ui/Card';
import { cx } from '../ui/cx';
import { Wrong } from '../ui/Field';
import { useReader } from './store';

// Fact check (owner's request, mocked and approved 2026-12-27): selected words, checked against
// the web by a model when the owner asks, and kept. Reading what was kept sends nothing.

/** What was checked in an item, asked for again while one is being searched for. */
export const useFacts = (item: number | undefined) =>
  useQuery({
    queryKey: ['facts', item],
    queryFn: () => api.facts(item ?? 0),
    enabled: item !== undefined,
    refetchInterval: (query) =>
      query.state.data?.some((fact) => fact.status === 'asked') ? 1000 : false,
  });

/** Has some words of an item checked, and opens the answer under them. */
export function useCheckFact() {
  const queries = useQueryClient();
  const { update } = useReader();
  return useMutation({
    mutationFn: ({ item, place }: { item: number; place: FactPlace }) => api.checkFact(item, place),
    onSuccess: async (fact, { item }) => {
      const queryKey = ['facts', item];
      // An answer still on its way says what was so before.
      await queries.cancelQueries({ queryKey });
      queries.setQueryData<Fact[]>(queryKey, (was = []) => [
        ...was.filter((one) => one.id !== fact.id && one.status !== 'failed'),
        fact,
      ]);
      update({ fact: fact.id });
    },
  });
}

/** Each verdict's sign: by its shape as well as its colour. */
const SIGN = {
  supported: ['✓', 'bg-ok'],
  contradicted: ['✕', 'bg-a3'],
  partly: ['~', 'bg-accent'],
  opinion: ['?', 'bg-mute'],
  unfound: ['?', 'bg-mute'],
  '': ['…', 'animate-pulse bg-ai motion-reduce:animate-none'],
} as const;

export function FactSign({ verdict, small }: { verdict: Fact['verdict']; small?: boolean }) {
  const [sign, tone] = SIGN[verdict];
  return (
    <span
      aria-hidden="true"
      className={cx(
        'grid shrink-0 place-items-center rounded-pill leading-none font-semibold text-bg',
        small ? 'size-14 text-label' : 'size-20 text-code',
        tone,
      )}
    >
      {sign}
    </span>
  );
}

function Sources({ sources }: { sources: Fact['sources'] }) {
  return (
    <ul className="flex flex-col gap-8">
      {sources.map(({ url, title, says }) => (
        <li key={url} className="min-w-0">
          <a
            href={url}
            target="_blank"
            rel="noreferrer"
            className="font-semibold wrap-anywhere text-ink underline decoration-dim underline-offset-4"
          >
            {title}
          </a>
          <span className="block text-meta text-mute">{says || new URL(url).hostname}</span>
        </li>
      ))}
    </ul>
  );
}

/** What was found about some words, or that it is being searched for, or why it was not. */
export function FactCard({ fact, item }: { fact: Fact; item: number }) {
  const queries = useQueryClient();
  const { update } = useReader();
  const box = useRef<HTMLDivElement>(null);
  const check = useCheckFact();
  const stop = useMutation({
    mutationFn: () => api.stopFact(fact.id),
    onSuccess: () => queries.invalidateQueries({ queryKey: ['facts', item] }),
  });
  const close = () => {
    update({ fact: undefined });
  };
  // Escape in the Stream would close the open item.
  const key = useEffectEvent((event: KeyboardEvent) => {
    if (event.key !== 'Escape') return;
    event.preventDefault();
    event.stopPropagation();
    close();
  });
  useEffect(() => {
    window.addEventListener('keydown', key, true);
    return () => {
      window.removeEventListener('keydown', key, true);
    };
  }, []);
  useEffect(() => {
    box.current?.scrollIntoView({ block: 'nearest' });
  }, [fact.status]);

  const { sources } = fact;
  const wrong = [check, stop].find((sent) => sent.isError && !sessionOver(sent.error));
  return (
    <div
      ref={box}
      role="region"
      aria-label="Fact check"
      className="flex scroll-my-16 flex-col gap-8 rounded-8 bg-bg font-sans text-base shadow-[0_18px_46px_var(--color-scrim)]"
    >
      {fact.status === 'failed' ? (
        <Card>
          <div className="flex flex-wrap items-center gap-8">
            <span role="alert" className="text-mute">
              <strong className="font-semibold text-ink">
                {fact.needs === 'model'
                  ? 'No model is chosen for this.'
                  : fact.needs === 'limit'
                    ? 'AI is paused.'
                    : 'Nothing was checked.'}
              </strong>{' '}
              {fact.problem}
            </span>
            <span className="ml-auto flex gap-8">
              {fact.needs ? (
                <Link to="/ai" className={buttonClass()}>
                  Open AI settings
                </Link>
              ) : (
                <Button
                  onClick={() => {
                    const { reply, unit, start, end, end_unit, quote } = fact;
                    check.mutate({ item, place: { reply, unit, start, end, end_unit, quote } });
                  }}
                >
                  Try again
                </Button>
              )}
              <Button onClick={close}>Close</Button>
            </span>
          </div>
        </Card>
      ) : fact.status === 'asked' ? (
        <Card>
          <div className="flex flex-col gap-16">
            <div className="flex items-center gap-8">
              <Writing />
              <strong role="status" className="font-semibold">
                Searching the web…
              </strong>
              <Button
                className="ml-auto"
                onClick={() => {
                  stop.mutate();
                  close();
                }}
              >
                Stop
              </Button>
            </div>
            {sources.length > 0 && (
              <div className="flex flex-col gap-8">
                <span className="text-sm font-semibold text-mute">Pages found so far</span>
                <Sources sources={sources} />
              </div>
            )}
          </div>
        </Card>
      ) : (
        <AiSheet
          under={
            <>
              {sources.length > 0 && <Sources sources={sources} />}
              <p className="text-meta text-mute">
                {sources.length
                  ? `A model’s reading of ${sources.length === 1 ? 'this page. Open it' : 'these pages. Open them'} before you rely on it.`
                  : 'A model’s answer, and it can be wrong.'}
              </p>
            </>
          }
        >
          <div className="flex items-center gap-8">
            <FactSign verdict={fact.verdict} />
            <strong className="text-read font-semibold">{fact.says}</strong>
            <AiBadge />
            <Button className="ml-auto" onClick={close}>
              Close
            </Button>
          </div>
          <p role="status">{fact.why}</p>
        </AiSheet>
      )}
      {wrong && <Wrong>{reason(wrong.error)}</Wrong>}
    </div>
  );
}
