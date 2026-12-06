import { useEffect, useRef, type ReactNode } from 'react';
import { Button } from './Button';
import { Wrong } from './Field';
import { Modal } from './Modal';

/**
 * The question before something is lost that takes real work to get back (a sign-in, a key, a
 * feed). It says what is lost; the button that does it comes first and says what it does.
 */
export function Confirm({
  label,
  title,
  action,
  busy = false,
  error,
  onConfirm,
  onClose,
  children,
}: {
  /** Names the dialog to screen readers. */
  label: string;
  title: string;
  /** The button's words: a verb and the thing, as in "Disconnect YouTube". */
  action: string;
  busy?: boolean;
  error?: ReactNode;
  onConfirm: () => void;
  onClose: () => void;
  children: ReactNode;
}) {
  // The dialog itself gives the cursor to its first button, which here is the one that
  // destroys: it is moved to Cancel, so that Enter by habit loses nothing.
  const cancel = useRef<HTMLButtonElement>(null);
  useEffect(() => {
    cancel.current?.focus();
  }, []);
  return (
    <Modal label={label} onClose={onClose}>
      <div className="flex w-full max-w-420 flex-col gap-16 rounded-8 border border-line bg-panel p-16">
        <h2 className="text-title font-semibold text-pretty">{title}</h2>
        <p className="text-mute">{children}</p>
        <Wrong>{error}</Wrong>
        <div className="flex gap-8">
          <Button size="md" danger className="border-a3" disabled={busy} onClick={onConfirm}>
            {action}
          </Button>
          <Button ref={cancel} size="md" onClick={onClose}>
            Cancel
          </Button>
        </div>
      </div>
    </Modal>
  );
}
