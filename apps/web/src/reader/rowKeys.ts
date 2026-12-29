import { useKeys } from '../shell/keys';
import { useTheme } from '../settings';

const links = () => [...document.querySelectorAll<HTMLElement>('main [data-row]')];

/**
 * The keys of a list whose rows are links: j and k move the focus from row to row, Enter opens
 * the one that has it, as it does any link, and `key` takes it off the list.
 */
export function useRowKeys(key: string, takeOff: (id: number) => void) {
  const { theme } = useTheme();
  const here = () => {
    // The row's own button may have the focus.
    const row = document.activeElement?.closest('[role="row"]');
    return links().findIndex((link) => row?.contains(link));
  };
  const move = (step: number) => {
    const all = links();
    const at = here();
    all[at < 0 ? 0 : Math.min(all.length - 1, Math.max(0, at + step))]?.focus();
  };
  useKeys(
    {
      j: () => {
        move(1);
      },
      k: () => {
        move(-1);
      },
      [key]: () => {
        const all = links();
        const at = here();
        const id = Number(all[at]?.dataset.row);
        if (!id) return;
        // The row goes, and the keyboard with it: it is put on the one beside it first.
        (all[at + 1] ?? all[at - 1])?.focus();
        takeOff(id);
      },
    },
    theme.shortcuts === 'On',
  );
}
