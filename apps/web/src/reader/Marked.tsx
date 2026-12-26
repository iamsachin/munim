import { Fragment } from 'react';
import { Found, Highlight } from '../ui/atoms';
import { flagged, within, type Range } from './found';
import type { Judgement } from './units';
import { Judged } from './Worth';

/**
 * A run of text with the owner's highlights marked in place and, when it was opened from a
 * search, the words the search matched. The ranges count from the start of this text.
 */
export function Marked({
  text,
  marked,
  found,
  judged,
  still,
}: {
  text: string;
  marked: readonly Range[];
  found: readonly Range[];
  /** What a model said of passages in it; `first` on the piece a passage begins with. */
  judged?: readonly (Judgement & { first: boolean })[];
  /** In a link, where a press belongs to the link: the highlight is only shown. */
  still?: boolean;
}) {
  if (judged?.length) {
    // Each passage round whatever else is marked in it.
    const cuts = [...judged].sort((a, b) => a.range[0] - b.range[0]);
    const edges = [0, ...cuts.flatMap(({ range }) => range), text.length];
    return edges.slice(0, -1).map((from, n) => {
      const to = edges[n + 1] ?? from;
      if (from >= to) return null;
      const words = (
        <Marked
          text={text.slice(from, to)}
          marked={within(marked, from, to - from)}
          found={within(found, from, to - from)}
          still={still}
        />
      );
      // Every second piece is a passage; those between them are not.
      const said = n % 2 ? cuts[(n - 1) / 2] : undefined;
      return said ? (
        <Judged key={n} kind={said.kind} why={said.why} first={said.first} named={said.named}>
          {words}
        </Judged>
      ) : (
        <Fragment key={n}>{words}</Fragment>
      );
    });
  }
  return flagged(flagged([{ text }], marked, 'marked'), found, 'found').map((piece, i) => {
    const words = piece.found ? <Found key={i}>{piece.text}</Found> : piece.text;
    if (!piece.marked) return words;
    // Pressed, it opens its card (HighlightCard.tsx).
    const press = still
      ? {}
      : { 'data-pressable': true, role: 'button', tabIndex: 0, 'aria-haspopup': 'dialog' as const };
    return (
      <Highlight key={i} {...press}>
        {words}
      </Highlight>
    );
  });
}
