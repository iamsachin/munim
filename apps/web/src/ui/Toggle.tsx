import { cx } from './cx';

/** A switch. `label` names what is being switched, for screen readers. */
export function Toggle({
  on,
  label,
  onChange,
  disabled = false,
  title,
}: {
  on: boolean;
  label: string;
  onChange: (on: boolean) => void;
  /** It cannot be switched yet; `title` says why. */
  disabled?: boolean;
  title?: string;
}) {
  return (
    <button
      type="button"
      role="switch"
      aria-checked={on}
      aria-label={label}
      disabled={disabled}
      title={title}
      onClick={() => {
        onChange(!on);
      }}
      // The usual shape: a track and a knob, on to the right. Its name is beside it or heads
      // its column, never inside it.
      className={cx(
        'relative h-24 w-40 flex-none cursor-pointer rounded-pill border disabled:cursor-default disabled:opacity-55',
        on ? 'border-ink bg-ink' : 'border-dim',
      )}
    >
      <span
        aria-hidden="true"
        className={cx(
          'absolute top-3 size-16 rounded-pill transition-[left]',
          on ? 'left-19 bg-bg' : 'left-3 bg-dim',
        )}
      />
    </button>
  );
}
