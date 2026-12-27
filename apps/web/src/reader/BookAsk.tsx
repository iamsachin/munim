import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useRef, useState } from 'react';
import { api, reason, type BookAsk, type BookDetail } from '../api/client';
import { removeLater, useHidden } from '../shell/Undo';
import { AiBadge, SectionLabel, Writing } from '../ui/atoms';
import { Button } from '../ui/Button';
import { AiSheet } from '../ui/Card';
import { SuggestChip } from '../ui/Chip';
import { CITE } from '../ui/CitationRow';
import { cx } from '../ui/cx';
import { Wrong } from '../ui/Field';
import { ErrorState, LoadingRows } from '../ui/States';
import { Toggle } from '../ui/Toggle';
import { AskField } from './AskField';
import { pageAt } from './book';

/** Words in the book to be led to and marked. */
export interface Passage {
  unit: number;
  start: number;
  end: number;
}
/** A question begun by selecting words, to be finished and sent: its text, and where they are. */
export interface Begun {
  question: string;
  unit: number;
  /** How many were begun: the same words selected again begin it again. */
  times: number;
}

const GENERAL = 'From general knowledge:';
const READY = ['What has happened so far?', 'Who is who so far?', 'Explain this page'];

function Exchange({ asked, onPassage }: { asked: BookAsk; onPassage: (at: Passage) => void }) {
  const lead = ({ unit, char, quote }: BookAsk['cites'][number]) => {
    onPassage({ unit, start: char, end: char + quote.length });
  };
  return (
    <>
      <p className="max-w-4/5 self-end rounded-8 bg-card px-16 py-8">{asked.question}</p>
      {asked.answer ? (
        <AiSheet
          under={
            asked.cites.length > 0 && (
              <>
                <SectionLabel>From the book</SectionLabel>
                {asked.cites.map((cite, n) => (
                  <button
                    key={n}
                    type="button"
                    onClick={() => {
                      lead(cite);
                    }}
                    className="-mx-8 grid cursor-pointer grid-cols-[20px_minmax(0,1fr)] gap-8 rounded-5 px-8 py-4 text-left hover:bg-card"
                  >
                    <span className={cx(CITE, 'self-start')}>{n + 1}</span>
                    <span className="flex flex-col gap-2">
                      {cite.quote && <span className="text-pretty">“{cite.quote}”</span>}
                      <span className="truncate text-meta text-mute">
                        Page {pageAt(cite.at)}
                        {cite.chapter && ` · ${cite.chapter}`}
                      </span>
                    </span>
                  </button>
                ))}
              </>
            )
          }
        >
          <div className="flex items-center gap-8">
            <AiBadge />
            <span className="text-code text-mute">
              {typeof asked.upto === 'number'
                ? `From the book up to page ${String(pageAt(asked.upto))}`
                : 'From the whole book'}
            </span>
            {asked.status === 'pending' && <Writing />}
          </div>
          {asked.answer
            .split('\n')
            .filter((line) => line.trim())
            .map((line, n) => (
              <p
                key={n}
                className={cx(
                  'leading-prose text-pretty',
                  // The model's own knowledge cites nothing, so it stands apart from what does.
                  line.startsWith(GENERAL) && 'border-t border-dashed border-dim pt-8',
                )}
              >
                {line.split(/(\[\d+\])/).map((piece, k) => {
                  const number = Number(/^\[(\d+)\]$/.exec(piece)?.[1]);
                  const cite = asked.cites[number - 1];
                  return cite ? (
                    <button
                      key={k}
                      type="button"
                      aria-label={`Source ${String(number)}`}
                      onClick={() => {
                        lead(cite);
                      }}
                      className={cx(CITE, 'cursor-pointer hover:bg-ai hover:text-bg')}
                    >
                      {number}
                    </button>
                  ) : (
                    piece
                  );
                })}
              </p>
            ))}
        </AiSheet>
      ) : asked.problem ? (
        <p className="leading-prose text-pretty">{asked.problem}</p>
      ) : (
        <p role="status" className="flex items-center gap-8 text-mute">
          <Writing /> Waiting for the answer.
        </p>
      )}
    </>
  );
}

/**
 * Questions about the open book, answered by the model chosen for Ask from passages of it. It
 * uses the book only as far as the owner has read, unless they switch that off (owner's
 * choice, 2026-12-27).
 */
export function AskBook({
  book,
  upto,
  unit,
  begun,
  onPassage,
}: {
  book: BookDetail;
  /** The letters of the book up to the end of the page on screen. */
  upto: number;
  /** The unit the page begins with. */
  unit: number;
  begun: Begun | null;
  onPassage: (at: Passage) => void;
}) {
  const queries = useQueryClient();
  const key = ['book-asks', book.id];
  const gone = useHidden().has(`book-asks:${String(book.id)}`);
  const asks = useQuery({
    queryKey: key,
    queryFn: () => api.bookAsks(book.id),
    // While an answer is being written its words are seen as they arrive.
    refetchInterval: (query) =>
      query.state.data?.some((asked) => asked.status === 'pending') ? 400 : false,
  });
  const [safe, setSafe] = useState(true);
  const send = useMutation({
    mutationFn: (asked: { question: string; unit: number }) =>
      api.askBook(book.id, { ...asked, upto: safe ? upto : null }),
    onSuccess: (list) => {
      queries.setQueryData(key, list);
    },
  });
  const ask = (question: string) => {
    if (!question.trim()) return false;
    send.mutate({
      question: question.trim(),
      // About the words it was begun with, if it still is, and otherwise about the page.
      unit: begun && question.includes(begun.question.slice(0, 20)) ? begun.unit : unit,
    });
    return true;
  };
  const all = gone ? [] : (asks.data ?? []);
  const last = all.at(-1);
  const foot = useRef<HTMLDivElement>(null);
  // The latest is in view when it is asked, and again when its answer has come.
  useEffect(() => {
    foot.current?.scrollIntoView({ block: 'end' });
  }, [last?.id, last?.status]);

  return (
    <>
      <div className="flex min-h-0 flex-1 flex-col gap-16 overflow-y-auto p-16">
        {asks.isPending && <LoadingRows what="what was asked" rows={3} />}
        {asks.isError && <ErrorState what="what was asked" onRetry={() => void asks.refetch()} />}
        {asks.isSuccess && all.length === 0 && (
          <p className="text-mute">Answers come from the book, and say on which page.</p>
        )}
        {all.map((asked) => (
          <Exchange key={asked.id} asked={asked} onPassage={onPassage} />
        ))}
        <div className="flex flex-wrap gap-8">
          {READY.map((question) => (
            <SuggestChip
              key={question}
              onClick={() => {
                ask(question);
              }}
            >
              {question}
            </SuggestChip>
          ))}
        </div>
        {all.length > 0 && last?.status !== 'pending' && (
          <div>
            <Button
              danger
              onClick={() => {
                removeLater('Questions removed', [`book-asks:${String(book.id)}`], async () => {
                  await api.forgetBookAsks(book.id);
                  await queries.invalidateQueries({ queryKey: key });
                });
              }}
            >
              Remove these questions
            </Button>
          </div>
        )}
        <div ref={foot} />
      </div>
      <div className="flex flex-col gap-8 border-t border-line p-16">
        <div className="flex items-center gap-16">
          <Toggle on={safe} label="No spoilers" onChange={setSafe} />
          <span className="flex flex-col">
            No spoilers
            <span className="text-meta text-mute">
              {safe
                ? `Only up to page ${String(pageAt(upto))}, where you are`
                : 'The whole book may be used'}
            </span>
          </span>
        </div>
        <Wrong>{send.isError && reason(send.error)}</Wrong>
        <AskField
          // Begun afresh by each selection.
          key={begun?.times}
          id="book-ask"
          label="Ask about this book"
          start={begun?.question}
          onAsk={ask}
        />
        <p className="text-meta text-mute">
          Sends the passages that fit the question, about 5,000 tokens. One about the whole story
          sends up to 15,000.
        </p>
      </div>
    </>
  );
}
