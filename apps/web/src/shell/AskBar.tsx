import { History } from './History';
import { useState } from 'react';
import { useNavigate } from 'react-router';
import { useAsk, useFeeds } from '../reader/queries';
import { useReader } from '../reader/store';
import { AiBadge, Kbd } from '../ui/atoms';
import { Button } from '../ui/Button';
import { Chip } from '../ui/Chip';

/**
 * The box at the top of every screen. It searches, which is what the largest box on a screen
 * is taken to do, costs nothing and is instant; asking a model is the choice beside it, made
 * on purpose (owner's request, 2026-12-06). A search opens the Stream at its results; a
 * question is queued and opens the Ask screen.
 */
export function AskBar() {
  const { state } = useReader();
  const feeds = useFeeds();
  const ask = useAsk();
  const navigate = useNavigate();
  const [draft, setDraft] = useState('');
  const [asking, setAsking] = useState(false);

  return (
    <header className="flex items-center border-b border-line bg-panel px-16 py-8">
      <form
        role="search"
        onSubmit={(e) => {
          e.preventDefault();
          if (!asking) {
            if (draft.trim()) void navigate(`/stream?q=${encodeURIComponent(draft.trim())}`);
            return;
          }
          if (!ask(draft)) return;
          setDraft('');
          void navigate('/ask');
        }}
        className="flex max-w-820 flex-1 items-center gap-8 rounded-8 border border-line bg-card p-4 focus-within:border-dim"
      >
        <div role="group" aria-label="What this box does" className="flex gap-4">
          <Chip
            on={!asking}
            onClick={() => {
              setAsking(false);
            }}
          >
            Search
          </Chip>
          <Chip
            on={asking}
            onClick={() => {
              setAsking(true);
            }}
          >
            Ask <AiBadge />
          </Chip>
        </div>
        <input
          id="ask-bar"
          aria-label={asking ? 'Ask' : 'Search'}
          value={draft}
          onChange={(e) => {
            setDraft(e.target.value);
          }}
          placeholder={
            asking
              ? 'Ask across your feeds, saved items and threads'
              : 'Search everything you follow and saved'
          }
          className="min-w-0 flex-1 bg-transparent py-8 text-input outline-none placeholder:text-mute"
        />
        {asking ? (
          <>
            <span className="max-w-220 truncate text-code text-mute">
              in{' '}
              {state.scope === 'Tag'
                ? (state.tag ?? 'a tag')
                : state.scope === 'Feed'
                  ? (feeds.data?.find((feed) => feed.id === state.feed)?.title ?? 'a feed')
                  : state.scope.toLowerCase()}
            </span>
            <Button type="submit" variant="primary">
              Ask
            </Button>
          </>
        ) : (
          <span aria-hidden="true" className="pr-8">
            <Kbd>/</Kbd>
          </span>
        )}
      </form>
      <History />
    </header>
  );
}
