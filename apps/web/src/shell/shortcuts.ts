/** "⌘" on Apple keyboards, "Ctrl" elsewhere. */
export const MOD =
  typeof navigator !== 'undefined' && /Mac|iPhone|iPad/.test(navigator.platform) ? '⌘' : 'Ctrl';

/** g, then one of these keys, goes to a view. The command palette and the help list read this too. */
export const GO: Record<string, { name: string; to: string }> = {
  t: { name: 'Today', to: '/today' },
  s: { name: 'Stream', to: '/stream' },
  n: { name: 'Continue reading', to: '/continue' },
  l: { name: 'Read later', to: '/later' },
  v: { name: 'Saved', to: '/saved' },
  b: { name: 'Books', to: '/books' },
  h: { name: 'Highlights', to: '/highlights' },
  r: { name: 'RSS', to: '/rss' },
  f: { name: 'Discover', to: '/discover' },
  d: { name: 'Digest', to: '/digest' },
  w: { name: 'Watches', to: '/watches' },
  a: { name: 'Ask', to: '/ask' },
  c: { name: 'Connections', to: '/connections' },
  i: { name: 'AI', to: '/ai' },
  ',': { name: 'Security and settings', to: '/settings' },
};

/** The shortcut list shown by "?", in three columns. Keys handled in a screen are listed here by hand; keep them in step. */
export const HELP: { title: string; rows: { keys: string[]; what: string }[] }[] = [
  {
    title: 'Anywhere',
    rows: [
      { keys: [MOD, 'K'], what: 'Commands' },
      { keys: ['/'], what: 'Search' },
      { keys: ['z'], what: 'Undo what was just done' },
      { keys: ['?'], what: 'This list' },
      { keys: ['Esc'], what: 'Close' },
    ],
  },
  {
    title: 'An open book',
    rows: [
      { keys: ['→', 'Space'], what: 'Next page' },
      { keys: ['←'], what: 'Previous page' },
      { keys: ['c'], what: 'Contents' },
      { keys: ['b'], what: 'Bookmark the page' },
      { keys: ['n'], what: 'Its highlights' },
      { keys: ['f'], what: 'Search the book' },
      { keys: ['a'], what: 'Ask about it' },
      { keys: ['t'], what: 'Text' },
    ],
  },
  {
    title: 'Stream, RSS and Ask',
    rows: [
      { keys: ['j'], what: 'Next item' },
      { keys: ['k'], what: 'Previous item' },
      { keys: ['a'], what: 'Ask about it' },
      { keys: ['h'], what: 'Highlight selected text' },
      { keys: ['f'], what: 'Expand the reading pane, or show the list' },
      { keys: ['c'], what: 'Contents of a long item (Stream, RSS)' },
      { keys: ['s'], what: 'Save or unsave (Stream, RSS)' },
      { keys: ['l'], what: 'Read later (Stream, RSS)' },
      { keys: ['o'], what: 'Open the original (Stream, RSS)' },
      { keys: ['u'], what: 'Mark as unread (Stream)' },
      { keys: ['x'], what: 'Select it, to mark several read (Stream)' },
      { keys: ['r'], what: 'Mark the selected as read (Stream)' },
    ],
  },
  {
    title: 'Read later and Saved',
    rows: [
      { keys: ['j'], what: 'Next row' },
      { keys: ['k'], what: 'Previous row' },
      { keys: ['Enter'], what: 'Open it' },
      { keys: ['l'], what: 'Take it off Read later' },
      { keys: ['s'], what: 'Take it off Saved' },
    ],
  },
  {
    title: 'Go to',
    rows: Object.entries(GO).map(([key, { name }]) => ({ keys: ['g', key], what: name })),
  },
];

/** The commands whose label contains the query, ignoring case. A blank query matches them all. */
export function matchCommands<T extends { label: string }>(commands: T[], query: string): T[] {
  const q = query.trim().toLowerCase();
  return q ? commands.filter((c) => c.label.toLowerCase().includes(q)) : commands;
}
