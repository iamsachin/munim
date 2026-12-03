import { useRef, useState, type CSSProperties } from 'react';
import { Button } from './Button';

/** The narrowest the reading pane can be dragged, and how far an arrow key moves its edge. */
const NARROWEST = 280;
const STEP = 24;

interface Kept {
  /** In pixels, or null for the screen's own split. */
  width: number | null;
  /** Whether it fills the area, with the list beside it put away. */
  filled: boolean;
}

/** What this browser kept, if it is what was written: storage can hold anything. */
function kept(key: string): Kept {
  try {
    const was: unknown = JSON.parse(localStorage.getItem(key) ?? 'null');
    if (was && typeof was === 'object') {
      const { width, filled } = was as Record<string, unknown>;
      return {
        width: typeof width === 'number' && width >= NARROWEST ? width : null,
        filled: filled === true,
      };
    }
  } catch {
    // Unreadable, or storage is off: the screen's own split.
  }
  return { width: null, filled: false };
}

/**
 * A reading pane the owner can widen by dragging its left edge, or expand to fill the area.
 * Each screen keeps its own, in this browser: screens differ in size, so a width is not shared
 * between devices. `beside` is the width the list next to it always keeps.
 */
export function usePane(name: string, beside: number) {
  const key = `munim.pane.${name}`;
  const [state, setState] = useState(() => kept(key));
  // The element that holds the list and the pane, kept as state so that it can be handed on.
  const [grid, setGrid] = useState<HTMLElement | null>(null);
  // The width under the pointer during a drag, not yet kept.
  const moving = useRef<number | null>(null);

  const keep = (next: Kept) => {
    setState(next);
    try {
      localStorage.setItem(key, JSON.stringify(next));
    } catch {
      // It still holds until the page is left.
    }
  };
  const widen = (width: number) => {
    const room = (grid?.getBoundingClientRect().width ?? Infinity) - beside;
    keep({ ...state, width: Math.round(Math.max(NARROWEST, Math.min(room, width))) });
  };

  const pane = {
    style: (state.width === null ? undefined : { '--pane': `${String(state.width)}px` }) as
      CSSProperties | undefined,
    width: state.width,
    filled: state.filled,
    toggle: () => {
      keep({ ...state, filled: !state.filled });
    },
    /**
     * The pointer is at `x`: the pane's edge follows it. While it moves, the width is set on
     * the element itself, so a long thread is not drawn again at every step; `drop` keeps it.
     */
    drag: (x: number) => {
      const box = grid?.getBoundingClientRect();
      if (!box) return;
      const width = Math.round(Math.max(NARROWEST, Math.min(box.width - beside, box.right - x)));
      // The first step leaves the screen's own split, which is not sized by the variable.
      if (state.width === null) keep({ ...state, width });
      grid?.style.setProperty('--pane', `${String(width)}px`);
      moving.current = width;
    },
    drop: () => {
      if (moving.current !== null) keep({ ...state, width: moving.current });
      moving.current = null;
    },
    /** By keyboard, from the width it has now. */
    nudge: (now: number, by: number) => {
      widen(now + by);
    },
    reset: () => {
      keep({ ...state, width: null });
    },
  };
  // The second is the `ref` of the element that holds the list and the pane side by side.
  return [pane, setGrid] as const;
}

export type Pane = ReturnType<typeof usePane>[0];

/**
 * The pane's left edge, to drag. It goes inside the pane, which must be `relative`. Arrow keys
 * move it too, and a double click puts the screen's own split back.
 */
export function PaneEdge({ pane }: { pane: Pane }) {
  if (pane.filled) return null;
  return (
    // A separator that takes focus is a control (WAI-ARIA's window splitter), which the lint
    // rules below do not know.
    // eslint-disable-next-line jsx-a11y/no-noninteractive-element-interactions
    <div
      role="separator"
      aria-orientation="vertical"
      aria-label="Width of the reading pane"
      aria-valuemin={NARROWEST}
      aria-valuenow={pane.width ?? NARROWEST}
      aria-valuetext={pane.width === null ? 'As designed' : `${String(pane.width)} pixels`}
      // eslint-disable-next-line jsx-a11y/no-noninteractive-tabindex
      tabIndex={0}
      // Its focus mark is the accent line down the edge: the usual ring would box the whole height.
      className="absolute inset-y-0 -left-4 z-1 w-8 cursor-col-resize touch-none outline-none select-none after:absolute after:inset-y-0 after:left-3 after:w-2 hover:after:bg-accent focus-visible:after:bg-accent active:after:bg-accent"
      onPointerDown={(e) => {
        // Or the drag would select the text it passes over.
        e.preventDefault();
        e.currentTarget.focus();
        e.currentTarget.setPointerCapture(e.pointerId);
      }}
      onPointerMove={(e) => {
        if (e.currentTarget.hasPointerCapture(e.pointerId)) pane.drag(e.clientX);
      }}
      onPointerUp={pane.drop}
      onLostPointerCapture={pane.drop}
      onDoubleClick={pane.reset}
      onKeyDown={(e) => {
        const by = e.key === 'ArrowLeft' ? STEP : e.key === 'ArrowRight' ? -STEP : 0;
        const now = e.currentTarget.parentElement?.getBoundingClientRect().width;
        if (!by || !now) return;
        e.preventDefault();
        pane.nudge(now, by);
      }}
    />
  );
}

// Munim's own drawings, on a 24 by 24 grid: arrows to the corners, and back from them.
const OUT = 'M14 4h6v6M20 4l-7 7M10 20H4v-6M4 20l7-7';
const IN = 'M21 3l-7 7M14 4v6h6M3 21l7-7M10 20v-6H4';

/**
 * Expands the pane to fill the area, or brings the list back. An icon, not a word (owner's
 * request): its name is there on hover and for screen readers.
 */
export function PaneFill({ pane }: { pane: Pane }) {
  const name = pane.filled ? 'Show list' : 'Expand';
  return (
    <Button aria-label={name} title={name} aria-pressed={pane.filled} onClick={pane.toggle}>
      <svg
        viewBox="0 0 24 24"
        fill="none"
        stroke="currentColor"
        strokeWidth="2"
        strokeLinecap="round"
        strokeLinejoin="round"
        aria-hidden="true"
        // As tall as the words on the buttons beside it, so the row keeps its height.
        className="block h-lh w-14"
      >
        <path d={pane.filled ? IN : OUT} />
      </svg>
    </Button>
  );
}
