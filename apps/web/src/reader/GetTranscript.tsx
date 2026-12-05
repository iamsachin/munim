import { reason, sessionOver } from '../api/client';
import type { ItemDetail } from '../api/client';
import { Button } from '../ui/Button';
import { TRANSCRIPT } from './copy';
import { useAskForTranscript } from './queries';

/**
 * Under a video that has no transcript: what is known of it, and the button that asks for it
 * (owner's request, 2026-12-06). A long video's transcript is fetched only when asked for.
 */
export function GetTranscript({
  id,
  state,
}: {
  id: number;
  state: Exclude<ItemDetail['transcript'], 'kept' | null>;
}) {
  const ask = useAskForTranscript();
  const { says, button } = TRANSCRIPT[state];
  return (
    <div className="flex flex-col items-start gap-6 pb-12">
      <p role="status" className="text-note text-mute empty:hidden">
        {says}
      </p>
      {button && (
        <Button
          disabled={ask.isPending}
          onClick={() => {
            ask.mutate(id);
          }}
        >
          {button}
        </Button>
      )}
      <div role="alert" className="text-note text-a3 empty:hidden">
        {ask.isError && !sessionOver(ask.error) ? reason(ask.error) : null}
      </div>
    </div>
  );
}
