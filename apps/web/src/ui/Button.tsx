import type { ComponentProps } from 'react';
import { cx } from './cx';

/** Ghost sizes, named by the prototype's padding. `stretch` fills the height of the input beside it. */
const GHOST = {
  sm: 'px-8 py-4 text-sm font-semibold',
  md: 'px-8 py-4 text-sm font-semibold',
  lg: 'px-8 py-4 text-sm font-semibold',
  mdw: 'px-16 py-4 text-sm font-semibold',
  lgw: 'px-16 py-4 text-sm font-semibold',
  stretch: 'px-8 text-note font-semibold',
};

interface Style {
  /** ghost: bordered secondary action. primary: solid accent. accent: accent outline, stretches beside an input. ai: sends something to a model. */
  variant?: 'ghost' | 'primary' | 'accent' | 'ai';
  /** Ghost only. */
  size?: keyof typeof GHOST;
  /** Ghost only: destructive action. */
  danger?: boolean;
  /** Primary only: the smaller size used in toolbars. */
  compact?: boolean;
}

/** The button look as a class string, for links that should look like buttons. */
export function buttonClass({
  variant = 'ghost',
  size = 'sm',
  danger = false,
  compact = false,
}: Style = {}) {
  return cx(
    // 28 px at least on its short side, so that it is easy to hit (owner's request, 2026-12-06).
    'inline-flex min-h-28 cursor-pointer items-center justify-center gap-8 rounded-5 leading-ui whitespace-nowrap not-disabled:active:opacity-75 disabled:cursor-default disabled:opacity-55',
    variant === 'ghost' &&
      cx(
        'border',
        GHOST[size],
        // What cannot be taken back has no box until it is pointed at: only it differs.
        danger
          ? 'border-transparent text-a3 not-disabled:hover:border-a3'
          : 'border-dim text-ink not-disabled:hover:border-accent',
      ),
    variant === 'primary' &&
      cx(
        'bg-accent font-semibold text-bg not-disabled:hover:brightness-108',
        compact ? 'px-16 py-4 text-sm' : 'px-16 py-8 text-btn',
      ),
    variant === 'accent' &&
      'border border-accent px-16 text-note font-semibold text-accent not-disabled:hover:bg-accent/14',
    variant === 'ai' &&
      'border border-ai-line bg-ai-chip px-16 py-4 text-sm font-semibold text-ai not-disabled:hover:border-ai',
  );
}

export function Button({
  variant,
  size,
  danger,
  compact,
  type = 'button',
  className,
  ...rest
}: ComponentProps<'button'> & Style) {
  return (
    <button
      type={type}
      className={cx(buttonClass({ variant, size, danger, compact }), className)}
      {...rest}
    />
  );
}
