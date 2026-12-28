import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useEffectEvent, useRef, useState } from 'react';
import { Link, useNavigate } from 'react-router';
import { api, reason, sessionOver, type Fact, type FactPlace } from '../api/client';
import { AiBadge, Writing } from '../ui/atoms';
import { Button, buttonClass } from '../ui/Button';
import { AiSheet, Card } from '../ui/Card';
import { cx } from '../ui/cx';
import { Wrong } from '../ui/Field';
import { AskField } from './AskField';
import { useAsk } from './queries';
import { useReader } from './store';

/** Words to put in a question: not a whole page of them. */
export const cut = (words: string) => (words.length > 120 ? `${words.slice(0, 120)}…` : words);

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

/** One of them in a book, whose pages have no signs: asked for again until it is answered. One
 * that was not kept (`id` 0) is as it came. */
export const useFact = (fact: Fact) =>
  useQuery({
    queryKey: ['fact', fact.id],
    queryFn: () => api.fact(fact.id),
    initialData: fact,
    enabled: fact.id > 0 && fact.status === 'asked',
    refetchInterval: (query) => (query.state.data?.status === 'asked' ? 1000 : false),
  }).data;

/** Where some words are: in an item or in a book. */
export type On = { item: number; book?: undefined } | { book: number; item?: undefined };

/** Has some words checked or explained, and in an item opens the answer under them. */
export function useCheckFact() {
  const queries = useQueryClient();
  const { update } = useReader();
  return useMutation({
    mutationFn: ({ on, place }: { on: On; place: FactPlace }) =>
      on.item === undefined ? api.explainInBook(on.book, place) : api.checkFact(on.item, place),
    onSuccess: async (fact, { on }) => {
      if (on.item === undefined) return;
      const queryKey = ['facts', on.item];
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

export function FactSign({ fact, small }: { fact: Fact; small?: boolean }) {
  const [sign, tone] =
    fact.kind === 'explain' && fact.status === 'done' ? ['i', 'bg-ai'] : SIGN[fact.verdict];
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

/** What an explanation says, and what can be asked after it. */
function Explained({
  fact,
  onLevel,
  onAsk,
  onClose,
}: {
  fact: Fact;
  onLevel: (level: number) => void;
  onAsk: () => void;
  onClose: () => void;
}) {
  return (
    <AiSheet
      under={
        <>
          <div className="flex flex-wrap gap-8">
            {fact.level > 0 ? (
              // It was kept: nothing is sent.
              <Button
                onClick={() => {
                  onLevel(0);
                }}
              >
                First version
              </Button>
            ) : (
              <Button
                variant="ai"
                title="Sends the words and this explanation to the model once more"
                onClick={() => {
                  onLevel(1);
                }}
              >
                Simpler
              </Button>
            )}
            <Button variant="ai" onClick={onAsk}>
              Ask more
            </Button>
          </div>
          <p className="text-meta text-mute">
            A model’s wording, and it can be wrong. The original is what counts.
          </p>
        </>
      }
    >
      <div className="flex items-center gap-8">
        <strong className="text-read font-semibold">In simple words</strong>
        <AiBadge />
        <Button className="ml-auto" onClick={onClose}>
          Close
        </Button>
      </div>
      <p role="status" className="text-read leading-prose">
        {fact.why}
      </p>
      {fact.terms.length > 0 && (
        <dl className="flex flex-col gap-4 border-t border-line pt-8">
          {fact.terms.map(({ term, means }) => (
            <div key={term}>
              <dt className="mr-8 inline font-semibold">{term}</dt>
              <dd className="inline text-mute">{means}</dd>
            </div>
          ))}
        </dl>
      )}
    </AiSheet>
  );
}

/** What was found about some words, or that it is being looked for, or why it was not. */
export function FactCard({
  fact,
  on,
  onOpen,
  onAsk,
}: {
  fact: Fact;
  on: On;
  /** In a book: shows another in its place, or none. */
  onOpen?: (fact: Fact | null) => void;
  /** In a book: asks more about the words. */
  onAsk?: () => void;
}) {
  const queries = useQueryClient();
  const { update } = useReader();
  const box = useRef<HTMLDivElement>(null);
  const check = useCheckFact();
  const ask = useAsk();
  const navigate = useNavigate();
  const [asking, setAsking] = useState(false);
  const explains = fact.kind === 'explain';
  const stop = useMutation({
    mutationFn: () => api.stopFact(fact.id),
    onSuccess: () => queries.invalidateQueries({ queryKey: ['facts', on.item] }),
  });
  const close = () => {
    if (onOpen) onOpen(null);
    else update({ fact: undefined });
  };
  const again = (level: number) => {
    const { kind, reply, unit, start, end, end_unit, quote } = fact;
    check.mutate(
      { on, place: { kind, level, reply, unit, start, end, end_unit, quote } },
      { onSuccess: (now) => onOpen?.(now) },
    );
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
      aria-label={explains ? 'Explanation' : 'Fact check'}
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
                    : explains
                      ? 'Nothing was explained.'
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
                    again(fact.level);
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
                {explains ? 'Putting it simply…' : 'Searching the web…'}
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
            {explains && (
              <div aria-hidden="true" className="flex flex-col gap-8">
                <span className="h-10 w-full rounded-4 bg-line" />
                <span className="h-10 w-4/5 rounded-4 bg-line" />
                <span className="h-10 w-3/5 rounded-4 bg-line" />
              </div>
            )}
            {sources.length > 0 && (
              <div className="flex flex-col gap-8">
                <span className="text-sm font-semibold text-mute">Pages found so far</span>
                <Sources sources={sources} />
              </div>
            )}
          </div>
        </Card>
      ) : explains ? (
        <Explained
          fact={fact}
          onLevel={again}
          onClose={close}
          onAsk={
            onAsk ??
            (() => {
              setAsking(true);
            })
          }
        />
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
            <FactSign fact={fact} />
            <strong className="text-read font-semibold">{fact.says}</strong>
            <AiBadge />
            <Button className="ml-auto" onClick={close}>
              Close
            </Button>
          </div>
          <p role="status">{fact.why}</p>
        </AiSheet>
      )}
      {asking && on.item !== undefined && (
        <div className="px-16 pb-16">
          <AskField
            label="Ask about these words"
            start={`What does “${cut(fact.quote)}” mean here?`}
            onAsk={(question) => {
              if (!question.trim() || !ask(question, 'Open item', on.item)) return false;
              void navigate('/ask');
              return true;
            }}
          />
        </div>
      )}
      {wrong && <Wrong>{reason(wrong.error)}</Wrong>}
    </div>
  );
}
