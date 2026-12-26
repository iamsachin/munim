import { useState, type ReactNode } from 'react';
import { SourceTag, SOURCES, type Source, type Tone } from '../ui/atoms';
import { cx } from '../ui/cx';

// The ground of an item with no picture: its source's colour, thinned.
const GROUND: Partial<Record<Tone, string>> = {
  ink: 'bg-ink/20',
  a2: 'bg-a2/20',
  a4: 'bg-a4/20',
};

/**
 * What stands for an item on Today: its picture, or its source's icon on the source's colour.
 * The caller gives the size and the corners. `children` lie over it.
 */
export function Picture({
  src,
  source,
  icon,
  className,
  high = false,
  children,
}: {
  src: string | null | undefined;
  source: Source;
  icon: string | null | undefined;
  className?: string;
  /** Its icon stands near the top, to leave room under it. */
  high?: boolean;
  children?: ReactNode;
}) {
  const [failed, setFailed] = useState(false);
  return (
    <span data-picture className={cx('relative block overflow-hidden bg-card', className)}>
      {src && !failed ? (
        <img
          src={src}
          alt=""
          loading="lazy"
          draggable={false}
          onError={() => {
            setFailed(true);
          }}
          className="absolute inset-0 size-full object-cover"
        />
      ) : (
        <span
          className={cx(
            'absolute inset-0 flex justify-center',
            high ? 'items-start pt-40' : 'items-center',
            GROUND[SOURCES[source].tone],
          )}
        >
          <SourceTag src={source} icon={icon} />
        </span>
      )}
      {children}
    </span>
  );
}
