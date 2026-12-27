import { COLOURS, Found, Highlight, type Colour } from '../ui/atoms';
import { flagged, within, type Range } from './found';
import { Sign } from './Pencil';
import { drawnWithin, isNoted, type Drawn } from './units';

/**
 * A run of text with the owner's highlights marked in place and, when it was opened from a
 * search, the words the search matched. The ranges count from the start of this text.
 */
export function Marked({
  text,
  marked,
  found,
  pencilled = [],
  still,
}: {
  text: string;
  marked: readonly Range[];
  found: readonly Range[];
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
  // Words with a line round them: the line is drawn over the text (Pencil.tsx).
  const lined = pencilled
    .filter(({ place }) => place.kind !== 'highlight' && place.kind !== 'note')
    .map(({ range }) => range);
  // Amber is what a highlight is unless its place says another colour.
  const tints = (Object.keys(COLOURS) as Colour[]).filter((colour) => colour !== 'amber');
  const plain = flagged(flagged([{ text }], marked, 'marked'), lined, 'lined');
  const pieces = tints.reduce<((typeof plain)[number] & Partial<Record<Colour, boolean>>)[]>(
    (cut, colour) =>
      flagged(
        cut,
        pencilled
          .filter(({ place }) => place.kind === 'highlight' && place.colour === colour)
          .map(({ range }) => range),
        colour,
      ),
    plain,
  );
  return flagged(pieces, found, 'found').map((piece, i) => {
    const words = piece.found ? <Found key={i}>{piece.text}</Found> : piece.text;
    if (!piece.marked && !piece.lined) return words;
    // Pressed, it opens its card (HighlightCard.tsx).
    const press = still
      ? {}
      : { 'data-pressable': true, role: 'button', tabIndex: 0, 'aria-haspopup': 'dialog' as const };
    return piece.marked ? (
      <Highlight key={i} colour={tints.find((colour) => piece[colour])} {...press}>
        {words}
      </Highlight>
    ) : (
      <mark key={i} data-lined className="bg-transparent text-inherit" {...press}>
        {words}
      </mark>
    );
  });
}
