import { say, useHidden } from '../shell/Undo';
import { keepPreviousData, useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useState } from 'react';
import {
  api,
  type Ask,
  type Digest,
  type Item,
  type ItemDetail,
  type ItemPatch,
  type ItemQuery,
  type Watches,
  type X,
  reason,
  sessionOver,
} from '../api/client';
import { useReader, type Scope } from './store';

// shortcut: the page asks again every minute to pick up what the worker has fetched; switch to
// server-sent events if a minute proves too slow or the asking too wasteful.
const ASK_AGAIN_MS = 60_000;

/** How many items a list asks for at a time, as the server gives them. */
export const PAGE = 200;

/** The owner's feeds. Shared by the sidebar's count and the RSS screen. */
export const useFeeds = () =>
  useQuery({ queryKey: ['feeds'], queryFn: api.feeds, refetchInterval: ASK_AGAIN_MS });

/**
 * A list of items. While a changed query loads, the previous rows stay on screen, so typing in
 * the search field does not blank the list.
 */
export const useItems = (query: ItemQuery = {}, enabled = true) => {
  const hidden = useHidden();
  return useQuery({
    queryKey: ['items', query],
    queryFn: () => api.items(query),
    refetchInterval: ASK_AGAIN_MS,
    placeholderData: keepPreviousData,
    enabled,
    // What was just removed and can still be brought back is already out of every list.
    select: (list) =>
      hidden.size ? list.filter((item) => !hidden.has(`item:${String(item.id)}`)) : list,
  });
};

/** One item opened: its text, replies and address. Not asked for until there is an id. */
export const useItem = (id: number | undefined, q = '') =>
  useQuery({
    queryKey: ['item', id, q],
    queryFn: () => api.item(id ?? 0, q),
    enabled: id !== undefined,
    // While the search that opened it is still being typed, the same item stays on screen.
    placeholderData: (previous, was) => (was?.queryKey[1] === id ? previous : undefined),
    // The worker looks up the titles of the pages it links to, a few at a time: while some are
    // still to come, the item is asked for again.
    // Less and less often, since each asking brings the whole item again.
    // A transcript the owner asked for is fetched by the worker too, and comes in seconds.
    refetchInterval: (query) =>
      query.state.data?.transcript === 'asked'
        ? 3000
        : query.state.data?.links_pending
          ? Math.min(30_000, 4000 * 2 ** Math.min(query.state.dataUpdateCount - 1, 3))
          : false,
  });

/** Asks for a video's transcript. The item as the server now has it, `asked`, goes into the
 * open item, which is then asked for again until the transcript has come or cannot. */
export function useAskForTranscript() {
  const queries = useQueryClient();
  return useMutation({
    mutationFn: api.askForTranscript,
    onSuccess: (item) => {
      queries.setQueriesData({ queryKey: ['item', item.id] }, item);
    },
  });
}

/** The numbers beside the sidebar's rows. */
export const useCounts = () =>
  useQuery({ queryKey: ['counts'], queryFn: api.counts, refetchInterval: ASK_AGAIN_MS });

/** An item as a change answers it, in place of what is held. That answer does not say where
 * else the item's story is, so what was known of it stays. */
const told = <T extends Item>(was: T, item: Item): T => ({ ...was, ...item, also: was.also });

/**
 * Marks an item read, saved or queued. The row as the server now has it goes straight into
 * every list that holds it and into the open item, so nothing is asked for that is already
 * known. Marking read moves nothing between lists: only the counts are asked again. Saving and
 * queueing change which lists an item is in, and how many of a feed's articles would outlive it.
 */
export function useChangeItem() {
  const queries = useQueryClient();
  return useMutation({
    mutationFn: ({ id, ...patch }: ItemPatch & { id: number }) => api.changeItem(id, patch),
    // Read or unread is shown at once: opening an item marks it read, and what depends on that
    // (Mark as unread, over its text) must not arrive a moment later and move the text.
    onMutate: ({ id, read }) => {
      if (read === undefined || read === null) return;
      queries.setQueriesData<Item[]>({ queryKey: ['items'] }, (rows) =>
        rows?.map((row) =>
          // Read once: opening a copy of a story reads the row that stands for it.
          row.id === id ||
          (read && row.also?.some((place) => place.id === id && place.source !== 'NL'))
            ? { ...row, unread: !read }
            : row,
        ),
      );
    },
    onError: (error, { read, saved }) => {
      // Opening an item marks it read by the way: only what was asked for is told of.
      if (read !== true && !sessionOver(error))
        say(`${saved === true ? 'Not saved' : 'Not changed'}. ${reason(error)}`);
      return queries.invalidateQueries({ queryKey: ['items'] });
    },
    onSuccess: (item, { saved, later }) => {
      // An answer about the open item that was on its way is older than this change. Only a
      // refresh of an item already here is given up: its first load is what draws it.
      void queries.cancelQueries({
        queryKey: ['item', item.id],
        predicate: (query) => query.state.data !== undefined,
      });
      queries.setQueriesData<Item[]>({ queryKey: ['items'] }, (rows) =>
        rows?.map((row) => (row.id === item.id ? told(row, item) : row)),
      );
      queries.setQueriesData<ItemDetail>(
        { queryKey: ['item', item.id] },
        (open) => open && told(open, item),
      );
      const moved = saved !== undefined || later !== undefined;
      return Promise.all(
        (moved ? ['items', 'counts', 'feeds'] : ['counts']).map((key) =>
          queries.invalidateQueries({ queryKey: [key] }),
        ),
      );
    },
  });
}

/** Takes an item off Read later or Saved, and says so with the way to put it back. */
export function useTakeOff(from: 'later' | 'saved') {
  const { mutate } = useChangeItem();
  return (id: number) => {
    mutate(
      { id, [from]: false },
      {
        onSuccess: () => {
          say(`Removed from ${from === 'later' ? 'Read later' : 'Saved'}`, () => {
            mutate({ id, [from]: true });
          });
        },
      },
    );
  };
}

/**
 * Marks many items read at once, or takes that back. Which rows changed is the server's to
 * say, so the lists and the counts are asked for again.
 */
export function useMarkRead() {
  const queries = useQueryClient();
  return useMutation({
    mutationFn: api.markRead,
    onSuccess: () =>
      Promise.all(
        ['items', 'counts', 'feeds'].map((key) => queries.invalidateQueries({ queryKey: [key] })),
      ),
  });
}

/**
 * Notes how far down an item the owner has read. Written into the lists and the open item that
 * hold it, as any change to an item is; nothing else could have changed, so nothing is asked for.
 */
export function useNoteProgress() {
  const queries = useQueryClient();
  return useMutation({
    mutationFn: ({ id, progress }: { id: number; progress: number }) =>
      api.changeItem(id, { progress }),
    onSuccess: (item) => {
      queries.setQueriesData<Item[]>({ queryKey: ['items'] }, (rows) =>
        rows?.map((row) => (row.id === item.id ? told(row, item) : row)),
      );
      queries.setQueriesData<ItemDetail>(
        { queryKey: ['item', item.id] },
        (open) => open && told(open, item),
      );
    },
  });
}

/** Every highlight, newest first. */
export const useHighlights = () => useQuery({ queryKey: ['highlights'], queryFn: api.highlights });

/** The three highlights Today shows, the same all day. */
export const useTodaysHighlights = () =>
  useQuery({ queryKey: ['highlights', 'today'], queryFn: api.todaysHighlights });

/** One highlight as Markdown: what the Highlights screen shows of the file. */
export const useMarkdownOf = (id: number | undefined) =>
  useQuery({
    queryKey: ['highlights', 'markdown', id],
    queryFn: () => api.highlightsAsMarkdown(id === undefined ? [] : [id]),
    enabled: id !== undefined,
  });

/** What changes when a highlight is made, noted or removed: the list, its count, and the item. */
function useHighlightChange<In, Out>(mutationFn: (input: In) => Promise<Out>) {
  const queries = useQueryClient();
  return useMutation({
    mutationFn,
    onSuccess: () =>
      Promise.all(
        // The feeds too: each says how many of its articles would outlive it.
        ['highlights', 'item', 'counts', 'feeds'].map((key) =>
          queries.invalidateQueries({ queryKey: [key] }),
        ),
      ),
  });
}
export const useAddHighlight = () => useHighlightChange(api.addHighlight);
/** A highlight's own tags. The list of tags follows, since one may be new or gone. */
export function useTagHighlight() {
  const queries = useQueryClient();
  return useMutation({
    mutationFn: api.tagHighlight,
    onSuccess: () =>
      Promise.all(
        ['highlights', 'tags'].map((key) => queries.invalidateQueries({ queryKey: [key] })),
      ),
  });
}

/** Every tag in use, with how much is under each: the sidebar's rows and what a field offers. */
export const useTags = () => useQuery({ queryKey: ['tags'], queryFn: api.tags });

/**
 * Sets an item's tags. The item as the server now has it goes into the lists and the open
 * item that hold it; the tags, each tag's own list, and the feeds (a tagged article outlives
 * its feed) are asked for again.
 */
export function useTagItem() {
  const queries = useQueryClient();
  return useMutation({
    mutationFn: api.tagItem,
    onSuccess: (item) => {
      queries.setQueriesData<ItemDetail>(
        { queryKey: ['item', item.id] },
        (open) => open && told(open, item),
      );
      return Promise.all(
        ['tags', 'items', 'feeds'].map((key) => queries.invalidateQueries({ queryKey: [key] })),
      );
    },
  });
}
export const useNoteHighlight = () => useHighlightChange(api.noteHighlight);
export const useColourHighlight = () => useHighlightChange(api.colourHighlight);
export const useRemoveHighlight = () => useHighlightChange(api.removeHighlight);

/**
 * "Today", "Yesterday", "Mon", "3 Nov": the day something was done, as the Highlights screen
 * words it. Days are the owner's own, not UTC's.
 */
export function day(iso: string, now: number): string {
  const then = new Date(iso);
  const midnight = (date: Date) => new Date(date.getFullYear(), date.getMonth(), date.getDate());
  const days = Math.round((midnight(new Date(now)).getTime() - midnight(then).getTime()) / 864e5);
  if (days <= 0) return 'Today';
  if (days === 1) return 'Yesterday';
  if (days < 7) return then.toLocaleDateString('en', { weekday: 'short' });
  return then.toLocaleDateString('en-GB', { day: 'numeric', month: 'short' });
}

/**
 * Saves a web page by its address. The server fetches it before it answers. Named, so that
 * Read later can show one sent from the command palette.
 */
export function useSavePage() {
  const queries = useQueryClient();
  return useMutation({
    mutationKey: ['page'],
    mutationFn: (url: string) => api.savePage(url),
    onSuccess: () =>
      Promise.all(['items', 'counts'].map((key) => queries.invalidateQueries({ queryKey: [key] }))),
  });
}

/**
 * Whether an open item shows its AI box. Hidden until the owner asks for it; the choice is kept
 * on the server, and shown at once when it changes.
 */
export function useAiTools() {
  const queries = useQueryClient();
  // It changes only when the owner changes it, which is said below: never asked again by itself.
  const state = useQuery({ queryKey: ['ai-tools'], queryFn: api.aiTools, staleTime: Infinity });
  const set = useMutation({
    mutationKey: ['ai-tools'],
    mutationFn: api.setAiTools,
    onMutate: async (shown) => {
      // An answer still on its way was asked for before this change, and says what was so
      // before it: it is given up, or it would hide the box again for a moment, and the box
      // would come back without the cursor (two runs in forty under load, 2026-12-07).
      await queries.cancelQueries({ queryKey: ['ai-tools'] });
      queries.setQueryData(['ai-tools'], { shown });
    },
    // Asked for again only once nothing else is changing it: the answer to an earlier change
    // must not overwrite a later one.
    onSettled: () => {
      if (queries.isMutating({ mutationKey: ['ai-tools'] }) === 1) {
        return queries.invalidateQueries({ queryKey: ['ai-tools'] });
      }
    },
  });
  // Until the server has said, it is hidden: the box does not flash up and go.
  const shown = state.data?.shown ?? false;
  return {
    shown,
    toggle: () => {
      set.mutate(!shown);
    },
    show: () => {
      if (!shown) set.mutate(true);
    },
  };
}

/** Folds a reply or unfolds it. It is shown at once, and the server remembers it. */
export function useFoldReply() {
  const queries = useQueryClient();
  return useMutation({
    mutationFn: ({ id, reply, folded }: { id: number; reply: number; folded: boolean }) =>
      api.foldReply(id, reply, folded),
    onMutate: ({ id, reply, folded }) => {
      queries.setQueriesData<ItemDetail>(
        { queryKey: ['item', id] },
        (was) =>
          was && {
            ...was,
            comments: was.comments.map((c, n) => (n === reply ? { ...c, folded } : c)),
          },
      );
    },
    // Whether or not it was kept: what the server holds is what is shown.
    onSettled: (_done, _failed, { id }) => queries.invalidateQueries({ queryKey: ['item', id] }),
  });
}

export function useNewsletters() {
  return useQuery({ queryKey: ['newsletters'], queryFn: api.newsletters });
}

/** Blocks a sender or lets it back in. The server answers with every sender as it now is. */
export function useBlockSender() {
  const queries = useQueryClient();
  return useMutation({
    mutationFn: ({ id, blocked }: { id: number; blocked: boolean }) => api.blockSender(id, blocked),
    onSuccess: (state) => {
      queries.setQueryData(['newsletters'], state);
    },
  });
}

/** Sends the sender's own one-click unsubscribe request, and blocks it. */
export function useUnsubscribe() {
  const queries = useQueryClient();
  return useMutation({
    mutationFn: api.unsubscribe,
    onSuccess: (state) => {
      queries.setQueryData(['newsletters'], state);
    },
  });
}

/** Removes a page the owner saved. Its highlights and watch matches go with it. */
export function useRemovePage() {
  const queries = useQueryClient();
  return useMutation({
    mutationFn: api.removePage,
    // Not the item itself: it is gone, and asking for it again would only fail.
    onSuccess: () =>
      Promise.all(
        ['items', 'counts', 'highlights', 'watches'].map((key) =>
          queries.invalidateQueries({ queryKey: [key] }),
        ),
      ),
  });
}

/** Removes the conversation a question is in, with the highlights made in its answers. */
export function useRemoveConversation() {
  const queries = useQueryClient();
  return useMutation({
    mutationFn: api.removeConversation,
    onSuccess: () =>
      Promise.all(
        ['asks', 'highlights', 'counts'].map((key) =>
          queries.invalidateQueries({ queryKey: [key] }),
        ),
      ),
  });
}

/** How long ago, in the stream's short form: "12m", "6h", "3d". */
export function age(iso: string, now: number): string {
  const minutes = Math.max(0, Math.floor((now - Date.parse(iso)) / 60_000));
  if (minutes < 60) return `${String(minutes)}m`;
  if (minutes < 60 * 24) return `${String(Math.floor(minutes / 60))}h`;
  return `${String(Math.floor(minutes / (60 * 24)))}d`;
}

/** "6 items · 1 h 30 min": how much reading a list holds. */
export function readingTotal(each: readonly number[]) {
  const minutes = each.reduce((n, one) => n + one, 0);
  const time =
    minutes >= 60
      ? `${String(Math.floor(minutes / 60))} h ${String(minutes % 60)} min`
      : `${String(minutes)} min`;
  return `${String(each.length)} ${each.length === 1 ? 'item' : 'items'} · ${time}`;
}

/** The sources whose items are a text to read, with no replies: articles, pages, emails. */
export const TEXTS: readonly string[] = ['RSS', 'WEB', 'NL'];

export const KINDS = ['Video', 'Thread', 'Post', 'Article'] as const;
export type Kind = (typeof KINDS)[number];

/** What sort of thing an item is, for the Saved screen. */
export function kindOf(item: Pick<Item, 'source' | 'media'>): Kind {
  if (item.media === 'Video') return 'Video';
  if (TEXTS.includes(item.source)) return 'Article';
  if (item.source === 'X') return 'Post';
  return 'Thread';
}

/** What Munim holds of a saved item. */
export function heldOf(item: Pick<Item, 'source' | 'media' | 'replies'>): string {
  if (TEXTS.includes(item.source)) return 'Full text';
  const comments = `${String(item.replies)} ${item.replies === 1 ? 'comment' : 'comments'}`;
  return item.replies ? comments : 'Text';
}

/** Whether Hacker News is switched on, and how its last fetch went. */
export const useHackerNews = () =>
  useQuery({ queryKey: ['hacker-news'], queryFn: api.hackerNews, refetchInterval: ASK_AGAIN_MS });

/** Switches Hacker News on or off. Its stories arrive once the worker has fetched them. */
export function useSetHackerNews() {
  const queries = useQueryClient();
  return useMutation({
    mutationFn: api.setHackerNews,
    onSuccess: (now) => {
      queries.setQueryData(['hacker-news'], now);
    },
  });
}

/** Each scope as the server knows it. */
const SCOPE_CODES = {
  Everything: 'everything',
  Saved: 'saved',
  'This week': 'week',
  'Open item': 'item',
  Tag: 'tag',
  Feed: 'feed',
} as const satisfies Record<Scope, Ask['scope']>;

/**
 * The watches and the latest items that matched them. On the Watches screen they are looked for
 * again every so often (`fresh`): a topic is judged by the worker, some moments after it is added.
 */
export const useWatches = (fresh = false) => {
  const hidden = useHidden();
  return useQuery({
    queryKey: ['watches'],
    queryFn: api.watches,
    refetchInterval: fresh ? 15_000 : false,
    // A watch just removed, which Undo can still bring back, is already out of the list.
    select: (told) =>
      hidden.size
        ? { ...told, watches: told.watches.filter((w) => !hidden.has(`watch:${String(w.id)}`)) }
        : told,
  });
};

/** Everything one watch has found, newest first. */
export const useMatches = (id: number, limit?: number) =>
  useQuery({
    queryKey: ['matches', id, limit],
    queryFn: () => api.matches(id, limit),
    placeholderData: keepPreviousData,
  });

/** What changes when a watch is added, switched or removed: the watches, and the sidebar's count. */
function useWatchChange<In>(mutationFn: (input: In) => Promise<Watches>) {
  const queries = useQueryClient();
  return useMutation({
    mutationFn,
    onSuccess: (watches) => {
      queries.setQueryData(['watches'], watches);
      return Promise.all(
        ['counts', 'matches'].map((key) => queries.invalidateQueries({ queryKey: [key] })),
      );
    },
  });
}
/** Whether Munim has a token for X, and how its last search went. */
export const useX = () => useQuery({ queryKey: ['x'], queryFn: api.x });

function useXChange<In>(mutationFn: (input: In) => Promise<X>) {
  const queries = useQueryClient();
  return useMutation({
    mutationFn,
    onSuccess: (state) => {
      queries.setQueryData(['x'], state);
    },
  });
}
export const useSetXToken = () => useXChange(api.setXToken);
export const useForgetX = () => useXChange(api.forgetX);

export const useAddWatch = () => useWatchChange(api.addWatch);
export const useSetWatch = () => useWatchChange(api.setWatch);
export const useRemoveWatch = () => useWatchChange(api.removeWatch);

/**
 * The latest daily and weekly digest, and whether they are being written. Switched on with
 * none yet, it is looked for again every so often: the worker writes it, not this request.
 */
export const useDigests = () =>
  useQuery({
    queryKey: ['digests'],
    queryFn: api.digests,
    refetchInterval: (query) => (query.state.data?.on && !query.state.data.daily ? 10_000 : false),
  });

/** The digest of one day. While it is being written it is looked for again every few seconds. */
export const useDigest = (kind: Digest['kind'], day: string | undefined) =>
  useQuery({
    queryKey: ['digest', kind, day],
    queryFn: () => api.digest(kind, day ?? ''),
    enabled: day !== undefined,
    refetchInterval: (query) => (isWriting(query.state.data) ? 3000 : false),
  });

/** One the worker has been asked to try again, and has not yet written or given up. */
export const isWriting = (digest: Digest | undefined) =>
  !!digest && !digest.lead && !digest.problem;

/** Has the model asked once more for a digest that could not be written. */
export function useWriteAgain() {
  const queries = useQueryClient();
  return useMutation({
    mutationFn: ({ kind, day }: Pick<Digest, 'kind' | 'day'>) => api.writeAgain(kind, day),
    onSuccess: (digest) => {
      queries.setQueryData(['digest', digest.kind, digest.day], digest);
    },
  });
}

export function useSetDigests() {
  const queries = useQueryClient();
  return useMutation({
    mutationFn: api.setDigests,
    onSuccess: (digests) => {
      queries.setQueryData(['digests'], digests);
    },
  });
}

/**
 * What was asked and answered. While an answer is being written it is asked for a few times a
 * second, so the words are seen as they arrive.
 */
export const useAsks = (limit?: number) => {
  const hidden = useHidden();
  return useQuery({
    queryKey: ['asks', limit],
    queryFn: () => api.asks(limit),
    placeholderData: keepPreviousData,
    refetchInterval: (query) =>
      query.state.data?.some((asked) => asked.status === 'pending') ? 400 : false,
    select: (list) =>
      hidden.size ? list.filter((asked) => !hidden.has(`ask:${String(asked.id)}`)) : list,
  });
};

/**
 * Sends a question to the server, where the worker puts it to the model: the answer comes to
 * the Ask screen as it is written. Returns false, sending nothing, if the question is blank.
 * `item` is the open item, for a question about it. `follows` is the earlier question this
 * one follows up: it is then asked of what that one was, whatever the scope chosen now.
 */
export function useAsk() {
  const { state, update } = useReader();
  const queries = useQueryClient();
  const send = useMutation({
    // Named, so that the Ask screen can say which questions could not be sent.
    mutationKey: ['ask'],
    mutationFn: api.ask,
    onSuccess: () => queries.invalidateQueries({ queryKey: ['asks'] }),
  });
  return (question: string, scope: Scope = state.scope, item = state.openItem, follows?: Ask) => {
    const text = question.trim();
    if (!text) return false;
    if (follows) {
      send.mutate({ question: text, scope: follows.scope, follows: follows.id });
      return true;
    }
    // A new question is the latest conversation, which is the one Ask then shows.
    update({ scope, openItem: item, conversation: undefined });
    send.mutate({
      question: text,
      scope: SCOPE_CODES[scope],
      item_id: scope === 'Open item' ? (item ?? null) : null,
      ...(scope === 'Tag' && { tag: state.tag }),
      ...(scope === 'Feed' && { feed_id: state.feed }),
    });
    return true;
  };
}

/**
 * The questions as conversations, the one last added to first. The questions about one item
 * are one conversation; any other question starts one, which its follow-ups join. Within a
 * conversation the questions are in the order asked.
 */
export function conversations(asks: readonly Ask[]): Ask[][] {
  // Each conversation, found by its item and by any of its questions.
  const groups = new Map<string, Ask[]>();
  // Where each conversation's last question is in the list, which is oldest first.
  const latest = new Map<Ask[], number>();
  asks.forEach((asked, n) => {
    const item = asked.about ? `item ${String(asked.about.item_id)}` : undefined;
    const group =
      (item === undefined ? undefined : groups.get(item)) ??
      groups.get(`ask ${String(asked.follows)}`) ??
      [];
    group.push(asked);
    if (item) groups.set(item, group);
    groups.set(`ask ${String(asked.id)}`, group);
    latest.set(group, n);
  });
  return [...latest.keys()].sort((a, b) => (latest.get(b) ?? 0) - (latest.get(a) ?? 0));
}

/** `value`, once it has stopped changing for `ms`: a search is not sent at every letter. */
export function useSettled<T>(value: T, ms: number): T {
  const [settled, setSettled] = useState(value);
  useEffect(() => {
    const waiting = setTimeout(() => {
      setSettled(value);
    }, ms);
    return () => {
      clearTimeout(waiting);
    };
  }, [value, ms]);
  return settled;
}
