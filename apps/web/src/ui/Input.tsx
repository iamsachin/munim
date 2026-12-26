import type { ComponentProps } from 'react';
import { cx } from './cx';

const SIZE = {
  sm: 'px-8 py-4 text-note',
  md: 'px-8 py-8 text-note',
  lg: 'px-8 py-8',
};

/**
 * Text field. Focus is shown by the accent border, as designed.
 * Callers must supply a label or aria-label.
 */
export function Input({
  size = 'sm',
  className,
  ...rest
}: Omit<ComponentProps<'input'>, 'size'> & { size?: keyof typeof SIZE }) {
  return (
    <input
      className={cx(
        'min-w-0 rounded-5 border border-dim bg-card text-ink outline-none placeholder:text-mute focus:border-accent',
        SIZE[size],
        className,
      )}
      {...rest}
    />
  );
}

/** A field of several lines. Enter sends its form, as in a field of one; with Shift it is a new line. */
export function TextArea({ className, ...rest }: ComponentProps<'textarea'>) {
  return (
    <textarea
      className={cx(
        'min-w-0 resize-none rounded-5 border border-dim bg-card text-ink outline-none placeholder:text-mute focus:border-accent',
        SIZE.md,
        className,
      )}
      onKeyDown={(e) => {
        if (e.key !== 'Enter' || e.shiftKey || e.nativeEvent.isComposing) return;
        e.preventDefault();
        e.currentTarget.form?.requestSubmit();
      }}
      {...rest}
    />
  );
}

/** Pass as `ref` to focus a field when it appears. Stable, so it runs once per mount. */
export const focusOnMount = (el: HTMLElement | null) => {
  el?.focus();
};
