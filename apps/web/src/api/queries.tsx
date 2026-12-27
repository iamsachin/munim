import { MutationCache, QueryCache, QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { useEffect, useState, type ReactNode } from 'react';
import { useSession } from '../account/session';

/**
 * Server data for the screens. A failed read is shown with its own "Try again", so nothing is
 * retried behind the owner's back; and if a read or a change fails because the session is locked
 * or over, the app follows the server there.
 */
export function Queries({ children }: { children: ReactNode }) {
  const { refused, state } = useSession();
  const [client] = useState(
    () =>
      new QueryClient({
        queryCache: new QueryCache({ onError: (error) => void refused(error) }),
        mutationCache: new MutationCache({ onError: (error) => void refused(error) }),
        defaultOptions: { queries: { retry: false, refetchOnWindowFocus: false } },
      }),
  );
  // What was asked for while Munim was locked failed, and is asked for again once it is open.
  useEffect(() => {
    if (state !== 'open') return;
    void client.refetchQueries({ predicate: ({ state: { status } }) => status === 'error' });
  }, [client, state]);
  return <QueryClientProvider client={client}>{children}</QueryClientProvider>;
}
