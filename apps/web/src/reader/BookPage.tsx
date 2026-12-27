import { memo, type ReactNode } from 'react';
import type { BookBlock } from '../api/client';
import { cx } from '../ui/cx';
import { Marked } from './Marked';
import { within, type Range } from './found';
import { Sign } from './Pencil';
import { drawnWithin, isNoted, type Drawn, type Marks } from './units';

type Span = Extract<BookBlock, { type: 'paragraph' }>['spans'][number];

const NONE: readonly Range[] = [];

function Run({
  span,
  marked,
  pencilled,
  found,
  onGo,
}: {
  span: Span;
  marked: readonly Range[];
  pencilled: readonly Drawn[];
  found: readonly Range[];
  onGo: (unit: number) => void;
}) {
  const { marks, to, href } = span;
  const words = (
    <Marked
      text={span.text}
      marked={marked}
      pencilled={pencilled}
      found={found}
      // In a link a press belongs to the link.
      still={typeof to === 'number' || Boolean(href)}
    />
  );
  const signs = pencilled
    .filter((mark) => !mark.cut && isNoted(mark.place))
    .map(({ place }) => <Sign key={place.id} place={place} />);
  const styled = marks.length ? (
    <span
      className={cx(
        marks.includes('bold') && 'font-semibold',
        marks.includes('italic') && 'italic',
        marks.includes('code') && 'font-mono',
      )}
    >
      {words}
    </span>
  ) : (
    words
  );
  if (typeof to === 'number') {
    // A note, the way back from it, or another chapter: a place in the same book.
    return (
      <>
        <a
          href={`#unit-${String(to)}`}
          className="underline underline-offset-2"
          onClick={(e) => {
            e.preventDefault();
            onGo(to);
          }}
        >
          {styled}
        </a>
        {signs}
      </>
    );
  }
  if (!href) return styled;
  return (
    <>
      <a href={href} target="_blank" rel="noreferrer" className="underline underline-offset-2">
        {styled}
      </a>
      {signs}
    </>
  );
}

/**
 * The text of one part of a book. It is set as a printed book is: paragraphs follow one another
 * with their first line indented, but for the first after a heading or a gap. It draws nothing
 * again while its pages are turned (`memo`), which for a long chapter would be felt.
 */
export const BookPage = memo(function BookPage({
  blocks,
  first,
  marks,
  found,
  onGo,
  onPicture,
}: {
  blocks: readonly BookBlock[];
  /** The number of its first unit in the book. */
  first: number;
  /** What the owner highlighted, for each of its units. */
  marks: readonly Marks[];
  /** The words a search found and led to, if they are in this part. */
  found: { unit: number; start: number; end: number } | null;
  onGo: (unit: number) => void;
  /** A picture has come, or cannot: the text after it has moved. */
  onPicture: () => void;
}) {
  let unit = first;
  /** The words of the next unit, and its number. */
  const run = (spans: readonly Span[]): { 'data-unit': number; children: ReactNode } => {
    const here = unit++;
    const own = marks[here - first];
    let at = 0;
    return {
      'data-unit': here,
      children: spans.map((span, n) => {
        const hit =
          found?.unit === here ? within([[found.start, found.end]], at, span.text.length) : NONE;
        const from = at;
        at += span.text.length;
        return (
          <Run
            key={n}
            span={span}
            marked={within(own?.marked ?? NONE, from, span.text.length)}
            pencilled={drawnWithin(own?.pencilled ?? [], from, span.text.length)}
            found={hit}
            onGo={onGo}
          />
        );
      }),
    };
  };
  return blocks.map((block, i) => {
    const before = blocks[i - 1]?.type;
    // Verse and addresses keep the line breaks their author put in.
    const text = 'whitespace-pre-line text-pretty';
    switch (block.type) {
      case 'paragraph':
        return (
          <p
            key={i}
            {...run(block.spans)}
            className={cx(text, before === 'paragraph' && 'indent-[1.4em]')}
          />
        );
      case 'heading': {
        const Heading = block.level === 2 ? 'h2' : 'h3';
        return (
          <Heading
            key={i}
            {...run(block.spans)}
            className={cx(
              'break-inside-avoid break-after-avoid font-sans font-semibold text-pretty hyphens-none',
              block.level === 2
                ? 'pt-[1.2em] pb-[1em] text-[1.4em] leading-title'
                : 'pt-[1.4em] pb-[0.6em] text-[1.1em] leading-title',
            )}
          />
        );
      }
      case 'quote':
        return (
          <blockquote
            key={i}
            className={cx(
              'px-[1.6em]',
              before !== 'quote' && 'pt-[0.8em]',
              blocks[i + 1]?.type !== 'quote' && 'pb-[0.8em]',
            )}
          >
            <p {...run(block.spans)} className={text} />
          </blockquote>
        );
      case 'list': {
        const List = block.ordered ? 'ol' : 'ul';
        return (
          <List
            key={i}
            className={cx('my-[0.8em] pl-[1.6em]', block.ordered ? 'list-decimal' : 'list-disc')}
          >
            {block.items.map((spans, n) => (
              <li key={n} {...run(spans)} className={text} />
            ))}
          </List>
        );
      }
      case 'table':
        return (
          // A wide table scrolls sideways, so the keyboard must be able to reach it.
          // eslint-disable-next-line jsx-a11y/no-noninteractive-tabindex
          <div key={i} tabIndex={0} className="my-[0.8em] overflow-x-auto">
            <table className="w-full border-collapse text-[0.9em]">
              <tbody>
                {block.rows.map((cells, r) => (
                  <tr key={r} className="border-b border-line">
                    {cells.map((spans, c) => {
                      const Cell = block.head && r === 0 ? 'th' : 'td';
                      return (
                        <Cell key={c} {...run(spans)} className="px-8 py-4 text-left align-top" />
                      );
                    })}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        );
      case 'code':
        return (
          <pre
            key={i}
            // eslint-disable-next-line jsx-a11y/no-noninteractive-tabindex
            tabIndex={0}
            className="my-[0.8em] overflow-x-auto rounded-5 border border-line bg-card p-8 font-mono text-[0.8em]"
          >
            {block.text}
          </pre>
        );
      case 'image':
        return (
          <img
            key={i}
            src={block.src}
            alt={block.alt}
            onLoad={onPicture}
            onError={onPicture}
            className="mx-auto my-[1em] max-h-[70vh] max-w-full break-inside-avoid object-contain"
          />
        );
      case 'break':
        return (
          <div key={i} role="separator" className="py-[0.6em] text-center text-mute select-none">
            ⁂
          </div>
        );
    }
  });
});
