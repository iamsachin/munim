/** What each list says when it is empty. One place, so the voice stays the same. */
export const EMPTY = {
  filter: 'Nothing matches this filter.',
  stream: 'Nothing here yet. Connect a source and its items appear here.',
  pages: 'No pages saved yet. Save one by its address on Read later.',
  newsletters: 'No newsletters yet. Connections says how they arrive.',
  senders: 'No newsletters have arrived yet.',
  newItems: 'Nothing new since yesterday.',
  search: 'Nothing matches that search.',
  replies: 'No replies yet.',
  youtubeComments: 'YouTube comments are not fetched.',
  begun:
    'Nothing is half read. What takes five minutes or more and is left part way shows up here.',
  later: 'The queue is empty.',
  saved: 'Nothing saved yet.',
  highlights: 'No highlights yet.',
  shelf: 'No book here has those words in its title, author or series.',
  onShelf: 'No books on this shelf.',
  bookHighlights: 'No highlights in this book yet. Select words on a page to highlight them.',
  bookmarks: 'No bookmarks yet. Press Bookmark on a page you want to find again.',
  contents: 'This book has no contents.',
  feeds: 'No feeds yet. Add one below.',
  articles: 'No articles fetched yet.',
  digest: 'No digest yet. The first one is written at 7:00.',
  watches: 'No watches yet. Add a keyword, person or topic.',
  matches: 'No matches yet.',
  asks: 'Nothing asked yet.',
  usage: 'No AI use in this period.',
  prices: 'No model is in use yet. Choose one above.',
  activity: 'Nothing fetched yet. A line appears each time a source is checked.',
} as const;

/**
 * Said under a post from X in place of "No replies yet". How many replied is known and shown;
 * each reply would be charged for as a post. Not one of the empty states the gallery lists.
 */
export const X_REPLIES = 'Replies on X are not fetched: X charges for each one.';

/** What a video says of a transcript it does not have, and what its button is called. A long
 * video's is fetched only when asked for; `asked` has no button, since it is on its way. */
export const TRANSCRIPT = {
  missing: { says: '', button: 'Get transcript' },
  asked: { says: 'Getting the transcript…', button: '' },
  empty: { says: 'This video has no English or Hindi captions.', button: 'Try again' },
  failed: {
    says: 'The transcript could not be fetched. Activity says why.',
    button: 'Try again',
  },
} as const;

/** Digest calls a model without being asked each time, so it says what switching it on does. */
export const DIGEST_OFF =
  'Digest is off. Switched on, one is written each day at 7:00 and each Sunday, by the model chosen for Digest under AI.';

/**
 * What removing a feed does to its articles, said before it is done. `kept` of them are ones the
 * owner saved, queued or highlighted: those stay.
 */
export function removalOf({ articles, kept }: { articles: number; kept: number }) {
  const count = (n: number, noun: string) => `${String(n)} ${noun}${n === 1 ? '' : 's'}`;
  const gone = articles - kept;
  if (articles === 0) return 'It has no articles.';
  if (kept === 0) return `Its ${count(gone, 'article')} ${gone === 1 ? 'is' : 'are'} deleted.`;
  const yours = `you saved, queued or highlighted ${kept === 1 ? 'is' : 'are'} kept`;
  if (gone === 0) return `Its ${count(kept, 'article')} ${yours}. Nothing is deleted.`;
  return `${count(gone, 'article')} ${gone === 1 ? 'is' : 'are'} deleted. The ${String(kept)} ${yours}.`;
}

const count = (n: number, one: string, many: string) =>
  `${n.toLocaleString('en-US')} ${n === 1 ? one : many}`;

/**
 * What came of one line of the activity log, in a few words. A search of X says how many posts X
 * returned, since each is charged for; a call to a model says its tokens and what it cost, or
 * that its cost is not known because its model had no price.
 */
export function outcomeOf(line: {
  source: string;
  found: number;
  tokens_in?: number | null;
  tokens_out?: number | null;
  cost?: number | null;
}): string {
  if (line.source === 'AI') {
    const tokens = count((line.tokens_in ?? 0) + (line.tokens_out ?? 0), 'token', 'tokens');
    // A call can cost a fraction of a cent, which two decimals would show as nothing.
    const cost = line.cost == null ? 'cost unknown' : `$${line.cost.toFixed(4)}`;
    return `${tokens} · ${cost}`;
  }
  if (line.source === 'X') {
    return line.found ? `${count(line.found, 'post', 'posts')} returned` : 'No posts returned';
  }
  if (line.source === 'WEB') return line.found ? 'Saved' : 'Not saved';
  return line.found ? `${line.found.toLocaleString('en-US')} new` : 'Nothing new';
}

/**
 * When a source was last checked, and how many sources' latest look went wrong, from the
 * activity log (newest first). A call to a model is not a look at a source, nor is a page the
 * owner saved. Nothing if nothing was checked yet. The server's own count beside Settings in
 * the sidebar follows the same rule.
 */
export function lastChecked(
  lines: readonly { at: string; source: string; problem: string }[],
): { at: string; problems: number } | null {
  const latest = new Map<string, string>();
  const looks = lines.filter((line) => line.source !== 'AI' && line.source !== 'WEB');
  for (const line of looks) {
    if (!latest.has(line.source)) latest.set(line.source, line.problem);
  }
  const at = looks[0]?.at;
  if (!at) return null;
  return { at, problems: [...latest.values()].filter(Boolean).length };
}
