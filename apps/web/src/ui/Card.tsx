import type { ComponentProps, ReactNode } from 'react';
import { cx } from './cx';

/** Bordered surface. Callers set the gap. */
export function Card({ className, ...rest }: ComponentProps<'section'>) {
  return (
    <section
      className={cx('flex min-w-0 flex-col rounded-6 border border-line bg-panel p-16', className)}
      {...rest}
    />
  );
}

/**
 * What a model wrote, on AI's own ground, joined to what it rests on: `under` is not a model's
 * words, so it stands on the page's ground.
 */
export function AiSheet({ under, children }: { under?: ReactNode; children: ReactNode }) {
  return (
    <section className="flex min-w-0 flex-col overflow-hidden rounded-8 border border-line bg-bg">
      <div className="flex flex-col gap-8 bg-ai-fill p-16">{children}</div>
      {under && <div className="flex flex-col gap-8 p-16">{under}</div>}
    </section>
  );
}
