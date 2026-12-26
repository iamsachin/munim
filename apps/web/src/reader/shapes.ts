// The shapes of marks made with a Pencil on an iPad. They are the iPad's own (`Shapes.swift`),
// with its test cases: here a mark is always drawn neatly round its words, since lines of text
// break elsewhere than they did where it was drawn.
import type { Place } from './units';

export interface Box {
  left: number;
  top: number;
  right: number;
  bottom: number;
}
type Point = readonly [number, number];

const middle = (box: Box) => (box.top + box.bottom) / 2;

export const joined = (a: Box, b: Box): Box => ({
  left: Math.min(a.left, b.left),
  top: Math.min(a.top, b.top),
  right: Math.max(a.right, b.right),
  bottom: Math.max(a.bottom, b.bottom),
});

/** The boxes of words, joined into one for each line of text they are on. */
export function linesOf(boxes: readonly Box[]): Box[] {
  const lines: Box[] = [];
  for (const box of boxes) {
    const at = lines.findIndex(
      (line) =>
        Math.abs(middle(line) - middle(box)) <
        Math.min(line.bottom - line.top, box.bottom - box.top) / 2,
    );
    const line = lines[at];
    if (line) lines[at] = joined(line, box);
    else lines.push(box);
  }
  return lines;
}

/** Which lane each stretch of the text has its line in: beside another's only where the two
 * share a line of text. The iPad's and iPhone's rule too (`Shapes.lanes`). */
export function lanesOf(spans: readonly ({ top: number; bottom: number } | undefined)[]): number[] {
  const ends: number[] = [];
  return spans.map((span) => {
    if (!span) return 0;
    let lane = 0;
    while ((ends[lane] ?? -Infinity) > span.top + 4) lane += 1;
    ends[lane] = span.bottom;
    return lane;
  });
}

/** Points as the server keeps them, x and y in turn. */
export const pointsOf = (flat: readonly number[]): Point[] =>
  Array.from({ length: Math.floor(flat.length / 2) }, (_, n) => [
    flat[n * 2] ?? 0,
    flat[n * 2 + 1] ?? 0,
  ]);

/** A line through some points, rounded between them, as an SVG path. */
export function pathOf(points: readonly Point[]): string {
  const [first, ...rest] = points;
  const last = rest.at(-1);
  if (!first) return '';
  const curves = rest.slice(0, -1).map(([x, y], n) => {
    const [a, b] = rest[n + 1] ?? [x, y];
    return `Q${String(x)} ${String(y)} ${String((x + a) / 2)} ${String((y + b) / 2)}`;
  });
  return `M${first.join(' ')}${curves.join('')}L${(last ?? first).join(' ')}`;
}

/** A little unevenness, the same each time the same mark is drawn. */
const wobble = (n: number, seed: number) => Math.sin(n * 12.9898 + (seed % 1000) * 4.1) * 1.3;

/** A ring round a box, as a hand draws it: not quite even, and its ends cross. */
function ring(box: Box, seed: number): Point[] {
  const [wide, high] = [(box.right - box.left) / 2 + 7, (box.bottom - box.top) / 2 + 4];
  return Array.from({ length: 27 }, (_, n) => {
    const turn = -2.3 + (n / 24) * Math.PI * 2;
    const round = (by: number, half: number) => (by < 0 ? -1 : 1) * Math.abs(by) ** 0.62 * half;
    return [
      (box.left + box.right) / 2 + round(Math.cos(turn), wide) + wobble(n, seed),
      middle(box) + round(Math.sin(turn), high) + wobble(n + 9, seed) - (n > 23 ? 3 : 0),
    ];
  });
}

/**
 * A mark drawn neatly round its words, given the box of each line of them. One ring goes round
 * lines that stand under each other; words cut by a line's end have one each.
 */
export function neat(kind: Place['kind'], lines: readonly Box[], seed: number): Point[][] {
  const [first, ...rest] = lines;
  if (!first) return [];
  const all = rest.reduce(joined, first);
  switch (kind) {
    case 'circle': {
      const shared =
        Math.min(...lines.map((line) => line.right)) - Math.max(...lines.map((line) => line.left));
      const rings = shared > (all.right - all.left) / 2 ? [all] : lines;
      return rings.map((box, n) => ring(box, seed + n));
    }
    case 'bar':
      return [
        [
          [all.left - 12, all.top],
          [all.left - 14, middle(all)],
          [all.left - 12, all.bottom],
        ],
      ];
    case 'underline':
      return lines.map((line, n) => [
        [line.left - 1, line.bottom + wobble(n, seed)],
        [(line.left + line.right) / 2, line.bottom + 2.5],
        [line.right + 1, line.bottom + wobble(n + 3, seed)],
      ]);
    default:
      return [];
  }
}
