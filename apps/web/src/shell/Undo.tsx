import { useSyncExternalStore } from 'react';
import { reason } from '../api/client';
import { useTheme } from '../settings';
import { Kbd } from '../ui/atoms';
import { Button } from '../ui/Button';
import { useKeys } from './keys';

/** How long a removal can be taken back. */
const WAIT_MS = 10_000;

interface Said {
  says: string;
  undo?: () => void;
}

// What has been removed on screen and not yet on the server ("item:5", "ask:3"), what the
// owner is told of it, and the removal still waiting, if any.
let hidden: ReadonlySet<string> = new Set();
let said: Said | undefined;
let waiting: (() => void) | undefined;
const watchers = new Set<() => void>();
const subscribe = (watcher: () => void) => {
  watchers.add(watcher);
  return () => {
    watchers.delete(watcher);
  };
};
const tell = () => {
  for (const watcher of watchers) watcher();
};

/**
 * Removes something at once on screen and, ten seconds on, for real (owner's request,
 * 2026-12-06, in place of a question before every removal): until then one press of Undo
 * brings it back, and nothing was ever asked of the server. `keys` are hidden from the lists
 * meanwhile. A second removal, or leaving the page, sends the first on its way.
 */
export function removeLater(says: string, keys: readonly string[], run: () => Promise<unknown>) {
  waiting?.();
  hidden = new Set([...hidden, ...keys]);
  const show = () => {
    hidden = new Set([...hidden].filter((key) => !keys.includes(key)));
  };
  const mine: Said = {
    says,
    undo: () => {
      clearTimeout(timer);
      waiting = undefined;
      show();
      said = undefined;
      tell();
    },
  };
  const go = () => {
    clearTimeout(timer);
    waiting = undefined;
    if (said === mine) said = undefined;
    tell();
    void run().then(
      () => {
        show();
        tell();
      },
      (error: unknown) => {
        show();
        const sorry: Said = { says: `Not removed. ${reason(error)}` };
        said = sorry;
        tell();
        setTimeout(() => {
          if (said === sorry) said = undefined;
          tell();
        }, WAIT_MS);
      },
    );
  };
  const timer = setTimeout(go, WAIT_MS);
  waiting = go;
  said = mine;
  tell();
}

/**
 * Says what was just done, for ten seconds, with a way to take it back if there is one. Unlike
 * a removal, what it speaks of is done already: Undo asks for the opposite.
 */
export function say(says: string, undo?: () => void) {
  waiting?.();
  const mine: Said = {
    says,
    undo:
      undo &&
      (() => {
        if (said === mine) said = undefined;
        tell();
        undo();
      }),
  };
  said = mine;
  tell();
  setTimeout(() => {
    if (said === mine) said = undefined;
    tell();
  }, WAIT_MS);
}

// Leaving sends what is waiting on its way. (Unit tests load this file with no window.)
if (typeof window !== 'undefined') window.addEventListener('pagehide', () => waiting?.());

/** What is removed on screen and not yet for real: lists leave these out. */
export const useHidden = () => useSyncExternalStore(subscribe, () => hidden);

/** Says what was just removed, with the way to take it back. Always in the page, so it is read out. */
export function UndoNotice() {
  const now = useSyncExternalStore(subscribe, () => said);
  const { theme } = useTheme();
  const undo = now?.undo;
  useKeys(undo ? { z: undo } : {}, theme.shortcuts === 'On');
  return (
    <div
      role="status"
      className="fixed bottom-44 left-1/2 z-40 flex -translate-x-1/2 items-center gap-16 rounded-8 border border-line bg-card py-8 pr-8 pl-16 shadow-lg empty:hidden"
    >
      {now && (
        <>
          {now.says}
          {now.undo && (
            <Button variant="primary" compact aria-keyshortcuts="z" onClick={now.undo}>
              Undo
              <Kbd aria-hidden="true">Z</Kbd>
            </Button>
          )}
        </>
      )}
    </div>
  );
}
