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
