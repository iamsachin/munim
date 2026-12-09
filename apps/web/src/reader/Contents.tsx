import { useState, type RefObject } from 'react';
import type { ItemDetail } from '../api/client';
import { useTheme } from '../settings';
import { useKeys } from '../shell/keys';
import { Kbd, SectionLabel } from '../ui/atoms';
import { Button } from '../ui/Button';
import { cx } from '../ui/cx';

type Lines = ItemDetail['contents'];

/**
 * An item's own headings, to move by (owner's request, mocked and approved 2026-12-10). The
 * server says them, each with the unit it is, only for an item with enough of them to need a
 * list. `within` is what scrolls the text: a heading is found in it by its unit, as a link to
 * another place in the same page is.
 */
export function useContents(lines: Lines, within: RefObject<HTMLElement | null>) {
  const { theme } = useTheme();
  // Shut while null. Open, it is the heading the reader was in when it was opened, or -1
  // before the first: looked for once, on the press, so scrolling draws nothing again.
  const [here, setHere] = useState<number | null>(null);
  const at = (unit: number) => within.current?.querySelector(`[data-unit="${String(unit)}"]`);
  const toggle = () => {
    if (here !== null || !within.current) {
      setHere(null);
      return;
    }
    // A heading counts as reached once it is within a few lines of the top.
    const line = within.current.getBoundingClientRect().top + 96;
    setHere(
      lines.reduce((found, one, n) => {
        const place = at(one.unit);
        return place && place.getBoundingClientRect().top <= line ? n : found;
      }, -1),
    );
  };
  useKeys({ c: toggle }, theme.shortcuts === 'On' && lines.length > 0);
  return {
    lines,
    here,
    toggle,
    go: (unit: number) => {
      setHere(null);
      // Once the list is put away: it stood above the text, which moves up as it goes.
      requestAnimationFrame(() => at(unit)?.scrollIntoView({ block: 'start' }));
    },
  };
}

type Listing = ReturnType<typeof useContents>;

/** Shows and hides the list, beside Text. An item with too few headings has no such button. */
export function ContentsButton({ contents }: { contents: Listing }) {
  if (contents.lines.length === 0) return null;
  return (
    <Button aria-pressed={contents.here !== null} aria-keyshortcuts="c" onClick={contents.toggle}>
      Contents
      <Kbd aria-hidden="true">C</Kbd>
    </Button>
  );
}

/** The headings, each with how far down it is; the one the reader is in is marked. */
export function ContentsCard({ contents }: { contents: Listing }) {
  if (contents.here === null) return null;
  return (
    <nav
      aria-label="Contents"
      className="flex max-h-300 flex-none flex-col overflow-y-auto rounded-8 border border-line bg-card p-8"
    >
      <div className="flex justify-between px-8 pb-4">
        <SectionLabel as="h3">Contents</SectionLabel>
        <span className="text-meta text-mute">{contents.lines.length} headings</span>
      </div>
      {contents.lines.map((line, n) => (
        <button
          key={line.unit}
          type="button"
          aria-current={n === contents.here ? 'location' : undefined}
          onClick={() => {
            contents.go(line.unit);
          }}
          className={cx(
            'flex min-h-28 cursor-pointer items-center justify-between gap-16 rounded-5 px-8 text-left hover:bg-bg hover:text-ink',
            line.sub && 'pl-24 text-btn',
            n === contents.here ? 'row-bar font-semibold text-ink' : 'text-mute',
          )}
        >
          <span className="truncate">{line.text}</span>
          <span className="text-meta font-normal text-mute">{Math.round(line.at * 100)}%</span>
        </button>
      ))}
    </nav>
  );
}
