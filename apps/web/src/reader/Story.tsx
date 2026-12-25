import type { Item } from '../api/client';
import { SectionLabel, SourceTag, SOURCES } from '../ui/atoms';
import { cx } from '../ui/cx';
import { Cell, RowButton, TableRow } from '../ui/Table';
import { age } from './queries';

// One story, shown once (owner's request, mocked and approved 2026-12-25): what is said, in the
// Stream and in an open item, of the other places the same story is in. The iPhone's words too.

type Place = NonNullable<Item['also']>[number];

export const alsoIn = (n: number) => `Also in ${String(n)} other ${n === 1 ? 'place' : 'places'}`;

/** What a place is called: Hacker News tells its points where the others tell their name. */
export const placeName = ({ source, origin }: Pick<Place, 'source' | 'origin'>) =>
  source === 'HN' ? SOURCES.HN.name : origin;

/** Under a story's title in the Stream: how many other places have it, which unfolds them. */
export function AlsoButton({
  item,
  open,
  onToggle,
}: {
  item: Item;
  open: boolean;
  onToggle: () => void;
}) {
  if (!item.also?.length) return null;
  return (
    <button
      type="button"
      aria-expanded={open}
      onClick={onToggle}
      // Above the row's own button, which takes the rest of the row.
      className="relative z-1 flex min-h-28 cursor-pointer items-center gap-8 self-start text-note text-mute hover:text-ink"
    >
      <span aria-hidden="true" className={cx('inline-block', open && 'rotate-90')}>
        ›
      </span>
      {alsoIn(item.also.length)}
    </button>
  );
}

/** The other places of a story as rows under its own. A newsletter holds many stories, so its
 * row says that it mentioned this one. */
export function AlsoRows({
  item,
  current,
  now,
  className,
  onOpen,
}: {
  item: Item;
  /** The item that is open. */
  current?: number;
  now: number;
  /** The columns of the table they are in. */
  className: string;
  onOpen: (id: number) => void;
}) {
  return item.also?.map((place) => (
    <TableRow
      key={place.id}
      selected={place.id === current}
      className={cx(className, 'min-h-36 items-center')}
    >
      <Cell />
      <Cell className="flex min-w-0 items-center gap-8">
        <SourceTag src={place.source} icon={place.icon} inheritSize />
        <RowButton
          className="min-w-0 truncate"
          onClick={() => {
            onOpen(place.id);
          }}
        >
          {place.source === 'NL' ? `Mentioned in ${place.origin}` : place.title}{' '}
          <span className="pl-8 text-meta text-mute">
            {place.source === 'NL' ? place.title : placeName(place)}
          </span>
        </RowButton>
      </Cell>
      <Cell />
      <Cell className="text-right text-meta text-mute">{age(place.published_at, now)}</Cell>
      <Cell />
    </TableRow>
  ));
}

/** In an open item: the other places its story is in, each of which opens. */
export function AlsoIn({
  also,
  onOpen,
}: {
  also: readonly Place[] | null | undefined;
  onOpen: (id: number) => void;
}) {
  if (!also?.length) return null;
  return (
    <section
      aria-label="Also in"
      className="mb-16 flex flex-col rounded-8 border border-line bg-card px-8 py-8"
    >
      <SectionLabel as="h3" className="px-8 pb-4">
        Also in
      </SectionLabel>
      {also.map((place) => (
        <button
          key={place.id}
          type="button"
          onClick={() => {
            onOpen(place.id);
          }}
          className="flex min-h-32 cursor-pointer items-center gap-8 rounded-5 px-8 text-left hover:bg-panel"
        >
          <SourceTag src={place.source} icon={place.icon} inheritSize />
          <span className="min-w-0 flex-1 truncate">
            {placeName(place)}
            {place.source === 'NL' && <span className="text-mute"> · {place.title}</span>}
          </span>
          <span className="text-meta text-mute">{place.minutes} min</span>
        </button>
      ))}
    </section>
  );
}
