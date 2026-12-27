import type { Highlight } from '../api/client';
// How a link in an item's text is shown: a bare address as a small card, a worded link as it is.

const SCHEME = /^https?:\/\//;
const NAME_CHARACTERS = 48;

const plain = (address: string) => address.replace(SCHEME, '').replace(/^www\./, '');

/**
 * Whether a link's own text is nothing but its address, as when someone pastes one. Such a link
 * says nothing by itself, so it is shown as a card with the page's title; a link with words of
 * its own keeps them, or the sentence around it would stop making sense.
 */
export function isBare(text: string, href: string): boolean {
  // Sources cut a long address short, with an ellipsis.
  const shown = text.trim().replace(/(…|\.\.\.)$/, '');
  if (!shown || /\s/.test(shown)) return false;
  if (SCHEME.test(shown)) return true;
  return shown.includes('.') && plain(href).startsWith(plain(shown));
}

/**
 * Whether a paragraph is nothing but a link to one of these addresses. Such a line is not
 * drawn where the page itself is shown under the text (owner's request, 2026-12-07): the
 * page's card names it and leads to it, so the link above it said the same thing twice. A
 * link inside a sentence stays: the sentence needs it. The iPhone has the same rule.
 */
export function onlyLinksTo(
  spans: readonly { text: string; href?: string | null }[],
  hrefs: readonly string[],
): boolean {
  const said = spans.filter((span) => span.text.trim());
  return said.length === 1 && !!said[0]?.href && hrefs.includes(said[0].href);
}

/** What a card is called until its page's title is known, or if it has none: its site and path. */
export function nameOf(href: string): string {
  const name = plain(href)
    .replace(/[?#].*$/, '')
    .replace(/\/$/, '');
  return name.length > NAME_CHARACTERS ? `${name.slice(0, NAME_CHARACTERS)}…` : name;
}

/**
 * Where an item is read: open in the Stream, and at the words given if there are any (a
 * highlight's, or the ones a citation rests on), which are marked there as a search match is.
 */
export function itemPlace(item: number, quote = '', reply: number | null = null) {
  const at = new URLSearchParams({ item: String(item) });
  if (quote) {
    at.set('quote', quote);
    if (reply !== null) at.set('reply', String(reply));
  }
  return `/stream?${at.toString()}`;
}

/** Where a highlight opens: its item at its words, or the digest it is in. An answer's has no
 * such place. */
export const highlightPlace = (
  h: Pick<
    Highlight,
    'item_id' | 'quote' | 'reply' | 'kind' | 'digest_kind' | 'digest_day' | 'book_id' | 'at'
  >,
) =>
  h.item_id !== null
    ? // A note by itself is beside a line, not on words of it.
      // The first line tells the place of one that runs over several paragraphs.
      itemPlace(h.item_id, h.kind === 'note' ? '' : h.quote.split('\n', 1)[0], h.reply)
    : h.digest_day
      ? `/digest?kind=${String(h.digest_kind)}&day=${h.digest_day}`
      : h.book_id
        ? `/books/${String(h.book_id)}?at=${String(h.at ?? 0)}`
        : null;
