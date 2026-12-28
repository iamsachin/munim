import { useQueryClient } from '@tanstack/react-query';
import { useEffect, useEffectEvent, useState, type MouseEvent } from 'react';
import { useTheme } from '../settings';
import { useKeys } from '../shell/keys';
import { Button, buttonClass } from '../ui/Button';
import { cx } from '../ui/cx';
import { reason, sessionOver, type Fact, type ItemDetail } from '../api/client';
import { colourNow } from './colour';
import { FactCard, useCheckFact, useFact } from './Facts';
import { openHighlight } from './HighlightCard';
import { CopyQuote } from './Highlights';
import { LookUp } from './LookUp';
import { useAddHighlight } from './queries';
import { TEXTS } from './units';

type Pending = Parameters<ReturnType<typeof useAddHighlight>['mutate']>[0];

const elementOf = (node: Node | null | undefined) =>
  node instanceof Element ? node : (node?.parentElement ?? null);

const textOf = (node: Node | null) => elementOf(node)?.closest<HTMLElement>(TEXTS);
const nameOf = ({ dataset }: HTMLElement) =>
  [
    dataset.highlightItem,
    dataset.highlightReply,
    dataset.highlightAsk,
    dataset.highlightDigest,
    dataset.highlightBook,
  ].join(' ');
const bare = (words: string) => words.replace(/\s+/g, '');

/**
 * What is selected of one text: from a place in a unit to a place in the same or a later one,
 * and the words, each unit's on a line of its own. Nothing if it begins or ends outside it.
 */
function passageOf(range: Range, text: HTMLElement) {
  // One text may be drawn in parts: a video's description apart from its transcript.
  const parts = [...document.querySelectorAll<HTMLElement>(TEXTS)].filter(
    (part) => nameOf(part) === nameOf(text),
  );
  /** How far into a unit a place is: the length of the text before it. */
  const into = (unit: HTMLElement, node: Node, offset: number) => {
    const before = document.createRange();
    before.selectNodeContents(unit);
    before.setEnd(node, offset);
    return before.toString().length;
  };
  const pieces = parts
    .flatMap((part) => [...part.querySelectorAll<HTMLElement>('[data-unit]')])
    .filter((unit) => range.intersectsNode(unit))
    .map((unit) => {
      const own = unit.textContent;
      const { startContainer: from, startOffset, endContainer: to, endOffset } = range;
      const start = unit.contains(from) ? into(unit, from, startOffset) : 0;
      const end = unit.contains(to) ? into(unit, to, endOffset) : own.length;
      return { unit: Number(unit.dataset.unit), start, words: own.slice(start, end) };
    });
  while (pieces.length && !pieces[0]?.words.trim()) pieces.shift();
  while (pieces.length && !pieces.at(-1)?.words.trim()) pieces.pop();
  const [first, last] = [pieces[0], pieces.at(-1)];
  if (!first || !last) return null;
  const end = last.start + last.words.trimEnd().length;
  const start = first.start + (first.words.length - first.words.trimStart().length);
  const quote = pieces
    .map(({ words }) => words)
    .join('\n')
    .trim();
  // Three presses select a paragraph and end at the start of whatever follows it.
  const within = parts.some((part) => part === textOf(range.endContainer));
  if (!within && bare(range.toString()) !== bare(quote)) return null;
  return { unit: first.unit, start, end, end_unit: last === first ? null : last.unit, quote };
}

/**
 * A "Highlight" button that appears above text selected in an item's text, in an answer or in
 * a digest: part of one unit (a paragraph, a heading, a list item), or several in a row. Pressing it, or the h key, saves
 * the selection as a highlight, by where it is: the item or the answer, the unit, and the
 * characters within the unit. In an item's text there is "Fact check" beside it, which nothing
 * but a press starts: it costs the owner money.
 */
export function SelectionHighlight({
  onAsk,
}: {
  /** In an open book: asks about the words. There is then a note, a dictionary and Ask beside
   * the first button, and no Fact check (owner's choice, 2026-12-27). */
  onAsk?: (words: string, unit: number) => void;
}) {
  const add = useAddHighlight();
  const { theme } = useTheme();
  const queries = useQueryClient();
  const check = useCheckFact();
  const [found, setFound] = useState<{
    top: number;
    left: number;
    entry: Pending;
    /** Whether it can be highlighted: not inside words that already are. */
    fresh: boolean;
    /** The item it can be checked in, if any. */
    item: number | null;
    /** Where the words end, for what opens under them. */
    bottom: number;
  } | null>(null);

  // The word whose meaning is shown.
  const [looked, setLooked] = useState<string | null>(null);
  // The explanation of a book's words, and which words those are.
  const [explained, setExplained] = useState<Fact | null>(null);

  const read = useEffectEvent(() => {
    const selection = document.getSelection();
    const range = selection?.rangeCount ? selection.getRangeAt(0) : null;
    const text = elementOf(range?.startContainer)?.closest<HTMLElement>(TEXTS);
    const place = range && text && passageOf(range, text);
    // Not inside words that are already highlighted: that would store a second, redundant one.
    const inHighlight = elementOf(range?.commonAncestorContainer)?.closest(
      'mark:not([data-found], [data-lined])',
    );
    const id = Number(text?.dataset.highlightItem);
    // A post of X is not sent to be checked (CLAUDE.md, X).
    const isX = queries
      .getQueriesData<ItemDetail>({ queryKey: ['item', id] })
      .some(([, open]) => open?.source === 'X');
    const item = id && !isX ? id : null;
    if (!place || (inHighlight && !item && !onAsk)) {
      setFound(null);
      setLooked(null);
      setExplained(null);
      return;
    }
    if (check.isError) check.reset();
    if (looked !== null && looked !== place.quote) setLooked(null);
    if (explained && explained.quote !== place.quote) setExplained(null);
    const box = range.getBoundingClientRect();
    setFound({
      // One that began above what is in view keeps its buttons in view.
      top: Math.max(box.top, 80),
      left: box.left + box.width / 2,
      bottom: box.bottom,
      fresh: !inHighlight,
      item,
      entry: {
        colour: colourNow(),
        of: text.dataset.highlightBook
          ? `books/${text.dataset.highlightBook}`
          : text.dataset.highlightDigest
            ? `digests/${text.dataset.highlightDigest}`
            : text.dataset.highlightAsk
              ? `asks/${text.dataset.highlightAsk}`
              : `items/${text.dataset.highlightItem ?? ''}`,
        reply: text.dataset.highlightReply ? Number(text.dataset.highlightReply) : null,
        ...place,
      },
    });
  });

  useEffect(() => {
    document.addEventListener('selectionchange', read);
    // Capture, because the lists scroll, not the page.
    document.addEventListener('scroll', read, true);
    return () => {
      document.removeEventListener('selectionchange', read);
      document.removeEventListener('scroll', read, true);
    };
  }, []);

  const done = () => {
    document.getSelection()?.removeAllRanges();
    setFound(null);
    setLooked(null);
    setExplained(null);
  };
  const save = () => {
    if (!found) return;
    add.mutate(found.entry);
    done();
  };
  /** Highlights the words and opens their card, where the note is written. */
  const note = () => {
    if (!found) return;
    add.mutate(found.entry, {
      onSuccess: (made) => {
        openHighlight(made);
      },
    });
    done();
  };
  useKeys({ h: save }, theme.shortcuts === 'On' && found?.fresh === true);
  // Escape puts away what is open here first, and only then what lies under it.
  const escape = useEffectEvent((event: KeyboardEvent) => {
    if (event.key !== 'Escape' || !found) return;
    event.preventDefault();
    done();
  });
  useEffect(() => {
    document.addEventListener('keydown', escape, true);
    return () => {
      document.removeEventListener('keydown', escape, true);
    };
  }, []);

  if (!found) return null;
  const { item, entry } = found;
  // Pressing a button must not take the selection away.
  const stay = (e: MouseEvent) => {
    e.preventDefault();
  };
  const ask = () => {
    onAsk?.(entry.quote, entry.unit);
    done();
  };
  /** Has the words checked or explained. In an item the answer opens under them; in a book it
   * is shown here. */
  const askOf = (kind: 'fact' | 'explain') => {
    const { reply, unit, start, end, end_unit, quote } = entry;
    const book = /^books\/(\d+)$/.exec(entry.of)?.[1];
    if (item === null && !book) return;
    check.mutate(
      {
        on: item === null ? { book: Number(book) } : { item },
        place: { kind, level: 0, reply, unit, start, end, end_unit, quote },
      },
      {
        onSuccess: (fact) => {
          if (item === null) setExplained(fact);
          else document.getSelection()?.removeAllRanges();
        },
      },
    );
  };
  const explain = (
    <Button
      variant="ai"
      title="Sends these words, their paragraph and the title to the model chosen for Explain"
      disabled={check.isPending}
      onMouseDown={stay}
      onClick={() => {
        askOf('explain');
      }}
    >
      Explain
    </Button>
  );
  if (looked !== null || explained) {
    // Under the word, or over it where there is no room below.
    const over = found.bottom + 330 > window.innerHeight;
    return (
      // eslint-disable-next-line jsx-a11y/no-static-element-interactions
      <div
        style={{
          top: over ? found.top - 6 : found.bottom + 6,
          left: Math.max(8, Math.min(found.left - 180, window.innerWidth - 368)),
        }}
        onMouseDown={stay}
        className={cx('fixed z-10', over && '-translate-y-full')}
      >
        {explained ? (
          <div className="w-360">
            <BookExplained
              key={explained.id}
              fact={explained}
              book={Number(entry.of.split('/')[1])}
              onOpen={setExplained}
              onAsk={ask}
            />
          </div>
        ) : (
          looked !== null && <LookUp word={looked} onAsk={ask} />
        )}
      </div>
    );
  }
  const word = /^[\p{L}\p{M}’'-]+$/u.test(entry.quote);
  return (
    <div
      // Follows the selection, so its position is computed, not a design value.
      style={{ top: found.top - 6, left: found.left }}
      className="fixed z-10 flex -translate-x-1/2 -translate-y-full flex-col items-center gap-4"
    >
      {check.isError && !sessionOver(check.error) && (
        <span role="alert" className="rounded-5 bg-card px-8 py-4 text-note text-ink">
          {reason(check.error)}
        </span>
      )}
      <div className="flex gap-4">
        {found.fresh && (
          <button
            type="button"
            // Keep the selection when the button is pressed.
            onMouseDown={(e) => {
              e.preventDefault();
            }}
            onClick={save}
            className={buttonClass({ variant: 'primary', compact: true })}
          >
            Highlight
          </button>
        )}
        {onAsk && (
          // On a ground of their own: they lie over the page's words.
          // eslint-disable-next-line jsx-a11y/no-static-element-interactions
          <div onMouseDown={stay} className="flex gap-4 rounded-5 bg-panel">
            {found.fresh && <Button onClick={note}>Note</Button>}
            {word ? (
              <Button
                onClick={() => {
                  setLooked(entry.quote);
                }}
              >
                Look up
              </Button>
            ) : (
              <CopyQuote quote={entry.quote} />
            )}
            {explain}
            <Button variant="ai" aria-label="Ask about these words" onClick={ask}>
              Ask
            </Button>
          </div>
        )}
        {item !== null && explain}
        {item !== null && (
          <button
            type="button"
            title="Sends these words and the title to the model chosen for Fact check, which searches the web"
            disabled={check.isPending}
            onMouseDown={(e) => {
              e.preventDefault();
            }}
            onClick={() => {
              askOf('fact');
            }}
            className={buttonClass({ variant: 'ai' })}
          >
            Fact check
          </button>
        )}
      </div>
    </div>
  );
}

/** The explanation of words in a book, asked for again until it is here. */
function BookExplained({
  fact,
  book,
  onOpen,
  onAsk,
}: {
  fact: Fact;
  book: number;
  onOpen: (fact: Fact | null) => void;
  onAsk: () => void;
}) {
  return <FactCard fact={useFact(fact)} on={{ book }} onOpen={onOpen} onAsk={onAsk} />;
}
