import type { ItemDetail } from '../api/client';
import { Blocks } from './Blocks';
import { Described } from './Described';

/**
 * The pages a Hacker News post links to, each with its article folded under the post as a
 * video's long description is (owner's request, 2026-12-06; not in the handoff): the page's
 * name leads to it, and the line under its first words unfolds the rest. The server fetched
 * and cleaned each when the post was opened; this browser asks the page's site for nothing.
 * The words are the page's, not the post's, so nothing in them can be highlighted.
 */
export function LinkedPages({ pages }: { pages: ItemDetail['pages'] }) {
  return pages.map((page) => (
    <section
      key={page.href}
      aria-label={`Linked page: ${page.title || page.site}`}
      className="mb-16 flex flex-col gap-8 rounded-6 border border-line bg-card p-16"
    >
      <div className="flex min-w-0 flex-col gap-2">
        {/* Pressed, it asks what to do with the page, as any link that leaves Munim does. */}
        <a href={page.href} target="_blank" rel="noreferrer" className="font-semibold text-pretty">
          {page.title || page.site}
        </a>
        <span className="text-meta text-mute">{page.site}</span>
      </div>
      <Described>
        <Blocks blocks={page.blocks} marks={undefined} />
      </Described>
    </section>
  ));
}
