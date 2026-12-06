import { removeLater } from '../shell/Undo';
import { Button } from '../ui/Button';
import { useRemoveConversation } from './queries';

/**
 * The Remove button of the open conversation (owner's request, 2026-12-05). `ids` are its
 * questions: all of it goes at once, and for ten seconds Undo brings it back.
 */
export function RemoveConversation({ ids }: { ids: readonly number[] }) {
  const remove = useRemoveConversation();
  const [first] = ids;
  if (first === undefined) return null;
  return (
    <Button
      className="font-sans"
      danger
      onClick={() => {
        removeLater(
          'Conversation removed',
          ids.map((id) => `ask:${String(id)}`),
          () => remove.mutateAsync(first),
        );
      }}
    >
      Remove
    </Button>
  );
}
