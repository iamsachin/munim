import { Fragment } from 'react';
import { Found, Highlight } from '../ui/atoms';
import { flagged, within, type Range } from './found';
import { Sign } from './Pencil';
import { drawnWithin, isNoted, type Drawn, type Judgement } from './units';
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
  pencilled = [],
  still,
}: {
  text: string;
  marked: readonly Range[];
  found: readonly Range[];
  /** What a model said of passages in it; `first` on the piece a passage begins with. */
  judged?: readonly (Judgement & { first: boolean })[];
  /** Marks drawn round the words, and those with a note: a sign after them says so. */
  pencilled?: readonly Drawn[];
  /** In a link, where a press belongs to the link: the highlight is only shown. */
  still?: boolean;
}) {
  // The text is cut where a note's words end, for its sign to stand there.
  const signs = still ? [] : pencilled.filter((mark) => !mark.cut && isNoted(mark.place));
  const last = Math.min(...signs.map(({ range }) => range[1]));
  if (signs.length) {
    const piece = (from: number, to: number) => (
      <Marked
        text={text.slice(from, to)}
        marked={within(marked, from, to - from)}
        found={within(found, from, to - from)}
        judged={judged?.flatMap((said) =>
          within([said.range], from, to - from).map((range) => ({
            ...said,
            range,
            first: said.first && said.range[0] >= from,
          })),
        )}
        // Those whose sign is drawn here are cut before their end, so as not to draw it again.
        pencilled={drawnWithin(pencilled, from, to - from).map((mark) =>
          to === last ? { ...mark, cut: true } : mark,
        )}
      />
    );
    return (
      <>
        {piece(0, last)}
        {signs.map(
          ({ place, range }) => range[1] === last && <Sign key={place.id} place={place} />,
        )}
        {last < text.length && piece(last, text.length)}
      </>
    );
  }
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
          pencilled={drawnWithin(pencilled, from, to - from)}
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
  // Words with a line round them: the line is drawn over the text (Pencil.tsx).
  const lined = pencilled
    .filter(({ place }) => place.kind !== 'highlight' && place.kind !== 'note')
    .map(({ range }) => range);
  const pieces = flagged(flagged([{ text }], marked, 'marked'), lined, 'lined');
  return flagged(pieces, found, 'found').map((piece, i) => {
    const words = piece.found ? <Found key={i}>{piece.text}</Found> : piece.text;
    if (!piece.marked && !piece.lined) return words;
    // Pressed, it opens its card (HighlightCard.tsx).
    const press = still
      ? {}
      : { 'data-pressable': true, role: 'button', tabIndex: 0, 'aria-haspopup': 'dialog' as const };
    return piece.marked ? (
      <Highlight key={i} {...press}>
        {words}
      </Highlight>
    ) : (
      <mark key={i} data-lined className="bg-transparent text-inherit" {...press}>
        {words}
      </mark>
    );
  });
}
