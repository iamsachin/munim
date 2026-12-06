import type { ComponentProps } from 'react';
import { cx } from './cx';

/** Filter pill. One of a group is on. */
export function Chip({ on, className, ...rest }: ComponentProps<'button'> & { on: boolean }) {
  return (
    <button
      type="button"
      aria-pressed={on}
      className={cx(
        'inline-flex min-h-28 cursor-pointer items-center gap-6 rounded-pill border px-10 text-sm',
        // Which is on is said by fill and weight: the accent is kept for a screen's own action.
        on ? 'border-dim bg-card font-semibold text-ink' : 'border-line text-mute',
        className,
      )}
      {...rest}
    />
  );
}

/** A suggested question. Outlined in the AI tint, because pressing it asks the AI. */
export function SuggestChip({ className, ...rest }: ComponentProps<'button'>) {
  return (
    <button
      type="button"
      className={cx(
        'cursor-pointer rounded-pill border border-ai-line px-12 py-4 text-note hover:bg-accent/12',
        className,
      )}
      {...rest}
    />
  );
}
