import { useMemo, useState, type ComponentProps, type ReactNode } from 'react';
import { cx } from '../ui/cx';
import type { ItemDetail } from '../api/client';
import { within, type Range } from './found';
import { isBare, nameOf, onlyLinksTo } from './links';
import { Marked } from './Marked';
import { Player } from './Player';
import { Drawing, PencilLines, Sign } from './Pencil';
import {
  drawnWithin,
  hasLines,
  isNoted,
  unitCount,
  type Block,
  type Drawn,
  type Marks,
  type Place,
  type Span,
} from './units';

/** Running totals: where each thing starts, given how long each one is. */
const starts = (lengths: readonly number[]) =>
  lengths.reduce<number[]>((at, length, i) => [...at, (at[i] ?? 0) + length], [0]).slice(0, -1);
const firstUnits = (blocks: readonly Block[]) => starts(blocks.map(unitCount));
const startsOf = (spans: readonly Span[]) => starts(spans.map((span) => span.text.length));

// What each part of a piece of code is drawn in (owner's request, 2026-12-07). The server says
// what each part is (`reader/code.py`); the iPhone has the same colours (`Blocks.swift`).
const CODE = {
  keyword: 'text-a4',
  string: 'text-ok',
  comment: 'text-mute italic',
  number: 'text-accent',
  name: 'text-a2',
  '': undefined,
};

// An article's line: the owner's size, line spacing and width (`theme.ts`), the design's by default.
const READ = 'max-w-(--read-width) text-item leading-item text-pretty';

/**
 * An item's text, drawn from the blocks the server made of it. Every source's text arrives in
 * this one shape, and none of it as markup: each block and each mark is drawn here, so nothing a
 * source sends can run or restyle the page.
 */
export function Blocks({
  blocks,
  where,
  marks,
  drawings,
  links,
  compact = false,
  from = 0,
  without,
  className,
}: {
  blocks: readonly Block[];
  /** The item these blocks belong to, and which reply if they are one: a selection in them is
   * saved as a highlight there. Without it they are not the item's own text (a page it links
   * to): they have no units, so nothing in them is highlighted or scrolled to. */
  where?: { item: number; reply: number | null };
  /** What to mark in each unit of the text: highlights, and what a search matched. */
  marks: readonly Marks[] | undefined;
  /** What was drawn on the pictures of the item, by a picture's number among them. */
  drawings?: readonly Place[];
  /** What is known of the pages the item links to: each link is shown with its site's icon,
   * and a bare address by the page's title. */
  links?: readonly Linked[];
  /** The number of these blocks' first unit, when they are drawn apart from the ones before
   * them in the same text. */
  from?: number;
  /** The addresses of pages shown under this text: a line that is only a link to one of
   * them is not drawn, since the page's own card says it. Its unit is still counted. */
  without?: readonly string[];
  /** For a reply: the size of the text around it, and less space between blocks. */
  compact?: boolean;
  className?: string;
}) {
  // A reply wraps as the design draws it; only reading text is balanced.
  const read = compact ? '' : READ;
  // The number of each block's first unit. A highlight is stored by its unit's number.
  const first = useMemo(() => firstUnits(blocks).map((unit) => unit + from), [blocks, from]);
  const known = useMemo(() => new Map(links?.map((link) => [link.href, link])), [links]);
  /** The runs of one unit, each given the part of the unit's marks that falls in it. */
  const run = (unit: number, spans: readonly Span[]) =>
    startsOf(spans).map((at, i) => {
      const span = spans[i];
      return (
        span && (
          <Run
            key={i}
            span={span}
            link={span.href ? known.get(span.href) : undefined}
            marked={within(marks?.[unit]?.marked ?? [], at, span.text.length)}
            found={within(marks?.[unit]?.found ?? [], at, span.text.length)}
            pencilled={drawnWithin(marks?.[unit]?.pencilled ?? [], at, span.text.length)}
            judged={marks?.[unit]?.judged?.flatMap((said) =>
              within([said.range], at, span.text.length).map((range) => ({
                ...said,
                range,
                first: said.range[0] >= at,
              })),
            )}
          />
        )
      );
    });

  const own = marks?.slice(from, from + blocks.reduce((n, block) => n + unitCount(block), 0));
  const lined = where && own?.some(hasLines);

  return (
    // A long address has nowhere to break, and would run out of a narrow pane.
    <div
      data-highlight-item={where?.item}
      data-highlight-reply={where && (where.reply ?? '')}
      className={cx(
        'flex flex-col font-item wrap-anywhere',
        lined && 'relative',
        compact ? 'gap-8 text-item-reply leading-item-reply' : 'gap-16',
        className,
      )}
    >
      {lined && own && <PencilLines marks={own} from={from} />}
      {blocks.map((block, i) => {
        const unit = first[i] ?? 0;
        switch (block.type) {
          case 'paragraph':
            if (without && onlyLinksTo(block.spans, without)) return null;
            // pre-line keeps the line breaks an author put inside a paragraph, as in verse.
            return (
              <p key={i} data-unit={where && unit} className={cx(read, 'whitespace-pre-line')}>
                {run(unit, block.spans)}
              </p>
            );
          case 'heading':
            return block.level === 2 ? (
              <h3
                key={i}
                data-unit={where && unit}
                className="pt-8 text-item-head leading-title font-semibold"
              >
                {run(unit, block.spans)}
              </h3>
            ) : (
              <h4 key={i} data-unit={where && unit} className="text-item font-semibold">
                {run(unit, block.spans)}
              </h4>
            );
          case 'quote': {
            // A quotation of several paragraphs arrives as several blocks: draw them as one.
            if (i > 0 && blocks.at(i - 1)?.type === 'quote') return null;
            const paragraphs: (readonly Span[])[] = [];
            for (const next of blocks.slice(i)) {
              if (next.type !== 'quote') break;
              paragraphs.push(next.spans);
            }
            return (
              <blockquote
                key={i}
                className={cx(read, 'flex flex-col gap-16 border-l-2 border-line pl-16 text-mute')}
              >
                {paragraphs.map((spans, n) => (
                  <p key={n} data-unit={where && unit + n} className="whitespace-pre-line">
                    {run(unit + n, spans)}
                  </p>
                ))}
              </blockquote>
            );
          }
          case 'list': {
            const List = block.ordered ? 'ol' : 'ul';
            return (
              <List
                key={i}
                className={cx(
                  read,
                  'flex flex-col gap-4 pl-24',
                  block.ordered ? 'list-decimal' : 'list-disc',
                )}
              >
                {block.items.map((spans, n) => (
                  <li key={n} data-unit={where && unit + n} className="whitespace-pre-line">
                    {run(unit + n, spans)}
                  </li>
                ))}
              </List>
            );
          }
          case 'table': {
            const width = block.rows[0]?.length ?? 0;
            const row = (cells: (typeof block.rows)[number], r: number, heading: boolean) => (
              <tr key={r} className="border-b border-line last:border-b-0">
                {cells.map((spans, c) => {
                  // Every cell is a unit, row by row, so words in it can be highlighted.
                  const at = unit + r * width + c;
                  const Cell = heading ? 'th' : 'td';
                  return (
                    <Cell
                      key={c}
                      data-unit={where && at}
                      scope={heading ? 'col' : undefined}
                      className={cx(
                        'min-w-96 px-8 py-8 text-left align-top whitespace-pre-line',
                        heading ? 'bg-card font-semibold' : 'font-normal',
                      )}
                    >
                      {run(at, spans)}
                    </Cell>
                  );
                })}
              </tr>
            );
            const headed = block.head ? 1 : 0;
            return (
              <div
                key={i}
                // A wide table scrolls sideways rather than squeezing its columns, so the
                // keyboard must be able to reach it.
                // eslint-disable-next-line jsx-a11y/no-noninteractive-tabindex
                tabIndex={0}
                className="overflow-x-auto rounded-5 border border-line"
              >
                <table
                  className={cx(compact ? '' : 'text-item leading-item', 'w-full border-collapse')}
                >
                  {block.head && <thead>{row(block.rows[0] ?? [], 0, true)}</thead>}
                  <tbody>
                    {block.rows.slice(headed).map((cells, n) => row(cells, n + headed, false))}
                  </tbody>
                </table>
              </div>
            );
          }
          case 'code':
            return (
              <pre
                key={i}
                // Code scrolls sideways rather than wrapping, so the keyboard must be able to reach it.
                // eslint-disable-next-line jsx-a11y/no-noninteractive-tabindex
                tabIndex={0}
                className="relative overflow-x-auto rounded-5 border border-line bg-card p-8 font-mono text-sm leading-read"
              >
                {/* The language the server took it for, said so that a wrong guess is plain. */}
                {block.lang && (
                  <span className="float-right ml-8 font-sans text-label text-mute select-none">
                    {block.lang}
                  </span>
                )}
                {/* Its parts in their colours, when the server could tell the language; the
                    same text either way. */}
                {block.parts.length
                  ? block.parts.map((part, n) => (
                      <span key={n} className={CODE[part.kind]}>
                        {part.text}
                      </span>
                    ))
                  : block.text}
              </pre>
            );
          case 'image':
            return <Picture key={block.src} src={block.src} alt={block.alt} drawings={drawings} />;
          case 'video':
            return <Player key={block.video} src={block.src} alt={block.alt} video={block.video} />;
        }
      })}
    </div>
  );
}

type Linked = ItemDetail['links'][number];

/** The icon of a link's site, fetched through Munim's server. A site with none shows nothing. */
function SiteIcon({ src, className }: { src: string; className: string }) {
  return (
    <img
      src={src}
      alt=""
      loading="lazy"
      className={className}
      onError={(e) => {
        e.currentTarget.hidden = true;
      }}
    />
  );
}

function Run({
  span,
  link,
  marked,
  found,
  judged,
  pencilled,
}: {
  span: Span;
  link: Linked | undefined;
  marked: readonly Range[];
  found: readonly Range[];
  judged: ComponentProps<typeof Marked>['judged'];
  pencilled: readonly Drawn[];
}) {
  const text = (
    <Marked
      text={span.text}
      marked={marked}
      found={found}
      judged={judged}
      pencilled={pencilled}
      still={Boolean(span.href) || typeof span.to === 'number'}
    />
  );
  const { marks } = span;
  const styled = (
    <span
      className={cx(
        marks.includes('bold') && 'font-semibold',
        marks.includes('italic') && 'italic',
        marks.includes('code') && 'rounded-2 bg-card px-4 font-mono',
      )}
    >
      {text}
    </span>
  );
  // A link holds no button: the sign of a note on its words stands after it.
  const signs = pencilled
    .filter((mark) => !mark.cut && isNoted(mark.place))
    .map(({ place }) => <Sign key={place.id} place={place} />);
  const signed = (words: ReactNode) => (
    <>
      {words}
      {signs}
    </>
  );
  if (typeof span.to === 'number') {
    const to = span.to;
    return signed(
      // A link to another place in the same text (a footnote, the way back from it): it moves
      // the reader there, within Munim, and opens nothing.
      <a
        href={`#unit-${String(to)}`}
        className="underline underline-offset-2"
        onClick={(event) => {
          event.preventDefault();
          event.currentTarget
            .closest('[data-highlight-item]')
            ?.querySelector(`[data-unit="${String(to)}"]`)
            ?.scrollIntoView({ block: 'center' });
        }}
      >
        {marks.length ? styled : text}
      </a>,
    );
  }
  if (!span.href) return marks.length ? styled : text;
  if (isBare(span.text, span.href)) {
    const name = link?.title || nameOf(span.href);
    return signed(
      // A bare address is a card one line tall: its site's icon and the page's title. The
      // title is drawn by CSS and the address stays in the text, unseen, so that the paragraph
      // has the same characters as before and a highlight in it stays where it was made.
      <a
        href={span.href}
        target="_blank"
        rel="noreferrer"
        aria-label={name}
        title={span.href}
        data-title={name}
        className="relative inline-flex h-lh max-w-full items-center gap-4 rounded-4 border border-line bg-card px-8 align-bottom text-accent no-underline after:min-w-0 after:truncate after:content-[attr(data-title)] hover:border-accent"
      >
        {link && <SiteIcon src={link.icon} className="size-14 shrink-0 rounded-2" />}
        {/* What a search matched in the address is not marked: it could not be seen, and
            would be counted as a match the reader can never find. */}
        <span className="sr-only">
          <Marked text={span.text} marked={marked} found={[]} still />
        </span>
      </a>,
    );
  }
  return signed(
    // Underlined as well as coloured, so a link does not depend on colour alone.
    <a
      href={span.href}
      target="_blank"
      rel="noreferrer"
      title={link?.title || undefined}
      className="underline underline-offset-2"
    >
      {link && <SiteIcon src={link.icon} className="mr-4 inline size-12 rounded-2 align-middle" />}
      {marks.length ? styled : text}
    </a>,
  );
}

/** An image, fetched through Munim's server, with what was drawn on it. If it cannot be had, it
 * says so in its place. */
function Picture({
  src,
  alt,
  drawings,
}: {
  src: string;
  alt: string;
  drawings: readonly Place[] | undefined;
}) {
  const own = drawings?.filter((drawing) => src.endsWith(`/images/${String(drawing.unit)}`)) ?? [];
  const [failed, setFailed] = useState(false);
  if (failed) {
    return (
      <p className="rounded-5 border border-line px-8 py-8 text-note text-mute">
        {alt ? `An image could not be loaded: ${alt}` : 'An image could not be loaded.'}
      </p>
    );
  }
  const picture = (
    <img
      src={src}
      alt={alt}
      loading="lazy"
      onError={() => {
        setFailed(true);
      }}
      className="max-w-full self-start rounded-6 border border-line"
    />
  );
  if (!own.length) return picture;
  return (
    <div data-picture={own[0]?.unit} className="relative flex max-w-full self-start">
      {picture}
      <Drawing strokes={own.flatMap((drawing) => drawing.strokes)} />
      <div className="absolute top-8 right-8 flex gap-4">
        {own.map((drawing) => (
          <Sign key={drawing.id} place={drawing} className="my-0! bg-panel" />
        ))}
      </div>
    </div>
  );
}
