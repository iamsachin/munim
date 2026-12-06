import { removeLater } from '../shell/Undo';
import { Button } from '../ui/Button';
import { useRemovePage } from './queries';

/**
 * The Remove button for a page the owner saved or an email. It goes at once, and for ten
 * seconds Undo brings it back (owner's request, 2026-12-06: a question before every removal
 * slowed the common case to guard the rare one).
 */
export function RemovePage({ id, email = false }: { id: number; email?: boolean }) {
  const remove = useRemovePage();
  return (
    <Button
      size="md"
      danger
      onClick={() => {
        removeLater(email ? 'Email removed' : 'Page removed', [`item:${String(id)}`], () =>
          remove.mutateAsync(id),
        );
      }}
    >
      Remove
    </Button>
  );
}
