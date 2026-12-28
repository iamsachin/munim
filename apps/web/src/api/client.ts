import type { components } from './schema';

type Schemas = components['schemas'];
export type SessionState = Schemas['SessionOut']['state'];
export type Device = Schemas['DeviceOut'];
export type Suggestion = Schemas['SuggestionOut'];
export type Discoveries = Schemas['DiscoveriesOut'];
export type Discovery = Schemas['DiscoveryOut'];
export type DiscoverIn = Schemas['DiscoverIn'];
export type Piece = Schemas['Piece'];
export type FoundSite = Schemas['FoundSite'];
export type LockMinutes = Schemas['LockSettings']['minutes'];
export type Feed = Schemas['FeedOut'];
export type Item = Schemas['ItemOut'];
export type ItemDetail = Schemas['ItemDetail'];
export type Preview = Schemas['PreviewOut'];
export type Worth = Schemas['WorthOut'];
/** What is asked about: an item, or the address of a page that was previewed. */
export type WorthOf = Schemas['WorthOf'];
export type Fact = Schemas['FactOut'];
/** The words to check, by where they are, as a highlight is. */
export type FactPlace = Schemas['FactIn'];
export type Tag = Schemas['TagOut'];
export type ItemPatch = Schemas['ItemPatch'];
export type Counts = Schemas['Counts'];
export type Connection = Schemas['ConnectionOut'];
/** Where the YouTube connection stands: set up or not, signed in or not. No secrets. */
export type YouTube = Schemas['YouTubeOut'];
/** A passage the owner marked, with its note and what it was taken from. */
export type Highlight = Schemas['HighlightOut'];
/** What the browser knows of a provider's key: its last four characters and whether it works. */
/** Where the icon of a source that is one site is, at the server (which fetches and keeps it). */
export const sourceIcon = (source: 'HN' | 'YT') => `/api/sources/${source}/icon`;

/** A book on the shelf, and one opened: its parts, contents and bookmarks. */
export type Book = Schemas['BookOut'];
export type BookDetail = Schemas['BookDetail'];
export type BookBlock = Schemas['PartText']['blocks'][number];
export type BookPatch = Schemas['BookPatch'];
export type BookFound = Schemas['BookFound'];
export type Reading = Schemas['ReadingOut'];
export type BookSitting = Schemas['BookSitting'];
/** A question about a book, answered from it. */
export type BookAsk = Schemas['BookAskOut'];
export type BookMatch = Schemas['BookMatch'];

export type Ask = Schemas['AskOut'];
export type Digest = Schemas['DigestOut'];
export type Digests = Schemas['DigestsOut'];
export type Watches = Schemas['WatchesOut'];
export type Mutes = Schemas['MutesOut'];
export type MuteIn = Schemas['MuteIn'];
export type Notifications = Schemas['NotificationsOut'];
export type NotifyRule = Schemas['NotifyRuleIn'];
/** The sources being looked at now. */
export type Checks = Schemas['ChecksOut'];
export type X = Schemas['XOut'];
export type Newsletters = Schemas['NewslettersOut'];
export type BookMail = Schemas['BookMailOut'];
export type Sender = Schemas['SenderOut'];
export type AiKey = Schemas['KeyOut'];
export type AiChoice = Schemas['ChoiceOut'];
export type AiPrice = Schemas['Price'];
export type AiLimit = Schemas['LimitOut'];
export type AiUsage = Schemas['UsageOut'];
/** One line of the activity log: a run of a source, a search of X, a page saved, a call to a model. */
export type ActivityLine = Schemas['ActivityOut'];
/** What the log is narrowed to. */
export type ActivityShow = 'all' | 'problems' | 'x' | 'ai';

/** Which items to list. Everything left out means "do not narrow by this". */
export interface ItemQuery {
  show?: 'all' | 'unread' | 'saved' | 'later' | 'started' | 'begun';
  source?: Item['source'];
  feed?: number;
  /** Only what has this tag. */
  tag?: string;
  q?: string;
  /** How many at most. A list exactly this long may have more. */
  limit?: number;
}

/** The server answered, and the answer was no. `waitSeconds` is set when it said to try later. */
export class Refused extends Error {
  constructor(
    readonly status: number,
    readonly detail: string,
    readonly waitSeconds?: number,
  ) {
    super(`${String(status)} ${detail}`);
  }
}

export const UNREACHABLE = 'Could not reach the server.';

/**
 * True if a call that needs an open session failed because the session is locked or over. The
 * app shows that as a whole, so the screen that made the call has nothing to add.
 */
export const sessionOver = (error: unknown) =>
  error instanceof Refused && (error.status === 401 || error.status === 423);

/** What to show for a failed call: the server's reason, or that it could not be reached. */
export const reason = (error: unknown) => (error instanceof Refused ? error.detail : UNREACHABLE);

const csrfToken = () => /(?:^|; )csrftoken=([^;]+)/.exec(document.cookie)?.[1] ?? '';

async function call<T>(
  method: string,
  path: string,
  body?: unknown,
  keepalive = false,
): Promise<T> {
  // A form carries a file, and the browser writes its own type for it.
  const form = body instanceof FormData;
  const response = await fetch(`/api/${path}`, {
    method,
    headers: {
      'X-CSRFToken': csrfToken(),
      ...(body === undefined || form ? {} : { 'Content-Type': 'application/json' }),
    },
    body: body === undefined ? undefined : form ? body : JSON.stringify(body),
    keepalive,
  });
  if (response.status === 204) return undefined as T;
  const data = (await response.json().catch(() => null)) as Record<string, unknown> | null;
  if (!response.ok) {
    const detail = typeof data?.detail === 'string' ? data.detail : response.statusText;
    const wait = typeof data?.wait_seconds === 'number' ? data.wait_seconds : undefined;
    throw new Refused(response.status, detail, wait);
  }
  // The shapes below are generated from the server's own OpenAPI document.
  return data as T;
}

const passphrase = (value: string): Schemas['PassphraseIn'] => ({ passphrase: value });

const worthOf = ({ item_id, url }: WorthOf) =>
  new URLSearchParams(url ? { url } : { item_id: String(item_id) }).toString();

export const api = {
  session: () => call<Schemas['SessionOut']>('GET', 'session'),
  setup: (value: string) => call<Schemas['SessionOut']>('POST', 'setup', passphrase(value)),
  signIn: (value: string) => call<Schemas['SessionOut']>('POST', 'sign-in', passphrase(value)),
  signOut: () => call<undefined>('POST', 'sign-out'),
  lock: () => call<undefined>('POST', 'lock'),
  unlock: (value: string) => call<Schemas['SessionOut']>('POST', 'unlock', passphrase(value)),
  active: () => call<undefined>('POST', 'active'),
  changePassphrase: (current: string, next: string) =>
    call<undefined>('POST', 'passphrase', { current, new: next } satisfies Schemas['ChangeIn']),
  /** Confirmed by the passphrase, or where sign-in is by email by a code mailed for it. */
  deleteAll: (confirm: { passphrase: string } | { code: string }) =>
    call<undefined>('POST', 'delete-all', confirm satisfies Partial<Schemas['ConfirmIn']>),
  /** Where sign-in is by email: has a code mailed to the owner, to sign in or to confirm. */
  sendSignInCode: () => call<undefined>('POST', 'sign-in/code'),
  signInWithCode: (code: string) =>
    call<Schemas['SessionOut']>('POST', 'sign-in/code/confirm', {
      code,
    } satisfies Schemas['CodeIn']),
  sendConfirmCode: () => call<undefined>('POST', 'confirm/code'),
  devices: () => call<Device[]>('GET', 'devices'),
  revokeDevice: (id: number) => call<undefined>('DELETE', `devices/${String(id)}`),
  lockSettings: () => call<Schemas['LockSettings']>('GET', 'lock-settings'),
  aiTools: () => call<Schemas['AiTools']>('GET', 'ai-tools'),
  setAiTools: (shown: boolean) =>
    call<Schemas['AiTools']>('PUT', 'ai-tools', { shown } satisfies Schemas['AiTools']),
  security: () => call<Schemas['SecurityOut']>('GET', 'security'),
  books: () => call<Book[]>('GET', 'books'),
  book: (id: number) => call<BookDetail>('GET', `books/${String(id)}`),
  /** Puts a file on the shelf. The very same file is only ever there once. */
  addBook: (file: File) => {
    const form = new FormData();
    form.append('file', file);
    return call<BookDetail>('POST', 'books', form);
  },
  changeBook: (id: number, patch: BookPatch) =>
    call<BookDetail>('PATCH', `books/${String(id)}`, patch),
  removeBook: (id: number) => call<undefined>('DELETE', `books/${String(id)}`),
  /** Asks Open Library for its details: for the book itself, or for the one chosen (`key`).
   * `again` reads the file's own first. */
  bookDetails: (id: number, key = '', again = false) =>
    call<BookDetail>('POST', `books/${String(id)}/details`, {
      key,
      again,
    } satisfies Schemas['DetailsIn']),
  bookMatches: (q: string) => call<BookMatch[]>('GET', `books/matches?q=${encodeURIComponent(q)}`),
  bookPart: (id: number, n: number) =>
    call<Schemas['PartText']>('GET', `books/${String(id)}/parts/${String(n)}`),
  searchBook: (id: number, q: string) =>
    call<BookFound[]>('GET', `books/${String(id)}/search?q=${encodeURIComponent(q)}`),
  /** Outlives the page: the last place is sent as the book is left. */
  setBookPlace: (id: number, place: Schemas['BookPlace']) =>
    call<Schemas['BookPlaced']>('PUT', `books/${String(id)}/place`, place, true),
  /** Counts a page just left: how long it was in view, and the letters read on it. */
  readPage: (id: number, page: Schemas['PageRead']) =>
    call<undefined>('POST', `books/${String(id)}/read`, page, true),
  /** The part of the book being read that each sitting may hold. */
  bookSitting: () => call<BookSitting | null>('GET', 'books/sitting'),
  /** Where books are mailed to, and from which addresses. */
  bookMail: () => call<Schemas['BookMailOut']>('GET', 'books/mail'),
  setBookMail: (addresses: Schemas['BookMailIn']) =>
    call<Schemas['BookMailOut']>('PUT', 'books/mail', addresses),
  /** How long and how much was read: each book, and the one being read by its sessions. */
  reading: () => call<Reading>('GET', 'books/reading'),
  addBookmark: (id: number, place: Schemas['BookPlace']) =>
    call<BookDetail['bookmarks']>('POST', `books/${String(id)}/bookmarks`, place),
  removeBookmark: (id: number, bookmark: number) =>
    call<BookDetail['bookmarks']>('DELETE', `books/${String(id)}/bookmarks/${String(bookmark)}`),
  bookAsks: (id: number) => call<BookAsk[]>('GET', `books/${String(id)}/asks`),
  askBook: (id: number, asked: Schemas['BookAskIn']) =>
    call<BookAsk[]>('POST', `books/${String(id)}/asks`, asked),
  forgetBookAsks: (id: number) => call<undefined>('DELETE', `books/${String(id)}/asks`),
  /** What a word means, from Wiktionary through the server. */
  lookUp: (word: string) =>
    call<Schemas['WordOut'][]>('GET', `words?word=${encodeURIComponent(word)}`),
  feeds: () => call<Feed[]>('GET', 'feeds'),
  addFeed: (url: string) => call<Feed>('POST', 'feeds', { url } satisfies Schemas['FeedIn']),
  /** Sites the owner saved pages from and does not follow. Nothing is fetched for it. */
  suggestions: () => call<Suggestion[]>('GET', 'suggestions'),
  discoveries: () => call<Discoveries>('GET', 'discoveries'),
  discovery: (id: number) => call<Discovery>('GET', `discoveries/${String(id)}`),
  discover: (asked: DiscoverIn) => call<Discovery>('POST', 'discoveries', asked),
  discoverAgain: (id: number, wants: string) =>
    call<Discovery>('POST', `discoveries/${String(id)}/again`, {
      wants,
    } satisfies Schemas['AgainIn']),
  /** Answers with nothing if nothing had been found: it is then gone. */
  stopDiscovery: (id: number) =>
    call<Discovery | undefined>('POST', `discoveries/${String(id)}/stop`),
  changeDiscovery: (id: number, patch: Schemas['DiscoverPatch']) =>
    call<Discovery>('PATCH', `discoveries/${String(id)}`, patch),
  removeDiscovery: (id: number) => call<undefined>('DELETE', `discoveries/${String(id)}`),
  /** Never suggests a site again, or takes that back. Answers with the list as it now is. */
  passSite: (body: Schemas['PassedIn']) => call<Suggestion[]>('PUT', 'suggestions/passed', body),
  /** The feeds about a topic that Feedly's directory lists: one request to it. */
  searchSites: (q: string) =>
    call<FoundSite[]>('POST', 'suggestions/search', { q } satisfies Schemas['TopicIn']),
  savePage: (url: string, to: 'later' | 'saved' = 'later') =>
    call<Item>('POST', 'pages', { url, to } satisfies Schemas['PageIn']),
  previewPage: (url: string) =>
    call<Preview>('POST', 'pages/preview', { url } satisfies Schemas['PreviewIn']),
  /** Whether something is worth reading, as it stands. Only asking sends anything to a model. */
  worth: (of: WorthOf) => call<Worth>('GET', `worth?${worthOf(of)}`),
  askWorth: (of: WorthOf) => call<Worth>('POST', 'worth', of),
  stopWorth: (of: WorthOf) => call<Worth>('DELETE', `worth?${worthOf(of)}`),
  /** What was checked in an item. Only checking sends anything to a model. */
  facts: (item: number) => call<Fact[]>('GET', `items/${String(item)}/facts`),
  checkFact: (item: number, place: FactPlace) =>
    call<Fact>('POST', `items/${String(item)}/facts`, place),
  fact: (id: number) => call<Fact>('GET', `facts/${String(id)}`),
  explainInBook: (book: number, place: FactPlace) =>
    call<Fact>('POST', `books/${String(book)}/explain`, place),
  stopFact: (id: number) => call<undefined>('DELETE', `facts/${String(id)}`),
  foldReply: (id: number, reply: number, folded: boolean) =>
    call<undefined>('PATCH', `items/${String(id)}/replies/${String(reply)}`, {
      folded,
    } satisfies Schemas['ReplyPatch']),
  removePage: (id: number) => call<undefined>('DELETE', `items/${String(id)}`),
  askForTranscript: (id: number) => call<ItemDetail>('POST', `items/${String(id)}/transcript`),
  removeFeed: (id: number) => call<undefined>('DELETE', `feeds/${String(id)}`),
  items: (query: ItemQuery = {}) => {
    const wanted = Object.entries(query).filter(([, value]) => value !== undefined && value !== '');
    const search = new URLSearchParams(wanted.map(([key, value]) => [key, String(value)]));
    return call<Item[]>('GET', `items?${search.toString()}`);
  },
  /** One item. `q` is the search it was opened from, so the server can say what matched. */
  item: (id: number, q = '') =>
    call<ItemDetail>('GET', `items/${String(id)}${q && `?q=${encodeURIComponent(q)}`}`),
  changeItem: (id: number, patch: ItemPatch) => call<Item>('PATCH', `items/${String(id)}`, patch),
  /** Marks many items read (or unread): the ones named, or a whole list. Says which changed. */
  markRead: (body: Schemas['ReadIn']) => call<Schemas['ReadOut']>('POST', 'items/read', body),
  counts: () => call<Counts>('GET', 'counts'),
  mutes: () => call<Mutes>('GET', 'mutes'),
  /** How many items of the past week a mute would have hidden. */
  tryMute: ({ kind, name }: MuteIn) =>
    call<Schemas['TrialOut']>('GET', `mutes/trial?kind=${kind}&name=${encodeURIComponent(name)}`),
  addMute: (mute: MuteIn) => call<Schemas['MuteOut']>('POST', 'mutes', mute),
  removeMute: (id: number) => call<undefined>('DELETE', `mutes/${String(id)}`),
  notifications: () => call<Notifications>('GET', 'notifications'),
  /** What is left out stays as it is. */
  changeNotifications: (change: Schemas['NotificationsPatch']) =>
    call<Notifications>('PATCH', 'notifications', change),
  setNotifyRule: (rule: NotifyRule) => call<Notifications>('PUT', 'notifications/rule', rule),
  testNotification: () => call<undefined>('POST', 'notifications/test'),
  tags: () => call<Tag[]>('GET', 'tags'),
  /** Sets all of an item's tags: one left out is removed. */
  tagItem: ({ id, tags }: { id: number; tags: string[] }) =>
    call<Item>('PUT', `items/${String(id)}/tags`, { tags } satisfies Schemas['TagsIn']),
  tagHighlight: ({ id, tags }: { id: number; tags: string[] }) =>
    call<Highlight>('PUT', `highlights/${String(id)}/tags`, { tags } satisfies Schemas['TagsIn']),
  /** Those in books too, which are given only to an app that asks for them. */
  highlights: () => call<Highlight[]>('GET', 'highlights?books=true'),
  todaysHighlights: () => call<Highlight[]>('GET', 'highlights/today?books=true'),
  highlightsAsMarkdown: (ids: number[]) =>
    call<Schemas['MarkdownOut']>('POST', 'highlights/markdown', {
      ids,
    } satisfies Schemas['MarkdownIn']),
  /** `of` is what the passage is in: an item ("items/3"), an answer ("asks/5"), a
   * digest ("digests/daily/2026-12-26") or a book ("books/2"). */
  addHighlight: ({
    of,
    ...place
  }: Pick<Schemas['HighlightIn'], 'reply' | 'unit' | 'start' | 'end' | 'end_unit' | 'quote'> & {
    of: string;
    colour?: Highlight['colour'];
  }) => call<Highlight>('POST', `${of}/highlights`, place),
  noteHighlight: ({ id, note }: { id: number; note: string }) =>
    call<Highlight>('PATCH', `highlights/${String(id)}`, {
      note,
    } satisfies Schemas['HighlightChange']),
  colourHighlight: ({ id, colour }: { id: number; colour: Highlight['colour'] }) =>
    call<Highlight>('PATCH', `highlights/${String(id)}`, {
      colour,
    } satisfies Schemas['HighlightChange']),
  removeHighlight: (id: number) => call<undefined>('DELETE', `highlights/${String(id)}`),
  asks: (limit?: number) => call<Ask[]>('GET', `asks${limit ? `?limit=${String(limit)}` : ''}`),
  removeConversation: (id: number) => call<undefined>('DELETE', `asks/${String(id)}`),
  ask: (question: Schemas['AskIn']) => call<Ask>('POST', 'asks', question),
  aiKeys: () => call<AiKey[]>('GET', 'ai/keys'),
  setAiKey: ({ provider, key }: { provider: AiKey['provider']; key: string }) =>
    call<AiKey>('PUT', `ai/keys/${provider}`, { key } satisfies Schemas['KeyIn']),
  removeAiKey: (provider: AiKey['provider']) => call<undefined>('DELETE', `ai/keys/${provider}`),
  aiPrices: () => call<AiPrice[]>('GET', 'ai/prices'),
  setAiPrice: (price: AiPrice) => call<AiPrice>('PUT', 'ai/prices', price),
  watches: () => call<Watches>('GET', 'watches'),
  matches: (id: number, limit?: number) =>
    call<Watches['matches']>(
      'GET',
      `watches/${String(id)}/matches${limit ? `?limit=${String(limit)}` : ''}`,
    ),
  addWatch: (watch: Schemas['WatchIn']) => call<Watches>('POST', 'watches', watch),
  /** Changes a watch's words, or switches it on or off, or on or off for X. What is left out stays as it is. */
  setWatch: ({ id, ...change }: { id: number } & Schemas['WatchSwitch']) =>
    call<Watches>('PATCH', `watches/${String(id)}`, change),
  newsletters: () => call<Newsletters>('GET', 'sources/newsletters'),
  blockSender: (id: number, blocked: boolean) =>
    call<Newsletters>('PATCH', `sources/newsletters/senders/${String(id)}`, {
      blocked,
    } satisfies Schemas['SenderPatch']),
  unsubscribe: (id: number) =>
    call<Newsletters>('POST', `sources/newsletters/senders/${String(id)}/unsubscribe`),
  x: () => call<X>('GET', 'sources/x'),
  setXToken: (token: string) => call<X>('PUT', 'sources/x', { token } satisfies Schemas['XToken']),
  forgetX: () => call<X>('DELETE', 'sources/x'),
  removeWatch: (id: number) => call<Watches>('DELETE', `watches/${String(id)}`),
  digests: () => call<Digests>('GET', 'digests'),
  digest: (kind: Digest['kind'], day: string) => call<Digest>('GET', `digests/${kind}/${day}`),
  writeAgain: (kind: Digest['kind'], day: string) =>
    call<Digest>('POST', `digests/${kind}/${day}/again`),
  /** Switches digests on or off. Seven o'clock is the owner's, so the browser says where it is. */
  setDigests: (on: boolean) =>
    call<Digests>('PUT', 'digests/on', {
      on,
      time_zone: Intl.DateTimeFormat().resolvedOptions().timeZone,
    } satisfies Schemas['DigestSwitch']),
  aiLimit: () => call<AiLimit>('GET', 'ai/limit'),
  setAiLimit: (limit: number | null) =>
    call<AiLimit>('PUT', 'ai/limit', { limit } satisfies Schemas['Limit']),
  aiUsage: (period: 'this' | 'last') => call<AiUsage>('GET', `ai/usage?period=${period}`),
  activity: (show: ActivityShow, limit?: number) =>
    call<ActivityLine[]>('GET', `activity?show=${show}${limit ? `&limit=${String(limit)}` : ''}`),
  checks: () => call<Checks>('GET', 'sources/checks'),
  /** Has the worker look at a source now. Refused if that was asked in the last five minutes. */
  checkSource: (source: Checks['checking'][number]) =>
    call<Checks>('POST', `sources/${source}/check`),
  aiFeatures: () => call<AiChoice[]>('GET', 'ai/features'),
  setAiFeature: ({ feature, ...choice }: { feature: AiChoice['feature'] } & Schemas['ChoiceIn']) =>
    call<AiChoice>('PUT', `ai/features/${feature}`, choice satisfies Schemas['ChoiceIn']),
  youtube: () => call<YouTube>('GET', 'sources/youtube'),
  setYouTubeCredentials: (credentials: Schemas['YouTubeCredentials']) =>
    call<YouTube>('PUT', 'sources/youtube/credentials', credentials),
  disconnectYouTube: () => call<YouTube>('DELETE', 'sources/youtube'),
  hackerNews: () => call<Connection>('GET', 'sources/hacker-news'),
  setHackerNews: (enabled: boolean) =>
    call<Connection>('PUT', 'sources/hacker-news', {
      enabled,
    } satisfies Schemas['ConnectionIn']),
  setLockSettings: (minutes: LockMinutes) =>
    call<Schemas['LockSettings']>('PUT', 'lock-settings', {
      minutes,
    } satisfies Schemas['LockSettings']),
};
