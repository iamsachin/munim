import { useEffect, useMemo, useRef, useState, type RefObject } from 'react';
import type { Highlight as HighlightOut } from '../api/client';
import { Highlight } from '../ui/atoms';
import { cx } from '../ui/cx';
import type { Range } from './found';
import { linesOf, neat, pathOf, pointsOf, type Box } from './shapes';
import { isNoted, type Marks, type Place } from './units';

// What was marked and noted with a Pencil on an iPad, shown here (mocked and approved
// 2026-12-26): it is read and its words edited, never drawn.

const HOW = {
  written: ['Handwritten', 'M4 20l1-5L16 4l4 4L9 19zM14 6l4 4'],
  spoken: ['Spoken', 'M12 3a3 3 0 013 3v5a3 3 0 01-6 0V6a3 3 0 013-3zM6 11a6 6 0 0012 0M12 17v4'],
  typed: ['Typed', 'M5 6h14M12 6v13M9 19h6'],
} as const;
const SCRIBBLE = 'M4 16c2-9 5-11 6-8s-3 9 0 9 4-9 6-8-1 7 4 6';

const Icon = ({ path }: { path: string }) => (
  <svg
    aria-hidden="true"
    viewBox="0 0 24 24"
    className="size-14 shrink-0 fill-none stroke-current stroke-2"
    strokeLinecap="round"
    strokeLinejoin="round"
  >
    <path d={path} />
  </svg>
);

/**
 * Says that words have a note, and opens it. It stands in the line after them, so it covers
 * nothing, and has no text: the paragraph keeps its own characters, by which marks are placed.
 * Where the notes themselves are shown in the margin it is not needed.
 */
export function Sign({ place, className }: { place: Place; className?: string }) {
  const [name, icon] = HOW[place.how];
  const noted = isNoted(place);
  return (
    <button
      type="button"
      data-highlight-id={place.id}
      aria-haspopup="dialog"
      aria-label={noted ? `Open the ${name.toLowerCase()} note` : 'Open the drawing'}
      className={cx(
        '-my-8 inline-grid size-28 cursor-pointer place-items-center rounded-4 align-middle text-accent select-none hover:bg-card in-[[data-notes]]:hidden',
        className,
      )}
    >
      <Icon path={noted ? icon : SCRIBBLE} />
    </button>
  );
}

/** Handwriting as it was written, cut to its lines and never larger than it was. */
export function Ink({ ink, words }: { ink: NonNullable<Place['ink']>; words: string }) {
  const lines = ink.lines.map(pointsOf);
  const all = lines.flat();
  if (!all.length) return null;
  const [xs, ys] = [all.map(([x]) => x), all.map(([, y]) => y)];
  const [left, top] = [Math.min(...xs) - 3, Math.min(...ys) - 3];
  const [wide, high] = [Math.max(...xs) + 3 - left, Math.max(...ys) + 3 - top];
  return (
    <svg
      role="img"
      aria-label={words || 'Handwriting'}
      viewBox={[left, top, wide, high].join(' ')}
      style={{ width: wide }}
      className="block max-w-full fill-none stroke-ink stroke-2"
      strokeLinecap="round"
      strokeLinejoin="round"
    >
      {lines.map((line, n) => (
        <path key={n} d={pathOf(line)} />
      ))}
    </svg>
  );
}

/** A note as it is read: its handwriting or its words, and how it was made. */
export function NoteSaid({ place }: { place: Place }) {
  const [name, icon] = HOW[place.how];
  return (
    <div className="flex min-w-0 flex-col gap-4">
      {place.ink && <Ink ink={place.ink} words={place.note} />}
      {/* The words read from writing that is shown would only say it twice. */}
      {place.note && !(place.ink && place.how === 'written') && (
        <div className="break-words whitespace-pre-line">{place.note}</div>
      )}
      <div className="flex items-center gap-4 text-code text-mute">
        <Icon path={icon} />
        {name}
      </div>
    </div>
  );
}

/** What was drawn on a picture, over it at whatever size it has. */
export function Drawing({ strokes }: { strokes: Place['strokes'] }) {
  return (
    <svg
      aria-hidden="true"
      viewBox="0 0 1 1"
      preserveAspectRatio="none"
      className="pointer-events-none absolute inset-0 size-full fill-none"
      strokeLinecap="round"
      strokeLinejoin="round"
    >
      {strokes.map((stroke, n) => (
        <path
          key={n}
          d={pathOf(pointsOf(stroke.points))}
          vectorEffect="non-scaling-stroke"
          className={stroke.broad ? 'stroke-mark stroke-18' : 'stroke-accent stroke-2'}
        />
      ))}
    </svg>
  );
}

/** The marked words of a highlight as they are marked: filled, underlined, ringed or barred at
 * the side. A drawing is shown on its picture, and a note by itself needs no words. */
export function Quoted({ h }: { h: HighlightOut }) {
  switch (h.kind) {
    case 'highlight':
      // One that runs over several paragraphs has each on a line.
      return (
        <span className="whitespace-pre-line">
          <Highlight colour={h.colour}>{h.quote}</Highlight>
        </span>
      );
    case 'underline':
      return (
        <span className="underline decoration-accent decoration-2 underline-offset-4">
          {h.quote}
        </span>
      );
    case 'circle':
      return (
        <span className="inline-block rounded-[14px] border-2 border-accent px-8 py-2">
          {h.quote}
        </span>
      );
    case 'bar':
      return <span className="block border-l-3 border-accent pl-8">{h.quote}</span>;
    case 'picture':
      return h.picture ? (
        <span className="relative block w-fit max-w-420">
          <img
            src={h.picture}
            alt="Your drawing on this one"
            loading="lazy"
            className="block max-w-full rounded-6 border border-line"
          />
          <Drawing strokes={h.strokes} />
        </span>
      ) : null;
    case 'note':
      return null;
  }
}

/** Where some characters of a unit are drawn, counted from a corner of the page. */
export function boxesOf(unit: Element, [from, to]: Range, origin: DOMRect): Box[] {
  const boxes: Box[] = [];
  const walk = document.createTreeWalker(unit, NodeFilter.SHOW_TEXT);
  let at = 0;
  // Text by text: a range over a whole element would give that element's box, not its words'.
  for (let node = walk.nextNode(); node && at < to; node = walk.nextNode()) {
    const length = node.textContent?.length ?? 0;
    const [start, end] = [Math.max(from - at, 0), Math.min(to - at, length)];
    at += length;
    if (start >= end) continue;
    const range = document.createRange();
    range.setStart(node, start);
    range.setEnd(node, end);
    for (const rect of range.getClientRects()) {
      // Words kept in the text unseen are drawn a pixel wide.
      if (rect.width > 1)
        boxes.push({
          left: rect.left - origin.left,
          top: rect.top - origin.top,
          right: rect.right - origin.left,
          bottom: rect.bottom - origin.top,
        });
    }
  }
  return boxes;
}

/** Calls `measure` once a part of the page is drawn, and again whenever its size changes. */
export function useMeasured(root: RefObject<Element | null>, measure: () => void, of: unknown) {
  const latest = useRef(measure);
  useEffect(() => {
    latest.current = measure;
  });
  useEffect(() => {
    const on = root.current?.parentElement;
    if (!on) return;
    const again = () => {
      latest.current();
    };
    const watch = new ResizeObserver(again);
    watch.observe(on);
    // A wide table scrolls sideways under its lines.
    on.addEventListener('scroll', again, true);
    return () => {
      watch.disconnect();
      on.removeEventListener('scroll', again, true);
    };
  }, [root, of]);
}

/**
 * The lines round and under marked words, over the text they are in: the first element of
 * whatever holds the units, which must be positioned. `from` is the number of the first of
 * them. They are for the eye: each mark is an element of the text as well.
 */
export function PencilLines({ marks, from = 0 }: { marks: readonly Marks[]; from?: number }) {
  const root = useRef<SVGSVGElement>(null);
  const [paths, setPaths] = useState<string[]>([]);
  useMeasured(
    root,
    () => {
      const on = root.current?.parentElement;
      if (!on) return;
      const origin = on.getBoundingClientRect();
      setPaths(
        marks.flatMap((unit, n) =>
          (unit.pencilled ?? []).flatMap(({ place, range }) => {
            const words = on.querySelector(`[data-unit="${String(from + n)}"]`);
            const lines = words ? linesOf(boxesOf(words, range, origin)) : [];
            return neat(place.kind, lines, range[0]).map(pathOf);
          }),
        ),
      );
    },
    marks,
  );
  return (
    <svg
      ref={root}
      aria-hidden="true"
      className="pointer-events-none absolute inset-0 z-1 size-full overflow-visible fill-none stroke-accent stroke-2"
      strokeLinecap="round"
      strokeLinejoin="round"
    >
      {paths.map((path, n) => (
        <path key={n} d={path} />
      ))}
    </svg>
  );
}

/**
 * The notes beside the text they are about, each level with its words or under the one before,
 * and joined to them by a dotted line. It stands next to the text in one row, and finds the
 * words there by their numbers.
 */
export function MarginNotes({
  marks,
  pictures,
}: {
  /** Of the item's own text, then of each reply. */
  marks: readonly (readonly Marks[])[];
  pictures: readonly Place[];
}) {
  const root = useRef<HTMLDivElement>(null);
  const [at, setAt] = useState<{ tops: (number | null)[]; ties: string[]; height: number }>();
  const notes = useMemo(
    () => [
      ...marks.flatMap((units, part) =>
        units.flatMap((unit, n) =>
          (unit.pencilled ?? [])
            .filter(({ place, cut }) => !cut && isNoted(place))
            .map(({ place, range }) => ({
              place,
              range,
              find: `[data-highlight-reply="${part ? String(part - 1) : ''}"] [data-unit="${String(n)}"]`,
            })),
        ),
      ),
      ...pictures
        .filter(isNoted)
        .map((place) => ({ place, range: null, find: `[data-picture="${String(place.unit)}"]` })),
    ],
    [marks, pictures],
  );
  useMeasured(
    root,
    () => {
      const margin = root.current;
      const text = margin?.previousElementSibling;
      if (!margin || !text) return;
      const origin = margin.getBoundingClientRect();
      const words = notes.map(({ range, find }) => {
        const found = text.querySelector(find);
        if (!found) return undefined;
        const box = found.getBoundingClientRect();
        const top = box.top - origin.top;
        // Of a picture, its upper part; of words, the first line of them.
        const line = range ? linesOf(boxesOf(found, range, origin))[0] : { top, bottom: top + 32 };
        // The dotted line begins past the text, and crosses none of it.
        return line && { ...line, beside: Math.min(-28, box.right - origin.left) };
      });
      const tops: (number | null)[] = notes.map(() => null);
      const ties: string[] = [];
      let free = 0;
      const order = [...notes.keys()].sort((a, b) => (words[a]?.top ?? 0) - (words[b]?.top ?? 0));
      for (const n of order) {
        const box = words[n];
        if (!box) continue;
        const top = Math.max(box.top - 4, free);
        tops[n] = top;
        free = top + (margin.querySelectorAll<HTMLElement>('button')[n]?.offsetHeight ?? 0) + 10;
        const [from, to] = [(box.top + box.bottom) / 2, top + 16];
        const start = box.beside + 4;
        ties.push(
          `M${String(start)} ${String(from)}H-24C-8 ${String(from)} -16 ${String(to)} 0 ${String(to)}`,
        );
      }
      setAt({ tops, ties, height: free });
    },
    notes,
  );
  return (
    <div
      ref={root}
      role="group"
      aria-label="Notes"
      style={{ minHeight: at?.height }}
      className="relative w-260 shrink-0"
    >
      <svg
        aria-hidden="true"
        className="pointer-events-none absolute inset-0 size-full overflow-visible fill-none stroke-accent opacity-60"
        strokeDasharray="2 4"
      >
        {at?.ties.map((path, n) => (
          <path key={n} d={path} />
        ))}
      </svg>
      {notes.map(({ place }, n) => {
        const top = at?.tops[n];
        return (
          <button
            key={place.id}
            type="button"
            data-highlight-id={place.id}
            aria-haspopup="dialog"
            style={{ top: top ?? 0 }}
            // Until its words are found, or while they are folded away, it has no place.
            className={cx(
              'absolute inset-x-0 cursor-pointer rounded-8 border border-line bg-bg px-8 py-8 text-left text-note hover:border-dim',
              typeof top !== 'number' && 'invisible',
            )}
          >
            <NoteSaid place={place} />
          </button>
        );
      })}
    </div>
  );
}
