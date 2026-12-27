import { useEffect, useEffectEvent, useReducer, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import type { Highlight } from '../api/client';
import { Button } from '../ui/Button';
import { Field } from '../ui/Field';
import { TextArea } from '../ui/Input';
import { CopyQuote } from './Highlights';
import { Ink } from './Pencil';
import { ColourDots } from '../ui/atoms';
import { keepColour } from './colour';
import {
  useColourHighlight,
  useHighlights,
  useNoteHighlight,
  useRemoveHighlight,
  useTagHighlight,
} from './queries';
import { Tags } from './Tags';
import { highlightAt, TEXTS } from './units';

/** The words of a highlight in a text, or the sign or the note beside them, or nothing if what was pressed is not in one. */
const markOf = (target: EventTarget | null) =>
  target instanceof Element
    ? target.closest<HTMLElement>('mark[data-pressable], [data-highlight-id]')
    : null;

// What opens the card, while there is one to open.
let opener: ((mark: HTMLElement) => void) | undefined;

/** Opens the card of a highlight just made, to write its note, once its words are marked. */
export function openHighlight(h: Highlight, frames = 60) {
  const marks = document.querySelectorAll<HTMLElement>(
    `[data-unit="${String(h.unit)}"] mark[data-pressable]`,
  );
  const mark = [...marks].find((one) => pressedIn(one, [h]));
  if (mark) opener?.(mark);
  else if (frames > 0) {
    requestAnimationFrame(() => {
      openHighlight(h, frames - 1);
    });
  }
}

/**
 * A highlight pressed in the text it was made in opens a card under it (owner's request,
 * mocked and approved 2026-12-25): its note, its tags, Copy and Remove. One listener for the
 * whole page, as for links, so any text with highlights in it has this.
 */
export function HighlightCards() {
  const [pressed, setPressed] = useState<HTMLElement | null>(null);
  useEffect(() => {
    opener = setPressed;
    const press = (event: MouseEvent) => {
      const mark = markOf(event.target);
      // Words being selected across a highlight are not a press of it.
      if (mark && document.getSelection()?.isCollapsed !== false) setPressed(mark);
    };
    const key = (event: KeyboardEvent) => {
      const mark = markOf(event.target);
      if (!mark || (event.key !== 'Enter' && event.key !== ' ')) return;
      event.preventDefault();
      event.stopPropagation();
      setPressed(mark);
    };
    document.addEventListener('click', press);
    document.addEventListener('keydown', key, true);
    return () => {
      opener = undefined;
      document.removeEventListener('click', press);
      document.removeEventListener('keydown', key, true);
    };
  }, []);
  return (
    pressed && (
      <HighlightCard
        mark={pressed}
        onClose={() => {
          setPressed(null);
        }}
      />
    )
  );
}

function HighlightCard({ mark, onClose }: { mark: HTMLElement; onClose: () => void }) {
  const highlights = useHighlights();
  const setNoteOf = useNoteHighlight();
  const setTagsOf = useTagHighlight();
  const setColourOf = useColourHighlight();
  const remove = useRemoveHighlight();
  const box = useRef<HTMLDivElement>(null);
  // Undefined until the owner types: until then the note is what is kept.
  const [typed, setTyped] = useState<string>();
  const [, moved] = useReducer((n: number) => n + 1, 0);

  const h = highlights.data && pressedIn(mark, highlights.data);
  const changed = typed !== undefined && typed.trim() !== h?.note;

  const away = useEffectEvent((event: Event) => {
    // A note half written is not thrown away by a press elsewhere: only Escape does that.
    if (!changed && !box.current?.contains(event.target as Node)) onClose();
  });
  const key = useEffectEvent((event: KeyboardEvent) => {
    // While it is open the keys are its own (Escape in the Stream closes the open item).
    event.stopPropagation();
    // Which the field itself therefore never hears of: Enter saves, Shift with it is a new line.
    if (event.key === 'Enter' && !event.shiftKey && !event.isComposing) {
      if (!(event.target instanceof HTMLTextAreaElement)) return;
      event.preventDefault();
      event.target.form?.requestSubmit();
    }
    if (event.key !== 'Escape') return;
    event.preventDefault();
    mark.focus();
    onClose();
  });
  useEffect(() => {
    window.addEventListener('pointerdown', away);
    window.addEventListener('keydown', key, true);
    window.addEventListener('scroll', moved, true);
    window.addEventListener('resize', moved);
    return () => {
      window.removeEventListener('pointerdown', away);
      window.removeEventListener('keydown', key, true);
      window.removeEventListener('scroll', moved, true);
      window.removeEventListener('resize', moved);
    };
  }, []);

  const found = h !== undefined;
  useEffect(() => {
    if (found) box.current?.querySelector('textarea')?.focus({ preventScroll: true });
  }, [found]);

  if (!h) return null;
  // Under the highlight, or above it where there is no room below. It follows the words, so
  // its place is computed, not a design value.
  const at = mark.getBoundingClientRect();
  const tall = h.ink ? 380 : 250;
  const above = at.bottom + tall > window.innerHeight && at.top > tall;
  const place = {
    left: Math.max(8, Math.min(at.left, window.innerWidth - 368)),
    top: above ? at.top - 4 : at.bottom + 4,
  };
  // Drawn in the part of the page the words are in, so it belongs to the same landmark.
  return createPortal(
    <div
      ref={box}
      role="dialog"
      aria-label="Highlight"
      style={place}
      className={`fixed z-10 flex w-360 flex-col gap-16 rounded-8 border border-line bg-panel p-16 text-body ${above ? '-translate-y-full' : ''}`}
    >
      <form
        id="highlight-note"
        onSubmit={(e) => {
          e.preventDefault();
          setNoteOf.mutate({ id: h.id, note: typed ?? h.note });
          onClose();
        }}
      >
        {h.ink && (
          <div className="mb-16 max-h-160 overflow-y-auto rounded-5 bg-card p-8">
            <Ink ink={h.ink} words={h.note} />
          </div>
        )}
        <Field
          label="Note"
          hint={
            h.ink
              ? 'Read from your handwriting. Changing the words leaves the ink as it is.'
              : h.note && h.how === 'spoken' && 'Written down from your voice.'
          }
        >
          <TextArea
            rows={h.how === 'spoken' ? 3 : 2}
            value={typed ?? h.note}
            onChange={(e) => {
              setTyped(e.target.value);
            }}
          />
        </Field>
      </form>
      {h.kind === 'highlight' && (
        <ColourDots
          label="Colour"
          value={h.colour}
          onPick={(colour) => {
            keepColour(colour);
            setColourOf.mutate({ id: h.id, colour });
          }}
        />
      )}
      <Tags
        tags={h.tags}
        of="this highlight"
        onChange={(tags) => {
          setTagsOf.mutate({ id: h.id, tags });
        }}
      />
      <div className="flex items-center gap-8">
        <Button type="submit" form="highlight-note" variant="primary" compact>
          Save note
        </Button>
        {h.quote && <CopyQuote quote={h.quote} />}
        <Button
          danger
          className="ml-auto"
          onClick={() => {
            remove.mutate(h.id);
            onClose();
          }}
        >
          Remove highlight
        </Button>
      </div>
    </div>,
    mark.closest('dialog, main, aside') ?? document.body,
  );
}

/** Which highlight the marked words belong to, told from where they are in the text. */
function pressedIn(mark: HTMLElement, all: readonly Highlight[]) {
  if (mark.dataset.highlightId) return all.find((h) => h.id === Number(mark.dataset.highlightId));
  const unit = mark.closest<HTMLElement>('[data-unit]');
  const text = unit?.closest<HTMLElement>(TEXTS);
  if (!unit || !text) return undefined;
  const { highlightItem: item, highlightAsk: ask, highlightReply: reply } = text.dataset;
  const { highlightDigest: digest, highlightBook: book } = text.dataset;
  const before = document.createRange();
  before.selectNodeContents(unit);
  before.setEndBefore(mark);
  const start = before.toString().length;
  return highlightAt(
    all
      .filter((h) =>
        digest
          ? h.digest_day && `${String(h.digest_kind)}/${h.digest_day}` === digest
          : book
            ? h.book_id === Number(book)
            : ask
              ? h.ask_id === Number(ask)
              : h.item_id === Number(item),
      )
      // Of marks on the same words, the one on the fewest was meant: a bar is on a whole
      // paragraph, whatever is marked within it.
      .filter((h) => h.kind !== 'note' && h.kind !== 'picture')
      .sort((a, b) => a.quote.length - b.quote.length),
    { reply: reply ? Number(reply) : null, unit: Number(unit.dataset.unit) },
    unit.textContent,
    [start, start + mark.textContent.length],
  );
}
