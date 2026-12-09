import { useState } from 'react';
import type { Item } from '../api/client';
import { say } from '../shell/Undo';
import { Kbd } from '../ui/atoms';
import { Button } from '../ui/Button';
import { useMarkRead } from './queries';

const counted = (n: number) => `${n.toLocaleString('en-US')} ${n === 1 ? 'item' : 'items'}`;

/**
 * Marking many items read at once (owner's request, 2026-12-09): all of a list, or the ones
 * selected in it. It is done at once and can be taken back for ten seconds, and taking it back
 * names the items it changed, so what was read before stays read.
 *
 * `list` is the whole list on the server (a source's, a feed's, everything), which Mark all
 * reaches past the rows shown. `narrowed` says the rows are only some of it (a search, a
 * filter): Mark all then means the rows on screen.
 */
export function useMarking(
  list: { source?: Item['source']; feed?: number },
  rows: readonly Item[],
  narrowed: boolean,
) {
  const mark = useMarkRead();
  // Null while nothing is being selected.
  const [selected, setSelected] = useState<ReadonlySet<number> | null>(null);
  const send = (which: { ids?: number[]; source?: Item['source']; feed?: number }) => {
    mark.mutate(
      { ...which, read: true },
      {
        onSuccess: ({ ids }) => {
          if (ids.length === 0) say('Nothing here was unread.');
          else
            say(`Marked ${counted(ids.length)} as read.`, () => {
              mark.mutate({ ids, read: false });
            });
        },
      },
    );
  };
  // What was selected and is no longer listed (the list changed under it) is not marked.
  const chosen = selected && rows.filter((row) => selected.has(row.id)).map((row) => row.id);
  return {
    selected: chosen && (new Set(chosen) as ReadonlySet<number>),
    busy: mark.isPending,
    toggle: (id: number) => {
      const next = new Set(selected);
      if (!next.delete(id)) next.add(id);
      setSelected(next);
    },
    start: () => {
      setSelected(new Set());
    },
    stop: () => {
      setSelected(null);
    },
    selectAll: () => {
      setSelected(new Set(rows.map((row) => row.id)));
    },
    markAll: () => {
      send(narrowed ? { ids: rows.map((row) => row.id) } : list);
    },
    markSelected: () => {
      if (!chosen?.length) say('Select an item to mark first.');
      else {
        send({ ids: chosen });
        setSelected(null);
      }
    },
  };
}

export type Marking = ReturnType<typeof useMarking>;

/** The buttons that mark a list read, and while items are being selected, the ones for that. */
export function MarkControls({
  marking,
  keys = false,
  select = true,
}: {
  marking: Marking;
  /** Whether the screen has keys for these, to say on the buttons. */
  keys?: boolean;
  /** Whether rows can be selected here: cards of stills have no box to tick. */
  select?: boolean;
}) {
  const { selected } = marking;
  if (selected === null)
    return (
      <>
        <Button disabled={marking.busy} onClick={marking.markAll}>
          Mark all as read
        </Button>
        {select && (
          <Button onClick={marking.start}>
            Select
            {keys && <Kbd aria-hidden="true">X</Kbd>}
          </Button>
        )}
      </>
    );
  return (
    <>
      <span role="status" className="text-meta text-mute">
        {selected.size} selected
      </span>
      <Button variant="primary" compact disabled={marking.busy} onClick={marking.markSelected}>
        Mark as read
        {keys && <Kbd aria-hidden="true">R</Kbd>}
      </Button>
      <Button onClick={marking.selectAll}>Select all</Button>
      <Button onClick={marking.stop}>
        Done
        {keys && <Kbd aria-hidden="true">Esc</Kbd>}
      </Button>
    </>
  );
}

/** The box that selects a row, in the place of its source's icon. What takes the click is 28 px. */
export function SelectBox({ item, marking }: { item: Item; marking: Marking }) {
  return (
    // Above the row's own button, whose click takes the whole row.
    <label className="relative z-1 grid size-28 cursor-pointer place-items-center">
      <input
        type="checkbox"
        aria-label={`Select: ${item.title}`}
        checked={marking.selected?.has(item.id) ?? false}
        onChange={() => {
          marking.toggle(item.id);
        }}
        className="size-16 cursor-pointer accent-accent"
      />
    </label>
  );
}
