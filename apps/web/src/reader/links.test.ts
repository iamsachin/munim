import { expect, test } from 'vitest';
import { isBare, nameOf, onlyLinksTo } from './links';

test('a link is bare when its text is only its address, whole or cut short', () => {
  const href = 'https://www.example.com/posts/a-year-of-feeds?ref=hn';
  expect(isBare(href, href)).toBe(true);
  expect(isBare(' https://www.example.com/posts/a-yea... ', href)).toBe(true);
  expect(isBare('example.com/posts/a-year…', href)).toBe(true);
  expect(isBare('www.example.com', href)).toBe(true);
  // Words of its own, even ones that name the site, are kept as they are.
  expect(isBare('a year of feeds', href)).toBe(false);
  expect(isBare('example.com has the story', href)).toBe(false);
  expect(isBare('other.org/page', href)).toBe(false);
  expect(isBare('here', href)).toBe(false);
  expect(isBare('', href)).toBe(false);
});

test('a card without a title is called by its site and path', () => {
  expect(nameOf('https://www.example.com/posts/a-year/?ref=hn#top')).toBe(
    'example.com/posts/a-year',
  );
  expect(nameOf('http://example.com/')).toBe('example.com');
  expect(nameOf(`https://example.com/${'x'.repeat(80)}`)).toBe(`example.com/${'x'.repeat(36)}…`);
});

test('a line that is only a link to a page shown under the text is told from one that says more', () => {
  const page = 'https://a.example/post';
  const link = { text: page, href: page };
  expect(onlyLinksTo([link], [page])).toBe(true);
  // Spaces round it do not count, and it need not be a bare address.
  expect(onlyLinksTo([{ text: ' ' }, { text: 'the post', href: page }], [page])).toBe(true);
  // A link in a sentence stays, and so does a link to a page that is not shown.
  expect(onlyLinksTo([{ text: 'See ' }, link], [page])).toBe(false);
  expect(onlyLinksTo([link], ['https://b.example/other'])).toBe(false);
  expect(onlyLinksTo([{ text: 'No link at all' }], [page])).toBe(false);
  expect(onlyLinksTo([], [page])).toBe(false);
});
