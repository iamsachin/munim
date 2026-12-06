import type { ReactNode } from 'react';
import { cx } from './cx';

/**
 * A field with its label above it, always in view (owner's decision, 2026-12-06: placeholder
 * text is not a label, since it goes at the first key). A hint sits between the label and the
 * field, and so does what went wrong, where no keyboard or autofill menu covers them.
 */
export function Field({
  label,
  hint,
  error,
  errorId,
  className,
  children,
}: {
  label: string;
  hint?: ReactNode;
  /** What is missing or wrong, said so that it can be put right. */
  error?: ReactNode;
  /** An id for what went wrong, when the field points at it with aria-describedby. */
  errorId?: string;
  className?: string;
  children: ReactNode;
}) {
  return (
    <label className={cx('flex min-w-0 flex-col gap-4', className)}>
      <span className="font-semibold">{label}</span>
      {hint && <span className="text-mute">{hint}</span>}
      <Wrong id={errorId}>{error}</Wrong>
      {children}
    </label>
  );
}

/** What went wrong, with a mark as well as a colour. Always in the page, so it is read out. */
export function Wrong({
  id,
  className,
  children,
}: {
  id?: string;
  className?: string;
  children: ReactNode;
}) {
  return (
    <span
      id={id}
      role="alert"
      className={cx('flex items-start gap-4 text-a3 empty:hidden', className)}
    >
      {children ? (
        <>
          <svg aria-hidden="true" viewBox="0 0 16 16" className="mt-2 size-16 flex-none">
            <path
              d="M8 1.5 15 14H1z"
              fill="none"
              stroke="currentColor"
              strokeWidth="1.5"
              strokeLinejoin="round"
            />
            <path d="M8 6.5v3.5M8 12v.5" stroke="currentColor" strokeWidth="1.5" />
          </svg>
          <span>{children}</span>
        </>
      ) : null}
    </span>
  );
}
