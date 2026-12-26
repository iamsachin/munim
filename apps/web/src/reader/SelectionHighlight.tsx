import { useQueryClient } from '@tanstack/react-query';
import { useEffect, useEffectEvent, useState } from 'react';
import { useTheme } from '../settings';
import { useKeys } from '../shell/keys';
import { buttonClass } from '../ui/Button';
import { reason, sessionOver, type ItemDetail } from '../api/client';
import { useCheckFact } from './Facts';
import { useAddHighlight } from './queries';
import { TEXTS } from './units';

type Pending = Parameters<ReturnType<typeof useAddHighlight>['mutate']>[0];

const elementOf = (node: Node | null | undefined) =>
  node instanceof Element ? node : (node?.parentElement ?? null);

/**
 * A "Highlight" button that appears above text selected inside one unit of an item's text (a
 * paragraph, a heading, a list item) or of an answer (a line). Pressing it, or the h key, saves
 * the selection as a highlight, by where it is: the item or the answer, the unit, and the
 * characters within the unit. In an item's text there is "Fact check" beside it, which nothing
 * but a press starts: it costs the owner money.
 */
export function SelectionHighlight() {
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
  } | null>(null);

  const read = useEffectEvent(() => {
    const selection = document.getSelection();
    const range = selection?.rangeCount ? selection.getRangeAt(0) : null;
    const selected = range?.toString() ?? '';
    const quote = selected.trim();
    const unit = elementOf(range?.startContainer)?.closest<HTMLElement>('[data-unit]');
    const text = unit?.closest<HTMLElement>(TEXTS);
    // The whole selection must sit inside one unit, and not inside text that is already
    // highlighted: that would store a second, redundant highlight.
    const inOneUnit = elementOf(range?.endContainer)?.closest('[data-unit]') === unit;
    const inHighlight = elementOf(range?.commonAncestorContainer)?.closest(
      'mark:not([data-found], [data-lined])',
    );
    const id = Number(text?.dataset.highlightItem);
    // A post of X is not sent to be checked (CLAUDE.md, X).
    const isX = queries
      .getQueriesData<ItemDetail>({ queryKey: ['item', id] })
      .some(([, open]) => open?.source === 'X');
    const item = id && !isX ? id : null;
    if (!range || !quote || !unit || !text || !inOneUnit || (inHighlight && !item)) {
      setFound(null);
      return;
    }
    if (check.isError) check.reset();
    // How far into the unit the selection starts: the length of the text before it.
    const before = document.createRange();
    before.selectNodeContents(unit);
    before.setEnd(range.startContainer, range.startOffset);
    const start = before.toString().length + (selected.length - selected.trimStart().length);
    const box = range.getBoundingClientRect();
    setFound({
      top: box.top,
      left: box.left + box.width / 2,
      fresh: !inHighlight,
      item,
      entry: {
        of: text.dataset.highlightDigest
          ? `digests/${text.dataset.highlightDigest}`
          : text.dataset.highlightAsk
            ? `asks/${text.dataset.highlightAsk}`
            : `items/${text.dataset.highlightItem ?? ''}`,
        reply: text.dataset.highlightReply ? Number(text.dataset.highlightReply) : null,
        unit: Number(unit.dataset.unit),
        start,
        end: start + quote.length,
        quote,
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

  const save = () => {
    if (!found) return;
    add.mutate(found.entry);
    document.getSelection()?.removeAllRanges();
    setFound(null);
  };
  useKeys({ h: save }, theme.shortcuts === 'On' && found?.fresh === true);

  if (!found) return null;
  const { item, entry } = found;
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
        {item !== null && (
          <button
            type="button"
            title="Sends these words and the title to the model chosen for Fact check, which searches the web"
            disabled={check.isPending}
            onMouseDown={(e) => {
              e.preventDefault();
            }}
            onClick={() => {
              const { reply, unit, start, end, quote } = entry;
              check.mutate(
                { item, place: { reply, unit, start, end, quote } },
                {
                  onSuccess: () => {
                    document.getSelection()?.removeAllRanges();
                  },
                },
              );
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
