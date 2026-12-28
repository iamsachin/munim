import type { ItemDetail } from '../api/client';
import { Blocks } from './Blocks';
import { Described } from './Described';
import { marksFor } from './units';
import { useWorth, withWorth, WorthButton, WorthCard } from './Worth';

const CARD = 'mb-16 flex flex-col gap-8 rounded-6 border border-line bg-card p-16';

/** One of them, and whether it is worth reading, asked of the page alone. */
function LinkedPage({ page }: { page: ItemDetail['pages'][number] }) {
  const worth = useWorth({ url: page.href });
  return (
    <section aria-label={`Linked page: ${page.title || page.site}`} data-page className={CARD}>
      <div className="flex min-w-0 flex-col gap-2">
        {/* Pressed, it asks what to do with the page, as any link that leaves Munim does. */}
        <a href={page.href} target="_blank" rel="noreferrer" className="font-semibold text-pretty">
          {page.title || page.site}
        </a>
        <span className="text-meta text-mute">{page.site}</span>
      </div>
      <WorthButton worth={worth} of="page">
        Is it worth reading?
      </WorthButton>
      <WorthCard worth={worth} />
      <Described>
        <Blocks
          blocks={page.blocks}
          marks={
            worth.data?.status === 'done'
              ? withWorth(marksFor([page.blocks], [], []), worth)[0]
              : undefined
          }
        />
      </Described>
    </section>
  );
}

/**
 * The pages a Hacker News post links to, each with its article folded under the post as a
 * video's long description is (owner's request, 2026-12-06; not in the handoff): the page's
 * name leads to it, and the line under its first words unfolds the rest. The server fetched
 * and cleaned each when the post was opened; this browser asks the page's site for nothing.
 * The words are the page's, not the post's, so nothing in them can be highlighted.
 */
export function LinkedPages({
  pages,
  pending,
}: {
  pages: ItemDetail['pages'];
  /** How many more are being fetched: each has a place that says so until it comes. */
  pending: number;
}) {
  return [
    ...pages.map((page) => <LinkedPage key={page.href} page={page} />),
    // A page still on its way: the shape of its card, with lines where its words will be
    // (owner's request, 2026-12-07), so that it is plain something is coming.
    ...Array.from({ length: pending }, (_, n) => (
      <div
        key={`pending ${String(n)}`}
        role="status"
        aria-label="Fetching the linked page"
        className={`${CARD} motion-safe:animate-pulse`}
      >
        <span className="h-10 w-2/5 rounded-4 bg-line" />
        <span className="h-10 w-full rounded-4 bg-line" />
        <span className="h-10 w-4/5 rounded-4 bg-line" />
      </div>
    )),
  ];
}
