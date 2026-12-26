// An item's text as the runs that can be highlighted and searched, and what to mark in each.
import type { Fact, ItemDetail } from '../api/client';
import { findMatches, type Range } from './found';

export type Block = ItemDetail['blocks'][number];
export type Span = Extract<Block, { type: 'paragraph' }>['spans'][number];
export type Place = ItemDetail['highlights'][number];

/** Words an item is opened at, from a citation: which reply they are in (null for the item's own
 * text), and the words. */
export interface Cited {
  reply: number | null;
  quote: string;
}

/** What to mark in one unit: the owner's highlights, and what a search matched. */
export interface Marks {
  marked: Range[];
  found: Range[];
  /** What a model said of passages in it, when the owner asked if it is worth reading. */
  judged?: Judgement[];
  /** What was checked against the web in it, and where its words are now. */
  checked?: { fact: Fact; range: Range }[];
  /** Marks that are more than a fill: drawn round the words, or with a note. */
  pencilled?: Drawn[];
}

/** A mark, and the characters of a unit it is on now. */
export interface Drawn {
  place: Place;
  range: Range;
  /** Whether it goes on after this piece of the text. */
  cut?: boolean;
}

/** Whether the owner wrote, typed or said something to it. */
export const isNoted = (place: Pick<Place, 'note' | 'ink'>) => Boolean(place.note || place.ink);

/** Puts a highlight on some characters of a unit. */
function put(marks: Marks | undefined, place: Place, range: Range) {
  if (!marks) return;
  if (place.kind === 'highlight') marks.marked.push(range);
  if (place.kind !== 'highlight' || isNoted(place))
    marks.pencilled = [...(marks.pencilled ?? []), { place, range }];
}

/** What to mark in a text of one line: an answer's, or a part of a digest. Each highlight is
 * where it was made if those are still its words, or wherever its words now are. */
export function lineMarks(line: string, unit: number, places: readonly Place[]): Marks {
  const marks: Marks = { marked: [], found: [] };
  for (const place of places) {
    if (place.unit !== unit) continue;
    const at =
      line.slice(place.start, place.end) === place.quote ? place.start : line.indexOf(place.quote);
    if (at >= 0) put(marks, place, [at, at + place.quote.length]);
  }
  return marks;
}

export interface Judgement {
  range: Range;
  kind: 'good' | 'fluff' | 'selling' | 'low';
  why: string;
}

/** How many units a block is: a list is one per item and a table one per cell; code, images
 * and videos are none. */
export const unitCount = (block: Block) => runsOf(block).length;

/** A block's units: a list's items, a table's cells row by row, or its one run of text. */
const runsOf = (block: Block): (readonly Span[])[] =>
  block.type === 'list'
    ? block.items
    : block.type === 'table'
      ? block.rows.flat()
      : 'spans' in block
        ? [block.spans]
        : [];

/**
 * The units of some blocks, in reading order: each paragraph, heading, paragraph of a quotation,
 * list item and table cell is one. A highlight is stored as a unit's number and the characters
 * within it.
 */
export const unitsOf = (blocks: readonly Block[]): (readonly Span[])[] => blocks.flatMap(runsOf);

/**
 * What to mark, for every unit of every part of an item. The parts are its own text, then each
 * reply in turn.
 *
 * A highlight is marked where it was made if those characters are still its words. If the text
 * has changed since (a feed corrected an article, a discussion grew and the replies moved), it
 * is found again by its words, wherever they now are. What a search matched is marked in every
 * part, the replies too. Words the item was opened at (`cited`) are marked as a match is,
 * wherever they are.
 */
export function marksFor(
  parts: readonly (readonly Block[])[],
  highlights: readonly Place[],
  found: readonly (readonly string[])[],
  cited?: Cited,
  facts: readonly Fact[] = [],
): Marks[][] {
  const texts = parts.map((blocks) =>
    unitsOf(blocks).map((spans) => spans.map((span) => span.text).join('')),
  );
  const marks = texts.map((units) => units.map((): Marks => ({ marked: [], found: [] })));

  /** The unit some words are in now, and where in it. */
  const locate = ({ reply, unit, start, end, quote }: Fact | Place) => {
    const part = reply === null ? 0 : reply + 1;
    if (texts[part]?.[unit]?.slice(start, end) === quote) {
      return { on: marks[part]?.[unit], range: [start, end] as Range };
    }
    const words = quote.toLowerCase();
    for (const [p, units] of texts.entries()) {
      for (const [u, text] of units.entries()) {
        const at = text.toLowerCase().indexOf(words);
        if (at >= 0) return { on: marks[p]?.[u], range: [at, at + quote.length] as Range };
      }
    }
    return undefined;
  };
  for (const place of highlights) {
    // A drawing on a picture is on no words.
    const found = place.kind === 'picture' ? undefined : locate(place);
    if (found) put(found.on, place, found.range);
  }
  for (const fact of facts) {
    const found = locate(fact);
    if (found?.on) found.on.checked = [...(found.on.checked ?? []), { fact, range: found.range }];
  }

  // The search looks in the replies as well as the item's own text, so matches are looked for
  // in every part: all the units as one list, then each range given back to its own unit.
  const all = marks.flat();
  findMatches(texts.flat(), found).forEach((ranges, n) => {
    const unit = all[n];
    if (unit) unit.found = ranges;
  });

  if (cited) {
    const words = cited.quote.toLowerCase();
    // Looked for where they are said to be, then everywhere: replies move as a discussion grows.
    const first = cited.reply === null ? 0 : cited.reply + 1;
    look: for (const p of [first, ...texts.keys()]) {
      for (const [u, text] of (texts[p] ?? []).entries()) {
        const at = text.toLowerCase().indexOf(words);
        if (at < 0) continue;
        marks[p]?.[u]?.found.push([at, at + words.length]);
        break look;
      }
    }
  }
  return marks;
}

/**
 * Which highlight some marked words belong to: `at` is where they are in a unit's text. As
 * `marksFor` has it, one made just there comes first, then one found there by its words.
 */
export function highlightAt<T extends Place>(
  highlights: readonly T[],
  { reply, unit }: { reply: number | null; unit: number },
  text: string,
  [from, to]: Range,
): T | undefined {
  const over = (start: number, end: number) => start < to && end > from;
  return (
    highlights.find(
      (h) =>
        h.reply === reply &&
        h.unit === unit &&
        text.slice(h.start, h.end) === h.quote &&
        over(h.start, h.end),
    ) ??
    highlights.find((h) => {
      const start = text.toLowerCase().indexOf(h.quote.toLowerCase());
      return start >= 0 && over(start, start + h.quote.length);
    })
  );
}

/** Whether a highlight has every word typed: in its words, its note, its tags, or what it is
 * from. The iPhone's rule too (`hasWords` there). */
export function hasWords(
  h: { quote: string; note: string; title: string; origin: string; tags: readonly string[] },
  typed: string,
): boolean {
  const all = [h.quote, h.note, h.title, h.origin, ...h.tags].join('\n').toLowerCase();
  return typed
    .toLowerCase()
    .split(/\s+/)
    .every((word) => all.includes(word));
}

/** Whether a unit has anything drawn round its words. */
export const hasLines = (unit: Marks) =>
  unit.pencilled?.some(({ place }) => ['underline', 'circle', 'bar'].includes(place.kind)) ?? false;

/** Whether anything marked in the parts of an item, or drawn on its pictures, has a note. */
export const hasNotes = (parts: readonly (readonly Marks[])[], drawings: readonly Place[]) =>
  drawings.some(isNoted) ||
  parts.some((units) =>
    units.some((unit) => unit.pencilled?.some(({ place }) => isNoted(place)) ?? false),
  );

/** The part of each mark that falls inside [from, from + length), counted from `from`. */
export const drawnWithin = (drawn: readonly Drawn[], from: number, length: number): Drawn[] =>
  drawn.flatMap(({ place, range: [a, b], cut }) => {
    const range: Range = [Math.max(a, from) - from, Math.min(b, from + length) - from];
    return range[0] < range[1] ? [{ place, range, cut: cut || b > from + length }] : [];
  });

/** What a text whose units can be highlighted is in. */
export const TEXTS = '[data-highlight-item], [data-highlight-ask], [data-highlight-digest]';
