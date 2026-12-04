import { expect, test } from 'vitest';
import { outcomeOf, removalOf } from './copy';

test('removing a feed says what is deleted and what is kept, in plain numbers', () => {
  expect(removalOf({ articles: 0, kept: 0 })).toBe('It has no articles.');
  expect(removalOf({ articles: 12, kept: 0 })).toBe('Its 12 articles are deleted.');
  expect(removalOf({ articles: 1, kept: 0 })).toBe('Its 1 article is deleted.');
  expect(removalOf({ articles: 12, kept: 2 })).toBe(
    '10 articles are deleted. The 2 you saved, queued or highlighted are kept.',
  );
  expect(removalOf({ articles: 2, kept: 1 })).toBe(
    '1 article is deleted. The 1 you saved, queued or highlighted is kept.',
  );
  expect(removalOf({ articles: 2, kept: 2 })).toBe(
    'Its 2 articles you saved, queued or highlighted are kept. Nothing is deleted.',
  );
});

test('a line of the activity log says what came of it', () => {
  expect(outcomeOf({ source: 'RSS', found: 2 })).toBe('2 new');
  expect(outcomeOf({ source: 'HN', found: 0 })).toBe('Nothing new');
  // What X returned is what it charged for.
  expect(outcomeOf({ source: 'X', found: 3 })).toBe('3 posts returned');
  expect(outcomeOf({ source: 'X', found: 1 })).toBe('1 post returned');
  expect(outcomeOf({ source: 'X', found: 0 })).toBe('No posts returned');
  expect(outcomeOf({ source: 'WEB', found: 1 })).toBe('Saved');
  expect(outcomeOf({ source: 'WEB', found: 0 })).toBe('Not saved');
  // A call to a model: its tokens, and its cost to a fraction of a cent, or that none is known.
  expect(outcomeOf({ source: 'AI', found: 0, tokens_in: 900, tokens_out: 120, cost: 0.0042 })).toBe(
    '1,020 tokens · $0.0042',
  );
  expect(outcomeOf({ source: 'AI', found: 0, tokens_in: 1, tokens_out: 0, cost: null })).toBe(
    '1 token · cost unknown',
  );
});
