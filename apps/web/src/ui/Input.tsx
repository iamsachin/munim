import type { ComponentProps } from 'react';
import { cx } from './cx';

const SIZE = {
  sm: 'px-8 py-4 text-note',
  md: 'px-8 py-8 text-note',
  lg: 'px-8 py-8',
};

/**
 * Text field. Focus is shown by the accent border, as designed. `ai` is the field inside an AI card.
 * Callers must supply a label or aria-label.
 */
export function Input({
  size = 'sm',
  tone = 'field',
  className,
  ...rest
}: Omit<ComponentProps<'input'>, 'size'> & { size?: keyof typeof SIZE; tone?: 'field' | 'ai' }) {
  return (
    <input
      className={cx(
        'min-w-0 rounded-5 border text-ink outline-none placeholder:text-mute focus:border-accent',
        tone === 'ai' ? 'border-ai-line bg-bg' : 'border-dim bg-card',
        SIZE[size],
        className,
      )}
      {...rest}
    />
  );
}

/** Pass as `ref` to focus a field when it appears. Stable, so it runs once per mount. */
export const focusOnMount = (el: HTMLInputElement | null) => {
  el?.focus();
};
