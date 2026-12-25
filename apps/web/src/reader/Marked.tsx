import { Found, Highlight } from '../ui/atoms';
import { flagged, type Range } from './found';

/**
 * A run of text with the owner's highlights marked in place and, when it was opened from a
 * search, the words the search matched. The ranges count from the start of this text.
 */
export function Marked({
  text,
  marked,
  found,
  still,
}: {
  text: string;
  marked: readonly Range[];
  found: readonly Range[];
  /** In a link, where a press belongs to the link: the highlight is only shown. */
  still?: boolean;
}) {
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
