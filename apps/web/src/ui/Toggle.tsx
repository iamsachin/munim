import { cx } from './cx';

/** On/Off pill. `label` names what is being switched, for screen readers. */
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
      className={cx(
        'min-h-28 w-52 cursor-pointer rounded-pill border text-sm leading-ui font-semibold disabled:cursor-default',
        // On is said by its word, its fill and a light edge; the accent is kept for a screen's action.
        on ? 'border-ink bg-ink text-bg' : 'border-line text-mute',
      )}
    >
      {on ? 'On' : 'Off'}
    </button>
  );
}
