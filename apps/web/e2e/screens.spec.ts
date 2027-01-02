import { readFile } from 'node:fs/promises';
import AxeBuilder from '@axe-core/playwright';
import { expect, test, type Locator, type Page } from '@playwright/test';
import { FAKE_ITEMS } from './fake-items';
import { fakeServer, GOOD, NOW, type State, GOOD_CODE } from './fake-server';

const SCREENS = [
  ['today', '/today'],
  ['stream', '/stream'],
  ['stream-hacker-news', '/stream/hn'],
  ['later', '/later'],
  ['saved', '/saved'],
  ['highlights', '/highlights'],
  ['rss', '/rss'],
  ['digest', '/digest'],
  ['watches', '/watches'],
  ['ask', '/ask'],
  ['connections', '/connections'],
  ['ai', '/ai'],
  ['settings', '/settings'],
] as const;

// Both themes, every density, and the narrowest supported width. `axe` marks the two runs that
// also get an accessibility scan; density and width do not change what axe sees.
const VARIANTS = [
  { name: 'dark', theme: 'Dark', density: 'Comfortable', width: 1280, axe: true },
  { name: 'light', theme: 'Light', density: 'Comfortable', width: 1280, axe: true },
  { name: 'dark-compact', theme: 'Dark', density: 'Compact', width: 1280, axe: false },
  { name: 'dark-roomy', theme: 'Dark', density: 'Roomy', width: 1280, axe: false },
  { name: 'dark-920', theme: 'Dark', density: 'Comfortable', width: 920, axe: false },
] as const;

/**
 * Opens the app at `path` with a stand-in server in the given state. Returns the stand-in.
 * The page's clock reads one fixed moment, so dates and ages never change between runs; pass
 * `fixClock: false` for a test that drives the clock itself.
 */
async function open(
  page: Page,
  path: string,
  theme = 'Dark',
  density = 'Comfortable',
  state: State = 'open',
  fixClock = true,
) {
  const server = await fakeServer(page, state);
  if (fixClock) await page.clock.setFixedTime(NOW);
  await page.addInitScript(
    (saved) => {
      localStorage.setItem('munim.theme', saved);
    },
    JSON.stringify({ theme, accent: 'Amber', density }),
  );
  await page.goto(path);
  // The app draws nothing until the server has said where this browser stands.
  await page.locator('#root > *').first().waitFor();
  await page.evaluate(() => document.fonts.ready);
  if (state === 'open') await showRead(page);
  return server;
}

/**
 * The Stream, RSS and Read later list only what is unread until told otherwise, and most of the
 * stand-in items are read. A test about anything else begins by asking for all of them; the
 * press leaves neither the pointer nor the cursor on the chip.
 */
async function showRead(page: Page) {
  const path = new URL(page.url()).pathname;
  if (!/^\/(stream|rss|later)/.test(path)) return;
  const name = path.startsWith('/stream') ? 'All' : 'Unread';
  // The address changes a moment before the screen does.
  if (path === '/rss') await page.getByRole('heading', { level: 1, name: 'RSS' }).waitFor();
  const chip = page.getByRole('button', { name, exact: true });
  // A screen with nothing to list has no chip.
  await chip.dispatchEvent('click', undefined, { timeout: 2000 }).catch(() => undefined);
}

async function axeFailures(page: Page) {
  const { violations } = await new AxeBuilder({ page }).analyze();
  return violations.flatMap((v) =>
    v.nodes.map((n) => `${v.id}: ${n.target.join(' ')} | ${n.failureSummary ?? ''}`),
  );
}

for (const [name, path] of SCREENS) {
  for (const v of VARIANTS) {
    test(`${name}: ${v.name}`, async ({ page }) => {
      await page.setViewportSize({ width: v.width, height: 800 });
      await open(page, path, v.theme, v.density);
      await expect(page).toHaveScreenshot(`${name}-${v.name}.png`);
      if (v.axe) expect(await axeFailures(page)).toEqual([]);
    });
  }
}

// What is shown before the app is open depends on the server, not the address.
for (const [name, state] of [
  ['setup', 'setup'],
  ['sign-in', 'signed_out'],
] as const) {
  for (const v of VARIANTS) {
    test(`${name}: ${v.name}`, async ({ page }) => {
      await page.setViewportSize({ width: v.width, height: 800 });
      await open(page, '/', v.theme, v.density, state);
      await expect(page).toHaveScreenshot(`${name}-${v.name}.png`);
      if (v.axe) expect(await axeFailures(page)).toEqual([]);
    });
  }
}

const rows = (page: Page) => page.getByRole('table', { name: 'Stream' }).getByRole('row');

/** Opens a group of the sidebar that is shut until asked for, so that a row in it can be pressed. */
async function unfold(page: Page, group: 'Sources' | 'Settings') {
  const fold = page.locator('details', { has: page.locator('summary', { hasText: group }) });
  // A group shuts by itself when the screen changes. Read a moment too early it still looked
  // open, was left alone, and then shut (one run in thirty under load, found 2026-12-07). So
  // it is opened until it is seen open twice, a moment apart.
  await expect(async () => {
    if ((await fold.getAttribute('open')) === null) await fold.locator('summary').click();
    await expect(fold).toHaveAttribute('open', '', { timeout: 1000 });
    await page.waitForTimeout(100);
    await expect(fold).toHaveAttribute('open', '', { timeout: 1 });
  }).toPass();
}

test('sidebar navigates and marks the current view', async ({ page }) => {
  await open(page, '/');
  await expect(page).toHaveURL(/\/today$/);
  const saved = page.getByRole('link', { name: /^Saved/ });
  await saved.click();
  await expect(page).toHaveURL(/\/saved$/);
  await expect(page.getByRole('heading', { level: 1 })).toHaveText('Saved');
  await expect(saved).toHaveAttribute('aria-current', 'page');
  await expect(page).toHaveTitle('Saved · Munim');
});

test('sidebar: newsletters have a row in sight once an email has arrived', async ({ page }) => {
  const server = await open(page, '/today');
  const read = page.getByRole('navigation', { name: 'Read', exact: true });
  // An install that collects none has no row for them.
  await expect(read.getByRole('link', { name: /^Saved/ })).toBeVisible();
  await expect(read.getByRole('link', { name: /^Newsletters/ })).toHaveCount(0);

  server.arrives('A year on paper', 'NL');
  await page.clock.runFor(61_000);
  const row = read.getByRole('link', { name: /^Newsletters/ });
  await expect(row).toHaveText(/1$/);
  await expect(read).toHaveScreenshot('sidebar-newsletters-dark.png');
  await row.click();
  await expect(page).toHaveURL(/\/stream\/nl$/);
  await expect(page.getByRole('heading', { level: 1 })).toHaveText('Newsletters');
  await expect(page.getByRole('row', { name: /A year on paper/ })).toBeVisible();
  expect(await axeFailures(page)).toEqual([]);
});

test('rows: what is read says how it begins and how long it takes', async ({ page }) => {
  const server = await open(page, '/stream');
  server.hasOpenings();
  await page.reload();
  await showRead(page);
  const list = page.getByRole('table', { name: 'Stream' });
  // A feed's article has the line and its minutes; a post, which has replies to say, does not.
  const lines = list.locator('span.text-note');
  await expect(lines.first()).toBeVisible();
  const article = list
    .getByRole('row')
    .filter({ has: page.locator('span.text-note') })
    .first();
  await expect(article).toContainText(/\d+ min/);
  const post = list.getByRole('row', { name: /What finally got you/ });
  await expect(post.locator('span.text-note')).toHaveCount(0);
  await expect(page).toHaveScreenshot('stream-openings-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  // A feed's own list says it too.
  await page.goto('/rss');
  await showRead(page);
  await expect(page.getByRole('heading', { level: 2 })).toBeVisible();
  await expect(page.locator('button span.text-note').first()).toBeVisible();
  await expect(page).toHaveScreenshot('rss-openings-dark.png');
  expect(await axeFailures(page)).toEqual([]);
});

test('newsletters: their own list has no envelope on every row', async ({ page }) => {
  const server = await open(page, '/stream/nl');
  server.arrives('A year on paper', 'NL');
  server.hasOpenings();
  await page.reload();
  await showRead(page);
  const row = page.getByRole('row', { name: /A year on paper/ });
  await expect(row).toBeVisible();
  await expect(row.getByTitle('Newsletters')).toHaveCount(0);
  await expect(page).toHaveScreenshot('newsletters-rows-dark.png');
  // While rows are being selected, the box to tick stands where the icon would.
  await page.getByRole('button', { name: 'Select', exact: true }).click();
  await expect(row.getByRole('checkbox')).toBeVisible();
  // Every other list keeps its icons.
  await page.goto('/stream');
  await showRead(page);
  await expect(
    page.getByRole('row', { name: /A year on paper/ }).getByTitle('Newsletters'),
  ).toBeVisible();
});

test('sites to follow: those pages were saved from are followed or passed over', async ({
  page,
}) => {
  const server = await open(page, '/rss');
  // Finding feeds moved from RSS, which says where to.
  await page.getByRole('link', { name: 'Find feeds in Discover' }).click();
  await expect(page).toHaveURL(/\/discover\/sites$/);
  const sites = page.getByRole('region', { name: 'Sites to follow' });
  await expect(page.getByLabel('Find feeds by topic')).toBeVisible();
  // With no page saved from a site that is not followed, nothing is suggested.
  await expect(sites).toHaveCount(0);

  server.hasSuggestions();
  await page.reload();
  const essays = sites.getByRole('listitem').filter({ hasText: 'essays.example' });
  const torn = sites.getByRole('listitem').filter({ hasText: 'tornpaper.example' });
  await expect(essays).toContainText('Suggested because of 2 pages saved.');
  await expect(essays.getByRole('link', { name: 'How to do great work' })).toBeVisible();
  await expect(page.getByText('Munim asks a site for nothing until you follow it.')).toBeVisible();
  await expect(page).toHaveScreenshot('discover-sites-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  // A site with no feed says so, and stays; passed over, it goes, and Undo brings it back.
  await torn.getByRole('button', { name: /^Follow feed/ }).click();
  await expect(torn.getByRole('alert')).toHaveText('That address is not an RSS or Atom feed.');
  await torn.getByRole('button', { name: /^Not interested/ }).click();
  const said = page.getByRole('status').filter({ hasText: 'will not be suggested again' });
  await expect(said).toBeVisible();
  await expect(torn).toHaveCount(0);
  await said.getByRole('button', { name: 'Undo' }).click();
  await expect(torn).toBeVisible();

  // Followed, it is one of the feeds and no longer a suggestion.
  await essays.getByRole('button', { name: /^Follow feed/ }).click();
  await expect(
    page.getByRole('status').filter({ hasText: 'Following Example Feed.' }),
  ).toBeVisible();
  await expect(essays).toHaveCount(0);
  await page.getByRole('link', { name: 'Add it under RSS' }).click();
  await expect(page.getByRole('button', { name: /^Example Feed/ })).toBeVisible();
});

test('sites to follow: a topic is searched, and a feed it finds is followed', async ({ page }) => {
  await open(page, '/discover/sites');
  const topic = page.getByLabel('Find feeds by topic');
  const sites = page.getByRole('region', { name: 'Sites to follow' });
  // The button is live: pressed with nothing typed, it asks nobody and says what is missing.
  await page.getByRole('button', { name: 'Find feeds' }).click();
  await expect(page.getByRole('alert').filter({ hasText: 'Type a topic' })).toBeVisible();

  await topic.fill('travel');
  await topic.press('Enter');
  await expect(sites).toContainText('Feeds about “travel”');
  const skift = sites.getByRole('listitem').filter({ hasText: 'Skift' });
  await expect(skift).toContainText('skift.example · 35,953 readers follow it on Feedly');
  await expect(skift).toContainText('Travel news, airline news, hotel news and tourism news.');
  // An answer to one search is not a standing list: nothing in it is passed over.
  await expect(sites.getByRole('button', { name: /^Not interested/ })).toHaveCount(0);
  await expect(page).toHaveScreenshot('discover-topic-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  await skift.getByRole('button', { name: /^Follow feed/ }).click();
  await expect(skift).toHaveCount(0);
  await expect(sites.getByRole('listitem')).toHaveCount(1);

  // A topic nothing was found for says so; a search that fails says why; Back leaves it.
  await topic.fill('nothing');
  await topic.press('Enter');
  await expect(sites).toContainText('No feed was found for this topic.');
  await topic.fill('broken');
  await topic.press('Enter');
  await expect(page.getByRole('alert').filter({ hasText: 'could not read' })).toBeVisible();
  await sites.getByRole('button', { name: 'Back to suggested' }).click();
  await expect(sites).toHaveCount(0);
});

test('discover: what is asked is looked for once, read here, and gone on with', async ({
  page,
}) => {
  const sent: unknown[] = [];
  page.on('request', (request) => {
    if (request.method() === 'POST' && /\/discoveries(\/\d+\/again)?$/.test(request.url()))
      sent.push(request.postDataJSON());
  });
  const server = await open(page, '/today');
  await page.getByRole('link', { name: 'Discover', exact: true }).click();
  const field = page.getByLabel('What do you want to read about?');
  await page.getByRole('button', { name: 'Discover', exact: true }).click();
  await expect(page.getByRole('alert')).toHaveText('Say what you want to read about');
  await page.getByRole('button', { name: /self-hosting/ }).click();
  await expect(field).toHaveValue('self-hosting');
  await page.getByRole('button', { name: 'This year' }).click();
  await expect(page).toHaveScreenshot('discover-start-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  expect(sent).toEqual([]);

  // While it looks, what it does is said, and it can be stopped, which leaves nothing.
  server.discover.holds(true);
  await field.fill('How did people keep time before clocks?');
  await field.press('Enter');
  await expect(page.getByText('Looking and reading…')).toBeVisible();
  await expect(page.getByText('timekeeping before clocks')).toBeVisible();
  await expect(page).toHaveScreenshot('discover-looking-dark.png');
  await page.getByRole('button', { name: 'Stop' }).click();
  await expect(page).toHaveURL(/\/discover$/);
  await expect(page.getByText('Earlier', { exact: true })).toHaveCount(0);

  await field.fill('How did people keep time before clocks?');
  await field.press('Enter');
  server.discover.holds(false);
  const start = page.getByRole('region', { name: 'Start here' });
  await expect(start.getByRole('article')).toHaveCount(2);
  await expect(page.getByRole('region', { name: 'Another view' })).toBeVisible();
  await expect(page).toHaveScreenshot('discover-found-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  expect(sent[0]).toMatchObject({ since: 'year', level: 'new', size: 'few' });

  // A piece is read beside the others, where it can be kept.
  await start.getByRole('button', { name: 'The hour that changed length', exact: true }).click();
  const preview = page.getByRole('complementary', { name: 'Preview' });
  await expect(preview.getByText('A week view answers one question.')).toBeVisible();
  await expect(preview.getByRole('button', { name: 'Save' })).toBeVisible();
  await expect(page).toHaveScreenshot('discover-reading-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  await page.keyboard.press('Escape');
  await expect(preview).toHaveCount(0);

  // Not for the owner: out of sight, with a way back.
  await page.getByRole('button', { name: 'Not for me: A clock made of water' }).click();
  await expect(
    page.getByRole('button', { name: 'A clock made of water', exact: true }),
  ).toHaveCount(0);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(
    page.getByRole('button', { name: 'A clock made of water', exact: true }),
  ).toBeVisible();

  await page.getByRole('button', { name: 'Show what was left out, and why' }).click();
  await expect(page.getByText('The page’s server answered 403.')).toBeVisible();

  // More is looked for beside what was found, under what was asked.
  await page.getByRole('button', { name: 'Newer' }).click();
  await expect(page.getByRole('region', { name: 'Newer' }).getByRole('article')).toHaveCount(1);
  await expect(start).toBeVisible();
  expect(sent.at(-1)).toEqual({ wants: 'Newer' });
  await page.getByRole('switch', { name: 'Keep looking' }).click();
  await expect(page.getByRole('navigation', { name: 'Earlier searches' })).toContainText('Weekly');

  // A plain list, remembered; in light too.
  await page.getByRole('button', { name: 'List', exact: true }).click();
  await expect(start).toHaveCount(0);
  await page.addInitScript(() => {
    localStorage.setItem('munim.theme', JSON.stringify({ theme: 'Light' }));
  });
  await page.reload();
  await expect(page.getByRole('article')).toHaveCount(5);
  await expect(page).toHaveScreenshot('discover-list-light.png');
  expect(await axeFailures(page)).toEqual([]);

  await page.getByRole('button', { name: 'Remove search' }).click();
  await expect(page).toHaveURL(/\/discover$/);
  await expect(page.getByRole('status').filter({ hasText: 'Search removed' })).toBeVisible();
});

test('discover: with no model, or nothing good, it says so', async ({ page }) => {
  const server = await open(page, '/discover');
  server.discover.findsNothing();
  const field = page.getByLabel('What do you want to read about?');
  await field.fill('Left-handed sundials');
  await field.press('Enter');
  await expect(page.getByRole('heading', { name: 'Nothing worth your time' })).toBeVisible();
  await expect(page.getByText('14 pages were looked at')).toBeVisible();
  await expect(page).toHaveScreenshot('discover-none-dark.png');
  server.hasNoModel('discover');
  await page.getByRole('link', { name: 'Ask something else' }).click();
  await field.fill('Sundials');
  await field.press('Enter');
  await expect(page.getByText('Choose one for Discover under AI.')).toBeVisible();
  await expect(
    page.getByRole('main').getByRole('link', { name: 'Open AI settings' }),
  ).toBeVisible();
});

test('unread: the Stream, RSS and Read later begin with what is unread; a search looks at all', async ({
  page,
}) => {
  const server = await fakeServer(page);
  await page.clock.setFixedTime(NOW);
  const unread = page.getByRole('button', { name: 'Unread', exact: true });
  await page.goto('/stream');
  await expect(unread).toHaveAttribute('aria-pressed', 'true');
  const total = FAKE_ITEMS.filter((item) => item.unread).length;
  await expect(rows(page)).toHaveCount(total + 1);
  // One opened stays, though it is read now.
  await rows(page).nth(1).getByRole('button').first().click();
  await expect(rows(page)).toHaveCount(total + 1);
  // A search is of everything, and says so; cleared, the unread are back.
  const search = page.getByLabel('Search the stream');
  await search.fill('kiln');
  await expect(page.getByRole('button', { name: 'All', exact: true })).toHaveAttribute(
    'aria-pressed',
    'true',
  );
  await expect(rows(page).filter({ hasText: /kiln/i }).first()).toBeVisible();
  await search.fill('');
  await expect(unread).toHaveAttribute('aria-pressed', 'true');

  await page.goto('/rss');
  await expect(unread).toHaveAttribute('aria-pressed', 'true');

  // On Read later what is begun and not finished is still waiting, though it was opened.
  const begun = FAKE_ITEMS.find(
    (item) => item.later && !item.unread && item.minutes >= 5 && item.media !== 'Video',
  );
  if (!begun) throw new Error('no read item in the queue');
  await page.goto('/later');
  await expect(unread).toHaveAttribute('aria-pressed', 'true');
  const row = page
    .getByRole('table', { name: 'Read later' })
    .getByRole('link', { name: begun.title });
  await expect(row).toHaveCount(0);
  await unread.click();
  await expect(row).toBeVisible();
  server.readSoFar(begun.id, 0.5);
  await page.reload();
  await expect(row).toBeVisible();
});

test('marking: a whole list is marked read at once, and that is taken back', async ({ page }) => {
  await open(page, '/stream/hn');
  const list = page.getByRole('table', { name: 'Stream' });
  const unread = page.getByRole('button', { name: 'Unread', exact: true });
  await unread.click();
  const rows = list.getByRole('row').filter({ has: page.getByRole('button') });
  const before = await rows.count();
  expect(before).toBeGreaterThan(1);
  await page.getByRole('button', { name: 'All', exact: true }).click();
  await expect(page).toHaveScreenshot('stream-marking-dark.png');

  await page.getByRole('button', { name: 'Mark all as read' }).click();
  const said = page.getByRole('status').filter({ hasText: 'as read' });
  await expect(said).toContainText(`Marked ${String(before)} items as read.`);
  await unread.click();
  await expect(rows).toHaveCount(0);
  // Only Hacker News: the other sources keep theirs.
  await page.getByRole('link', { name: /^Stream/ }).click();
  await page.getByRole('button', { name: 'Unread', exact: true }).click();
  await expect(rows.first()).toBeVisible();

  // Taken back: exactly what it changed is unread again.
  await said.getByRole('button', { name: 'Undo' }).click();
  await page.goto('/stream/hn');
  await page.getByRole('button', { name: 'Unread', exact: true }).click();
  await expect(rows).toHaveCount(before);
  // With nothing unread it says so, and offers nothing to take back.
  await page.getByRole('button', { name: 'Mark all as read' }).click();
  await page.getByRole('button', { name: 'Mark all as read' }).click();
  await expect(page.getByRole('status').filter({ hasText: 'Nothing here' })).toBeVisible();
});

test('marking: several rows are selected and marked read, by pointer and by key', async ({
  page,
}) => {
  await open(page, '/stream');
  const list = page.getByRole('table', { name: 'Stream' });
  await page.getByRole('button', { name: 'Select', exact: true }).click();
  const boxes = list.getByRole('checkbox');
  await boxes.nth(1).check();
  await boxes.nth(2).check();
  await expect(page.getByText('2 selected')).toBeVisible();
  await expect(page).toHaveScreenshot('stream-selecting-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  await page.getByRole('button', { name: 'Select all' }).click();
  await expect(boxes.first()).toBeChecked();
  await boxes.first().uncheck();
  await page.getByRole('button', { name: 'Mark as read' }).click();
  // Marking ends the selecting, and says how many were unread among them.
  await expect(
    page.getByRole('status').filter({ hasText: /Marked \d+ items? as read/ }),
  ).toBeVisible();
  await expect(boxes).toHaveCount(0);

  // By key: x selects the row the cursor is on, r marks, Esc leaves.
  await page.keyboard.press('x');
  await expect(page.getByText('1 selected')).toBeVisible();
  // A form's button is live: pressed with nothing selected, it says what is missing.
  await page.keyboard.press('x');
  await page.getByRole('button', { name: 'Mark as read' }).click();
  await expect(page.getByRole('status').filter({ hasText: 'Select an item' })).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(page.getByRole('button', { name: 'Select', exact: true })).toBeVisible();
});

test('marking: a feed has an Unread filter, Mark all as read and selecting', async ({ page }) => {
  await open(page, '/rss');
  await page.getByRole('button', { name: /^Low Tech Notes/ }).click();
  const articles = page.getByRole('button', { name: /min/ }).filter({ hasText: /\d+[hd] ·/ });
  await expect(articles).toHaveCount(2);
  await page.getByRole('button', { name: 'Select', exact: true }).click();
  const boxes = page.getByRole('checkbox');
  await boxes.first().click();
  await expect(boxes.first()).toBeChecked();
  await expect(page).toHaveScreenshot('rss-selecting-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  await page.getByRole('button', { name: 'Done' }).click();

  await page.getByRole('button', { name: 'Mark all as read' }).click();
  await expect(page.getByRole('status').filter({ hasText: /as read|Nothing here/ })).toBeVisible();
  await page.getByRole('button', { name: 'Unread', exact: true }).click();
  // Nothing is left to list, and the screen says a filter is why.
  await expect(articles).toHaveCount(0);
  await expect(page.getByText('Nothing matches this filter.')).toBeVisible();
});

test('an unknown address, or an unknown stream source, goes to Today', async ({ page }) => {
  await open(page, '/no-such-page');
  await expect(page).toHaveURL(/\/today$/);
  await page.goto('/stream/mastodon');
  await expect(page).toHaveURL(/\/today$/);
});

test('a source stream opens a thread from that source, not the last one selected', async ({
  page,
}) => {
  await open(page, '/stream');
  const thread = page.getByRole('complementary', { name: 'Thread' });
  await expect(thread.getByRole('heading')).toHaveText(/^What finally got you/);
  await unfold(page, 'Sources');
  await page.getByRole('link', { name: /^X\b/ }).click();
  await expect(thread.getByRole('heading')).toHaveText(/^Shipped offline sync/);
  await expect(rows(page).filter({ hasText: 'Shipped offline sync' })).toHaveAttribute(
    'aria-current',
    'true',
  );
  // Going back to the whole stream restores the owner's own selection.
  await page.getByRole('link', { name: /^Stream/ }).click();
  await expect(thread.getByRole('heading')).toHaveText(/^What finally got you/);
});

test('an item already in the read-later queue shows as queued, and can be taken out', async ({
  page,
}) => {
  await open(page, '/stream');
  await page.getByRole('button', { name: /^Notes on end-to-end encryption/ }).click();
  const queued = page.getByRole('button', { name: 'In Read later' });
  await expect(queued).toHaveAttribute('aria-pressed', 'true');
  await expect(page.getByRole('link', { name: /^Read later/ })).toHaveText(/5$/);
  await queued.click();
  await expect(page.getByRole('button', { name: 'Read later', exact: true })).toHaveAttribute(
    'aria-pressed',
    'false',
  );
  await expect(page.getByRole('link', { name: /^Read later/ })).toHaveText(/4$/);
});

test('stream: source, filter and search narrow the list', async ({ page }) => {
  await open(page, '/stream');
  await expect(rows(page)).toHaveCount(23); // header + 22 items
  await page.getByRole('button', { name: 'Video', exact: true }).click();
  await expect(rows(page)).toHaveCount(5);
  await page.getByRole('button', { name: 'All', exact: true }).click();
  await page.getByLabel('Search the stream').fill('sqlite');
  await expect(rows(page)).toHaveCount(2);
  await page.getByLabel('Search the stream').fill('zzz');
  await expect(page.getByText('Nothing matches that search.')).toBeVisible();

  await unfold(page, 'Sources');
  await page.getByRole('link', { name: /^Hacker News/ }).click();
  await expect(page.getByRole('heading', { level: 1 })).toHaveText('Hacker News');
  await expect(rows(page)).toHaveCount(2); // the search is kept: header + the SQLite thread
});

test('stream: selecting, saving and queueing update the thread and the counts', async ({
  page,
}) => {
  await open(page, '/stream');
  const thread = page.getByRole('complementary', { name: 'Thread' });
  await page.getByRole('button', { name: /^Shipped offline sync/ }).click();
  await expect(thread.getByRole('heading')).toHaveText(/^Shipped offline sync/);

  await expect(page.getByRole('link', { name: /^Saved/ })).toHaveText(/8$/);
  await thread.getByRole('button', { name: 'Save' }).click();
  await expect(thread.getByRole('button', { name: 'Saved' })).toHaveAttribute(
    'aria-pressed',
    'true',
  );
  await expect(page.getByRole('link', { name: /^Saved/ })).toHaveText(/9$/);

  await thread.getByRole('button', { name: 'Read later' }).click();
  await expect(thread.getByRole('button', { name: 'In Read later' })).toBeVisible();
  await expect(page.getByRole('link', { name: /^Read later/ })).toHaveText(/6$/);
});

test('stream: opening an item marks it read; the default row is left alone', async ({ page }) => {
  await open(page, '/stream');
  const row = (title: RegExp) => page.getByRole('button', { name: title });
  // The first row is on screen by default but was not opened, so it is still unread.
  await expect(row(/^What finally got you/)).toHaveClass(/font-semibold/);
  await expect(row(/^Shipped offline sync/)).toHaveClass(/font-semibold/);
  await row(/^Shipped offline sync/).click();
  await expect(row(/^Shipped offline sync/)).not.toHaveClass(/font-semibold/);

  await page.getByRole('button', { name: 'Unread', exact: true }).click();
  await expect(rows(page)).toHaveCount(6); // header + the five still unread
  // Opening the Unread list does not read its way down it.
  await expect(row(/^What finally got you/)).toHaveClass(/font-semibold/);

  // An item opened here is read, but stays in the list and in the pane while the filter is on.
  await row(/^Show HN: A local-first/).click();
  await expect(row(/^Show HN: A local-first/)).not.toHaveClass(/font-semibold/);
  await expect(rows(page)).toHaveCount(6);
  await expect(page.getByRole('complementary', { name: 'Thread' }).getByRole('heading')).toHaveText(
    /^Show HN/,
  );

  // Leaving the filter and coming back shows what is unread now.
  await page.getByRole('button', { name: 'All', exact: true }).click();
  await page.getByRole('button', { name: 'Unread', exact: true }).click();
  await expect(rows(page)).toHaveCount(5);
  await expect(row(/^Show HN: A local-first/)).toHaveCount(0);
});

test("stream: a row shows its site's own icon, or the source's mark where there is none", async ({
  page,
}) => {
  await open(page, '/stream');
  const row = (title: string) => page.getByRole('row').filter({ hasText: title });
  await expect(
    row('Show HN: A local-first archive').locator('img[src="/api/sources/HN/icon"]'),
  ).toBeVisible();
  await expect(
    row('A year of running my own feed reader').locator('img[src^="/api/feeds/"]'),
  ).toBeVisible();
  // This feed's site has no icon, and X has no site Munim asks: each shows its mark.
  for (const title of ['The case for boring sync protocols', 'Shipped offline sync']) {
    await expect(row(title).locator('img')).toHaveCount(0);
    await expect(row(title).locator('svg').first()).toBeVisible();
  }
});

test('stream: an empty stream, a failed one, and a failed item each say so', async ({ page }) => {
  await fakeServer(page);
  // The rows show ages, so the picture must not depend on when the test runs.
  await page.clock.setFixedTime(NOW);
  await page.route('**/api/items?*', (route) =>
    route.fulfill({ status: 200, contentType: 'application/json', body: '[]' }),
  );
  await page.goto('/stream');
  await showRead(page);
  await expect(
    page.getByText('Nothing here yet. Connect a source and its items appear here.'),
  ).toBeVisible();
  await expect(page).toHaveScreenshot('stream-empty-dark.png');
  await page.getByRole('link', { name: /^Stream/ }).click();
  await expect(page).toHaveURL(/\/stream/);
  await showRead(page);

  await page.unroute('**/api/items?*');
  await page.route('**/api/items?*', (route) => route.fulfill({ status: 500, body: '' }));
  await page.reload();
  await showRead(page);
  await expect(page.getByRole('alert')).toContainText('Could not load the stream.');
  await page.unroute('**/api/items?*');
  await page.route('**/api/items/*', (route) => route.fulfill({ status: 500, body: '' }));
  await page.getByRole('button', { name: 'Try again' }).click();
  await expect(rows(page)).toHaveCount(23);
  await expect(page.getByRole('alert')).toContainText('Could not load this item.');
  await expect(page).toHaveScreenshot('stream-item-failed-dark.png');
  await page.unroute('**/api/items/*');
  await page.getByRole('button', { name: 'Try again' }).click();
  await expect(page.getByRole('complementary', { name: 'Thread' }).getByRole('heading')).toHaveText(
    /^What finally got you/,
  );
});

test('stream: a feed article is read in the thread pane, and can be highlighted there', async ({
  page,
}) => {
  await open(page, '/stream');
  const thread = page.getByRole('complementary', { name: 'Thread' });
  await page.getByRole('button', { name: /^A year of running my own feed reader/ }).click();
  await expect(thread.getByText('I started the year with 130 feeds')).toBeVisible();
  await expect(page).toHaveScreenshot('stream-article-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  await selectText(page, 'I stopped polling every fifteen minutes');
  await page.getByRole('button', { name: 'Highlight', exact: true }).click();
  await expect(thread.locator('mark', { hasText: 'I stopped polling' })).toBeVisible();
  await expect(page.getByRole('link', { name: /^Highlights/ })).toHaveText(/6$/);

  // A thread, which has no text of its own, shows its replies as before.
  await page.getByRole('button', { name: /^What finally got you/ }).click();
  await expect(thread.getByText('Saving was the thing.')).toBeVisible();
});

test('replies: no source can be replied to yet, so no item offers a reply box', async ({
  page,
}) => {
  await open(page, '/stream');
  const thread = page.getByRole('complementary', { name: 'Thread' });
  await expect(thread.getByRole('link', { name: 'Open original' })).toHaveAttribute(
    'href',
    /^https:\/\/example\.com\/items\/\d+$/,
  );

  await page.getByRole('button', { name: /^Show HN/ }).click();
  // Nor a line under every thread to say so: it cost reading room and told nothing new.
  await expect(thread.getByText('no official way to reply')).toHaveCount(0);
  await expect(thread.getByRole('button', { name: 'Reply', exact: true })).toHaveCount(0);
  await expect(page).toHaveScreenshot('stream-no-reply-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  await page.getByRole('button', { name: /^A year of running my own feed reader/ }).click();
  // An article has no replies to wait for, so it does not say "none yet".
  await expect(thread.getByText('No replies yet.')).toHaveCount(0);
  await page.getByRole('button', { name: /^Backups: what is your restore/ }).click();
  await expect(thread.getByText('No replies yet.')).toBeVisible();
});

test('saved: an item saved in the stream is listed first, an unsaved one is not listed', async ({
  page,
}) => {
  await open(page, '/stream');
  await rows(page)
    .filter({ hasText: 'Building a home server rack' })
    .getByRole('button', { name: 'Save' })
    .click();
  await rows(page)
    .filter({ hasText: 'Show HN: A local-first archive' })
    .getByRole('button', { name: 'Save' })
    .click();
  await page.getByRole('link', { name: /^Saved/ }).click();
  const saved = page.getByRole('table', { name: 'Saved' });
  await expect(saved.getByRole('row')).toHaveCount(9); // header + 8: one added, one removed
  await expect(saved.getByRole('row').nth(1)).toContainText('Building a home server rack');
  await expect(saved.getByRole('row').nth(1)).toContainText('Video');
  await expect(saved.getByText('Show HN: A local-first archive')).toHaveCount(0);

  await page.getByRole('button', { name: 'Articles' }).click();
  await expect(saved.getByRole('row')).toHaveCount(3); // header + the two saved feed articles
  await expect(saved.getByRole('row').nth(1)).toContainText('Full text');
});

test('stream: an article opened from a search shows where the search matched', async ({ page }) => {
  await open(page, '/stream');
  await page.getByPlaceholder('Search the stream').fill('calendar');
  await expect(rows(page)).toHaveCount(2);
  const pane = page.getByRole('complementary', { name: 'Thread' });
  await expect(pane.getByRole('heading', { level: 2 })).toHaveText(
    'Designing a calendar that does less',
  );

  // Every "calendar" in the text is marked, the first is in view, and each has a tick.
  const marks = pane.locator('mark[data-found]');
  await expect(marks).toHaveCount(2);
  await expect(marks.first()).toBeInViewport();
  await expect(pane.getByRole('status')).toHaveText('Match 1 of 2');
  await expect(pane.locator('.found-tick')).toHaveCount(2);
  await expect(page).toHaveScreenshot('stream-found-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  // The buttons step through them, round and round; a tick goes straight to its match.
  await pane.getByRole('button', { name: 'Next match' }).click();
  await expect(pane.getByRole('status')).toHaveText('Match 2 of 2');
  await expect(marks.nth(1)).toBeInViewport();
  await pane.getByRole('button', { name: 'Next match' }).click();
  await expect(pane.getByRole('status')).toHaveText('Match 1 of 2');
  await pane.locator('.found-tick').nth(1).click();
  await expect(pane.getByRole('status')).toHaveText('Match 2 of 2');
  await pane.getByRole('button', { name: 'Previous match' }).click();
  await expect(pane.getByRole('status')).toHaveText('Match 1 of 2');

  // Words searched for together are marked only where they are together.
  await page.getByPlaceholder('Search the stream').fill('a calendar');
  await expect(marks).toHaveCount(1);
  await expect(marks).toHaveText('A calendar');
  await expect(pane.getByRole('status')).toHaveText('Match 1 of 1');

  // With the search cleared, nothing is marked and the stepper is gone.
  await page.getByPlaceholder('Search the stream').fill('');
  await expect(marks).toHaveCount(0);
  await expect(pane.getByRole('status')).toHaveCount(0);
});

test('stream: match marks hold their contrast in the light theme', async ({ page }) => {
  await open(page, '/stream', 'Light');
  await page.getByPlaceholder('Search the stream').fill('calendar');
  const pane = page.getByRole('complementary', { name: 'Thread' });
  await expect(pane.locator('mark[data-found]')).toHaveCount(2);
  await expect(page).toHaveScreenshot('stream-found-light.png');
  expect(await axeFailures(page)).toEqual([]);
});

test('media preview opens from a thumbnail, closes on Escape, and can open the thread', async ({
  page,
}) => {
  await open(page, '/stream');
  const row = rows(page).filter({ hasText: 'Building a home server rack' });
  await row.getByRole('button', { name: 'Preview video' }).click();
  const dialog = page.getByRole('dialog', { name: 'Media preview' });
  await expect(dialog).toBeVisible();
  // The video's still, with a way to play it.
  const play = dialog.getByRole('button', {
    name: 'Play: Building a home server rack from scratch',
  });
  await expect
    .poll(() => play.locator('img').evaluate((img: HTMLImageElement) => img.naturalWidth))
    .toBe(320);
  await expect(page).toHaveScreenshot('media-preview-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  await page.keyboard.press('Escape');
  await expect(dialog).toBeHidden();
  await expect(row).not.toHaveAttribute('aria-current', 'true');

  await row.getByRole('button', { name: 'Preview video' }).click();
  await dialog.getByRole('button', { name: 'Open thread' }).click();
  await expect(dialog).toBeHidden();
  await expect(row).toHaveAttribute('aria-current', 'true');
});

test('media preview: light theme', async ({ page }) => {
  await open(page, '/stream', 'Light');
  await page.getByRole('button', { name: 'Preview video' }).first().click();
  await expect(page.getByRole('dialog')).toBeVisible();
  const still = page
    .getByRole('dialog')
    .getByRole('button', { name: /^Play: / })
    .locator('img');
  await expect.poll(() => still.evaluate((img: HTMLImageElement) => img.naturalWidth)).toBe(320);
  await expect(page).toHaveScreenshot('media-preview-light.png');
  expect(await axeFailures(page)).toEqual([]);
});

test("video: nothing reaches YouTube until Play is pressed, then it plays in YouTube's player", async ({
  page,
}) => {
  // Stands in for YouTube, and notes everything that is asked of it.
  const asked: string[] = [];
  await page.route(/youtube/, (route) => {
    asked.push(route.request().url());
    return route.fulfill({ status: 200, contentType: 'text/html', body: '<title>player</title>' });
  });
  const player = 'https://www.youtube-nocookie.com/embed/munimsample?autoplay=1&rel=0';

  // In the thread pane: the still is there, and YouTube has heard nothing.
  await open(page, '/stream');
  await page.getByRole('button', { name: /^Building a home server rack from scratch/ }).click();
  const pane = page.getByRole('complementary', { name: 'Thread' });
  const play = pane.getByRole('button', { name: 'Play: Building a home server rack from scratch' });
  await expect(play).toBeVisible();
  await expect(page).toHaveScreenshot('stream-video-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  expect(asked).toEqual([]);

  await play.click();
  const frame = pane.locator('iframe');
  await expect(frame).toHaveAttribute('src', player);
  await expect(frame).toHaveAttribute('title', 'Building a home server rack from scratch');
  await expect(play).toHaveCount(0);
  await expect.poll(() => asked).toEqual([player]);

  // The same in the preview that opens from a row.
  asked.length = 0;
  const row = rows(page).filter({ hasText: 'Conflict-free sync explained in 12 minutes' });
  await row.getByRole('button', { name: 'Preview video' }).click();
  const dialog = page.getByRole('dialog', { name: 'Media preview' });
  await expect(dialog.getByRole('button', { name: /^Play: Conflict-free sync/ })).toBeVisible();
  expect(asked).toEqual([]);
  await dialog.getByRole('button', { name: /^Play: Conflict-free sync/ }).click();
  await expect(dialog.locator('iframe')).toHaveAttribute('src', player);
  await page.keyboard.press('Escape');
  await expect(dialog).toBeHidden();
});

for (const theme of ['Dark', 'Light'] as const) {
  test(`youtube: the page opens as cards of stills (${theme})`, async ({ page }) => {
    await open(page, '/stream/yt', theme);
    const cards = page.getByRole('list', { name: 'Stream' }).getByRole('listitem');
    await expect(cards).toHaveCount(3);
    const first = cards.first();
    // A card has the video's still, its length on it, its title, and who posted it when.
    await expect
      .poll(() => first.locator('img').evaluate((img: HTMLImageElement) => img.naturalWidth))
      .toBe(320);
    await expect(first).toContainText('18:24');
    await expect(first).toContainText('Building a home server rack from scratch');
    await expect(first).toContainText('Bench Hours · 5h');
    await expect(page.getByRole('table', { name: 'Stream' })).toHaveCount(0);
    await expect(page).toHaveScreenshot(`youtube-cards-${theme.toLowerCase()}.png`);
    expect(await axeFailures(page)).toEqual([]);
  });
}

test('youtube: a card opens its video large and playing; the list is one press away', async ({
  page,
}) => {
  // Stands in for YouTube, and notes everything that is asked of it.
  const asked: string[] = [];
  await page.route(/youtube/, (route) => {
    asked.push(route.request().url());
    return route.fulfill({ status: 200, contentType: 'text/html', body: '<title>player</title>' });
  });
  await open(page, '/stream/yt');
  const cards = page.getByRole('list', { name: 'Stream' }).getByRole('listitem');
  const pane = page.getByRole('complementary', { name: 'Thread' });
  const dialog = page.getByRole('dialog', { name: 'Media preview' });
  // Looking at the cards asks nothing of YouTube.
  await expect(cards).toHaveCount(3);
  expect(asked).toEqual([]);

  // Choosing a card is choosing to watch: it opens large, already playing.
  await cards
    .nth(1)
    .getByRole('button', { name: /Conflict-free sync explained in 12 minutes/ })
    .click();
  await expect(dialog.locator('iframe')).toHaveAttribute(
    'src',
    'https://www.youtube-nocookie.com/embed/munimsample?autoplay=1&rel=0',
  );
  await expect(dialog).toContainText('Conflict-free sync explained in 12 minutes');
  await page.keyboard.press('Escape');
  await expect(dialog).toBeHidden();
  // It is also the one in the thread pane now, with its description.
  await expect(pane.getByRole('heading', { level: 2 })).toHaveText(
    'Conflict-free sync explained in 12 minutes',
  );
  // j and k move through the cards as they do through rows, without opening anything.
  await page.keyboard.press('j');
  await expect(pane.getByRole('heading', { level: 2 })).toHaveText(
    'Kiln firing schedules, a full walkthrough',
  );
  await expect(dialog).toBeHidden();
  // Saving works from a card.
  await cards.first().getByRole('button', { name: 'Save' }).click();
  await expect(cards.first().getByRole('button', { name: 'Save' })).toHaveAttribute(
    'aria-pressed',
    'true',
  );

  // The list, as on every other source's page; and it is still the list after a reload.
  await page.getByRole('group', { name: 'View' }).getByRole('button', { name: 'List' }).click();
  await expect(rows(page)).toHaveCount(4);
  await expect(page.getByRole('list', { name: 'Stream' })).toHaveCount(0);
  await page.reload();
  await showRead(page);
  await expect(rows(page)).toHaveCount(4);
  await page.getByRole('group', { name: 'View' }).getByRole('button', { name: 'Cards' }).click();
  await expect(cards).toHaveCount(3);

  // Other sources have no such switch: their pages are lists.
  await page.goto('/stream/hn');
  await showRead(page);
  await expect(page.getByRole('group', { name: 'View' })).toHaveCount(0);
  await expect(rows(page)).toHaveCount(8);
});

test('ask bar: a question opens Ask, waits for its answer and shows it with what it cites; blank does nothing', async ({
  page,
}) => {
  await open(page, '/today');
  // The box searches until asking is chosen: a search opens the Stream at what it found.
  const box = page.getByRole('search');
  await box.getByLabel('Search').fill('sqlite');
  await box.getByLabel('Search').press('Enter');
  await expect(page).toHaveURL(/\/stream\?q=sqlite$/);
  await expect(page.getByPlaceholder('Search the stream')).toHaveValue('sqlite');
  await expect(rows(page)).toHaveCount(2);
  await page.goto('/today');
  await box.getByRole('button', { name: 'Ask' }).click();
  const bar = box.getByLabel('Ask', { exact: true });
  await bar.fill('');
  await bar.press('Enter');
  await expect(page).toHaveURL(/\/today$/);
  /** Holds the answer where it is, so that each stage can be looked at for as long as needed. */
  const hold = async (answer: string) => {
    await page.unroute('**/api/asks');
    await page.route('**/api/asks', (route) =>
      route.request().method() === 'GET'
        ? route.fulfill({
            json: [
              {
                id: 9,
                question: 'What changed in sync this week?',
                scope: 'everything',
                follows: null,
                about: null,
                status: 'pending',
                answer,
                problem: '',
                cites: [],
                asked_at: new Date(NOW).toISOString(),
              },
            ],
          })
        : route.fallback(),
    );
  };
  await hold('');
  await bar.fill('What changed in sync this week?');
  await bar.press('Enter');
  await expect(page).toHaveURL(/\/ask$/);
  await expect(bar).toHaveValue('');
  // The new question is the latest conversation, so it is the one open beside the list.
  const asked = page.getByRole('region', { name: 'Conversation' });
  const row = page.getByRole('row', { name: /What changed in sync this week\?/ });
  await expect(row).toHaveAttribute('aria-current', 'true');
  // One message so far: the question.
  await expect(row.getByRole('cell').nth(2)).toHaveText('1');
  // The worker has not begun; then the answer is there as far as it is written; then whole.
  // The page asks again until it is.
  await expect(asked.getByRole('status')).toHaveText('Waiting for the answer.');
  await expect(asked.getByLabel(/^Ask a follow-up/)).toHaveCount(0);
  await hold('Sync protocols should be');
  await expect(asked.getByRole('status')).toHaveText('· writing');
  await expect(asked).toContainText('Sync protocols should be');
  await page.unroute('**/api/asks');
  await expect(asked).toContainText('It was asked: What changed in sync this week? [1]');
  await expect(asked.getByRole('status')).toHaveCount(0);
  await expect(asked).toContainText('Ask HN: How do you keep track of long discussions?');
  await expect(asked).toContainText('From everything');
  await expect(row.getByRole('cell').nth(2)).toHaveText('2');
  // It is the server's, so it is still there after a reload.
  await page.reload();
  await expect(page.getByText('It was asked: What changed in sync this week? [1]')).toBeVisible();
});

test('ask: conversations are listed, the latest open; a follow-up joins the one it follows', async ({
  page,
}) => {
  await open(page, '/ask');
  const first = 'What did people say about keeping feeds in sync this week?';
  const thread = 'Show HN: A local-first archive for everything you read';
  const rows = page.getByRole('table', { name: 'Conversations' }).getByRole('row');
  const pane = page.getByRole('region', { name: 'Conversation' });
  // One row for each conversation, the one last added to first (after the header's row). A
  // question about nothing in particular is named by its words; the questions about one post
  // are one conversation, named by the post.
  await expect(rows).toHaveCount(3);
  await expect(rows.nth(1)).toContainText(`${first} From everything`);
  await expect(rows.nth(1)).toHaveAttribute('aria-current', 'true');
  await expect(rows.nth(2)).toContainText(`${thread} 612 points`);
  await expect(rows.nth(2).getByRole('cell').nth(2)).toHaveText('2');
  await expect(pane).toContainText('Three items touch on it.');
  await expect(pane).not.toContainText('Most replies like that the archive');

  // Another question is asked, of something else: it is the latest, so it opens.
  await page.getByRole('button', { name: 'Saved', exact: true }).click();
  await page.getByRole('button', { name: 'Summarize what I saved this week' }).click();
  await expect(pane.getByText('It was asked: Summarize what I saved this week [1]')).toBeVisible();
  await expect(pane).not.toContainText('Three items touch on it.');

  // The earlier one is opened again from its row, or with the keys, and carried on.
  await page.keyboard.press('j');
  await expect(rows.nth(2)).toHaveAttribute('aria-current', 'true');
  await page.keyboard.press('k');
  await rows.nth(2).getByRole('button').click();
  const followUp = page.getByLabel(`Ask a follow-up to: ${first}`);
  await followUp.fill('   ');
  await followUp.press('Enter');
  await followUp.fill('Which of those is newest?');
  await followUp.press('Enter');
  await expect(followUp).toHaveCount(0); // not while its answer is being written
  await expect(pane.getByText('It was asked: Which of those is newest? [1]')).toBeVisible();
  await expect(followUp).toHaveValue('');

  // The follow-up is in the conversation it follows, which stays open and is now the one
  // last added to; it was asked of everything as that was, not of what is chosen now.
  await expect(pane).toContainText(first);
  await expect(pane.getByText('From everything')).toHaveCount(2);
  await expect(rows.nth(1)).toContainText(first);
  await expect(rows.nth(1)).toHaveAttribute('aria-current', 'true');
  await expect(rows.nth(1).getByRole('cell').nth(2)).toHaveText('4');
  await expect(rows.nth(2)).toContainText('Summarize what I saved this week From saved');
  await expect(page).toHaveScreenshot('ask-follow-up-dark.png');
  expect(await axeFailures(page)).toEqual([]);
});

test('ask: a conversation about a post is one chat under a link to the post; a passage of an answer is highlighted where it is', async ({
  page,
}) => {
  await open(page, '/ask');
  const thread = 'Show HN: A local-first archive for everything you read';
  const row = page
    .getByRole('table', { name: 'Conversations' })
    .getByRole('row', { name: new RegExp(thread) });
  await row.getByRole('button').click();
  const pane = page.getByRole('region', { name: 'Conversation' });
  // The post is named once, above the conversation: no answer says again what it is from.
  // A citation shows the words of the thread it rests on, and who wrote them.
  await expect(pane.getByRole('heading')).toHaveText(thread);
  await expect(pane).not.toContainText('From open item');
  await expect(pane.getByText(thread)).toHaveCount(1);
  await expect(pane).toContainText('before anything else [1].');
  // A source's number in the text brings that source up.
  await pane.getByRole('link', { name: 'Source 1' }).first().click();
  await expect(pane.locator('[id^=cite-][id$="-1"]').first()).toBeFocused();
  const cites = pane.getByRole('link', { name: /“/ });
  await expect(cites).toHaveCount(2);
  await expect(cites.nth(0)).toContainText('“Export as the first feature is the right call”pfk');
  await expect(cites.nth(1)).toContainText('“About 400 MB with full text”author');

  const quote = 'how large the index gets for ten thousand articles';
  await selectText(page, quote);
  await page.getByRole('button', { name: 'Highlight', exact: true }).click();
  await expect(pane.locator('mark')).toHaveText(quote);
  await expect(page).toHaveScreenshot('ask-highlight-dark.png');

  // It is still marked after a reload, and is listed with the AI badge and its question.
  await page.reload();
  await showRead(page);
  await row.getByRole('button').click();
  await expect(pane.locator('mark')).toHaveText(quote);
  await page.getByRole('link', { name: /^Highlights/ }).click();
  const from = page.getByText('Summarize this thread · Ask').locator('..');
  await expect(from.getByText('AI', { exact: true })).toBeVisible();
  await expect(page.getByRole('main').locator('mark').first()).toHaveText(quote);
  expect(await axeFailures(page)).toEqual([]);

  // A citation is a link to its words: the post opens in the Stream with them marked and in
  // view, as a search match is.
  await page.getByRole('link', { name: 'Ask', exact: true }).click();
  await row.getByRole('button').click();
  await cites.nth(1).click();
  await showRead(page);
  await expect(page).toHaveURL(/\/stream\?item=3&quote=About\+400\+MB\+with\+full\+text&reply=2$/);
  const opened = page.getByRole('complementary', { name: 'Thread' });
  await expect(opened.getByRole('heading', { level: 2 })).toHaveText(thread);
  await expect(opened.locator('mark[data-found]')).toHaveText('About 400 MB with full text');
  await expect(opened.getByRole('status')).toHaveText('Match 1 of 1');
  await expect(page).toHaveScreenshot('ask-citation-opened-dark.png');

  // The heading is a link to the post itself, which opens in the Stream.
  await page.getByRole('link', { name: 'Ask', exact: true }).click();
  await expect(page).toHaveURL(/\/ask$/);
  await row.getByRole('button').click();
  await pane.getByRole('link', { name: thread }).click();
  await expect(page).toHaveURL(/\/stream\?item=3$/);
  await expect(
    page.getByRole('complementary', { name: 'Thread' }).getByRole('heading', { level: 2 }),
  ).toHaveText(thread);

  // An answer that is still being written cannot be highlighted: it may yet be dropped.
  await page.route('**/api/asks', (route) =>
    route.fulfill({
      json: [
        {
          id: 9,
          question: 'Anything?',
          scope: 'everything',
          follows: null,
          about: null,
          status: 'pending',
          answer: 'Sync protocols should be',
          problem: '',
          cites: [],
          asked_at: new Date(NOW).toISOString(),
        },
      ],
    }),
  );
  await page.goto('/ask');
  // Tried until it holds: the screen is drawn again once the session is known.
  await expect(async () => {
    await selectText(page, 'Sync protocols');
  }).toPass();
  await expect(page.getByRole('button', { name: 'Highlight', exact: true })).toHaveCount(0);
});

test('ask: a question that cannot be sent says so, and one with no model says why', async ({
  page,
}) => {
  await open(page, '/ask');
  await page.route('**/api/asks', (route) =>
    route.request().method() === 'POST' ? route.fulfill({ status: 500 }) : route.fallback(),
  );
  await page.getByRole('button', { name: 'What is new about sync protocols?' }).click();
  await expect(page.getByRole('alert')).toHaveText(
    '“What is new about sync protocols?” could not be sent. Ask it again.',
  );
  await page.unroute('**/api/asks');

  await unfold(page, 'Settings');
  await page.getByRole('link', { name: 'AI', exact: true }).click();
  await page.getByRole('button', { name: 'Remove key for OpenAI' }).click();
  await page
    .getByRole('dialog', { name: 'Remove key' })
    .getByRole('button', { name: 'Remove key' })
    .click();
  await page.getByRole('search').getByRole('button', { name: 'Ask' }).click();
  const bar = page.getByRole('search').getByLabel('Ask', { exact: true });
  await bar.fill('Anything new?');
  await bar.press('Enter');
  await expect(page.getByText('No model is chosen for Ask. Choose one under AI.')).toBeVisible();
});

test('ask: with nothing asked yet the screen says so', async ({ page }) => {
  await fakeServer(page);
  await page.route('**/api/asks', (route) => route.fulfill({ json: [] }));
  await page.goto('/ask');
  await expect(page.getByText('Nothing asked yet.')).toBeVisible();
});

test('digest: it is off until switched on, with the time zone of this browser; a day with nothing written says why', async ({
  page,
}) => {
  await fakeServer(page);
  const none = { daily: null, weekly: null };
  await page.route('**/api/digests', (route) => route.fulfill({ json: { on: false, ...none } }));
  let sent: unknown;
  await page.route('**/api/digests/on', (route) => {
    sent = route.request().postDataJSON();
    return route.fulfill({ json: { on: true, ...none } });
  });
  await page.goto('/digest');
  const toggle = page.getByRole('switch', { name: 'Write digests' });
  await expect(toggle).toHaveAttribute('aria-checked', 'false');
  await expect(
    page.getByText(/^Digest is off\. Switched on, one is written each day/),
  ).toBeVisible();
  await expect(page).toHaveScreenshot('digest-off-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  // Seven o'clock is the owner's: switching it on says where this browser is.
  await toggle.click();
  await expect(toggle).toHaveAttribute('aria-checked', 'true');
  expect(sent).toEqual({ on: true, time_zone: expect.stringMatching(/\w/) });
  await expect(page.getByText('No digest yet. The first one is written at 7:00.')).toBeVisible();

  // A day on which nothing could be written has the reason where the digest would be.
  await page.unroute('**/api/digests');
  await page.route('**/api/digests', (route) =>
    route.fulfill({
      json: {
        on: true,
        weekly: null,
        daily: {
          kind: 'daily',
          day: '2026-11-14',
          lead: '',
          sections: [],
          problem: 'No model is chosen for Digest. Choose one under AI.',
          written_at: new Date(NOW).toISOString(),
        },
      },
    }),
  );
  await page.reload();
  await expect(page.getByRole('heading', { level: 2 })).toHaveText('Saturday 14 November');
  await expect(page.getByText('No model is chosen for Digest. Choose one under AI.')).toBeVisible();
  await page.getByRole('button', { name: 'Weekly' }).click();
  await expect(page.getByText('No digest yet. The first one is written at 7:00.')).toBeVisible();
});

test('digest: the weekly one is headed by its week, and an item it names opens in the Stream', async ({
  page,
}) => {
  await open(page, '/digest');
  await expect(page.getByRole('switch', { name: 'Write digests' })).toHaveAttribute(
    'aria-checked',
    'true',
  );
  await page.getByRole('button', { name: 'Weekly' }).click();
  await expect(page.getByRole('heading', { level: 2 })).toHaveText(/^Week of \d+ \w+$/);
  await page
    .getByRole('link', { name: /Show HN: A local-first archive for everything you read/ })
    .click();
  await expect(page).toHaveURL(/\/stream\?item=3$/);
  await expect(
    page.getByRole('complementary', { name: 'Thread' }).getByRole('heading', { level: 2 }),
  ).toHaveText('Show HN: A local-first archive for everything you read');
});

test('thread question is scoped to the open item', async ({ page }) => {
  await open(page, '/stream');
  const title = await page
    .getByRole('complementary', { name: 'Thread' })
    .getByRole('heading', { level: 2 })
    .innerText();
  await page.getByRole('button', { name: 'AI tools' }).click();
  await page.getByLabel('Ask about this thread').fill('Who disagrees?');
  await page.getByLabel('Ask about this thread').press('Enter');
  await expect(page).toHaveURL(/\/ask$/);
  // The question is in the conversation about that item, which is the one open.
  const pane = page.getByRole('region', { name: 'Conversation' });
  await expect(pane.getByRole('heading')).toHaveText(title);
  await expect(pane).toContainText('Who disagrees?');
  await expect(page.getByRole('button', { name: 'Open item' })).toHaveAttribute(
    'aria-pressed',
    'true',
  );
  await page.getByRole('search').getByRole('button', { name: 'Ask' }).click();
  await expect(page.getByText('in open item')).toBeVisible();
});

test('nothing is summarised automatically: a summary is one press away, as an Ask', async ({
  page,
}) => {
  await open(page, '/stream');
  const thread = page.getByRole('complementary', { name: 'Thread' });
  await expect(thread.getByText('Most replies name saving and search')).toHaveCount(0);
  await thread.getByRole('button', { name: 'AI tools' }).click();
  await thread.getByRole('button', { name: 'Summarize this thread' }).click();
  await expect(page).toHaveURL(/\/ask$/);
  await expect(page.getByText('Summarize this thread')).toBeVisible();
  // It is a conversation about that thread, which is named once, above it.
  await expect(
    page.getByRole('region', { name: 'Conversation' }).getByRole('heading').getByRole('link'),
  ).toBeVisible();
  await expect(page.getByText('From open item')).toHaveCount(0);

  await unfold(page, 'Sources');
  await page.getByRole('link', { name: /^RSS/ }).click();
  await expect(page).toHaveURL(/\/rss/);
  await showRead(page);
  await page.getByRole('button', { name: 'Summarize this article' }).click();
  await expect(page.getByText('Summarize this article')).toBeVisible();
});

/** The rows of the Providers table. A provider's name is also on the prices of its models. */
const providers = (page: Page) => page.getByRole('table', { name: 'Providers' }).getByRole('row');

test('ai: a new key makes that provider selectable; removing a key switches its features off', async ({
  page,
}) => {
  await open(page, '/ai');
  const askModel = page.getByLabel('Model for Ask');
  await expect(askModel).toHaveValue('openai/gpt-5.5');

  // A choice the server refuses is not made, and the row says why.
  await page.route('**/api/ai/features/watch', (route) =>
    route.fulfill({
      status: 422,
      json: { detail: 'OpenAI does not list that model for your key.' },
    }),
  );
  const watchModel = page.getByLabel('Model for Watch matching');
  await watchModel.selectOption('gpt-5.5');
  await expect(page.getByRole('alert')).toHaveText('OpenAI does not list that model for your key.');
  await expect(watchModel).toHaveValue('openai/gpt-5.4-mini');
  await page.unroute('**/api/ai/features/watch');

  await expect(askModel.locator('option', { hasText: 'claude-sonnet-5-5' })).toHaveCount(0);

  await page.getByRole('button', { name: 'Add key for Anthropic' }).click();
  const field = page.getByLabel('Anthropic API key');
  await expect(field).toBeFocused();
  await field.fill('sk-ant-0123456789abcdefWXYZ');
  await field.press('Enter');
  const anthropic = providers(page).filter({ hasText: 'Anthropic' });
  await expect(anthropic).toContainText('Ends in WXYZ');
  await expect(anthropic).toContainText('Connected');
  await expect(page.getByText('sk-ant-0123456789abcdefWXYZ')).toHaveCount(0);
  await askModel.selectOption('claude-sonnet-5-5');
  await expect(askModel).toHaveValue('anthropic/claude-sonnet-5-5');

  // A model in use is asked for its price. Until it has one, its cost is not counted.
  const prices = page.getByRole('table', { name: 'Prices' });
  const sonnet = prices.getByRole('row').filter({ hasText: 'claude-sonnet-5-5' });
  await expect(sonnet).toContainText('No price, so its cost is not counted.');
  await expect(prices.getByRole('row').filter({ hasText: 'gpt-5.5' })).toHaveCount(0);
  await expect(page).toHaveScreenshot('ai-price-missing-dark.png');
  // The button is always live: pressed with a price missing or wrong, it says so.
  const save = page.getByRole('button', { name: 'Save price of claude-sonnet-5-5' });
  await save.click();
  await expect(sonnet.getByRole('alert')).toHaveText('Type both prices, as numbers of 0 or more');
  await sonnet.getByLabel(/^Input price/).fill('3');
  await sonnet.getByLabel(/^Output price/).fill('-15');
  await save.click();
  await expect(sonnet.getByRole('alert')).toHaveText('Type both prices, as numbers of 0 or more');
  await sonnet.getByLabel(/^Output price/).fill('15');
  await sonnet.getByLabel(/^Output price/).press('Enter');
  await expect(sonnet).not.toContainText('No price');
  await expect(sonnet.getByLabel(/^Input price/)).toHaveValue('3');

  // Removing a key asks first, and says what it switches off.
  await page.getByRole('button', { name: 'Remove key for OpenAI' }).click();
  const asked = page.getByRole('dialog', { name: 'Remove key' });
  await expect(asked).toContainText('is switched off until you choose another');
  await asked.getByRole('button', { name: 'Remove key' }).click();
  await expect(page.getByLabel('Model for Digest')).toHaveValue('');
  await expect(page.getByText('No model chosen, so this is off.')).toHaveCount(7);
  await expect(askModel).toHaveValue('anthropic/claude-sonnet-5-5');
  // The choice is the server's: it is still there when the page is loaded again.
  await page.reload();
  await expect(page.getByLabel('Model for Ask')).toHaveValue('anthropic/claude-sonnet-5-5');
  await expect(
    page.getByLabel('Output price of claude-sonnet-5-5, in dollars for a million tokens'),
  ).toHaveValue('15');
  expect(await axeFailures(page)).toEqual([]);
});

test('ai: a rejected key is reported and Cancel leaves things alone', async ({ page }) => {
  await open(page, '/ai');
  await page.getByRole('button', { name: 'Add key for Anthropic' }).click();
  await page.getByRole('button', { name: 'Cancel' }).click();
  await expect(providers(page).filter({ hasText: 'Anthropic' })).toContainText('No key');

  await page.getByRole('button', { name: 'Replace key for OpenAI' }).click();
  // Too short to be a key at all: it is not saved, and the row says why.
  await page.getByLabel('OpenAI API key').fill('short');
  await page.getByRole('button', { name: 'Save key' }).click();
  await expect(page.getByRole('alert')).toHaveText('That is too short to be an API key.');
  // Long enough to ask the provider, which rejects it: it is saved, marked as rejected.
  await page.getByLabel('OpenAI API key').fill('sk-too-short');
  await page.getByRole('button', { name: 'Save key' }).click();
  await expect(providers(page).filter({ hasText: 'OpenAI' })).toContainText('Key rejected');
  await expect(page.getByLabel('Model for Ask')).toBeDisabled();
  await expect(page).toHaveScreenshot('ai-no-working-key-dark.png');
  expect(await axeFailures(page)).toEqual([]);
});

test('ai: if the provider cannot be asked, the key is not saved and the row says so', async ({
  page,
}) => {
  await open(page, '/ai');
  await page.route('**/api/ai/keys/anthropic', (route) =>
    route.fulfill({
      status: 502,
      contentType: 'application/json',
      body: JSON.stringify({
        detail: 'Anthropic could not be reached, so the key was not checked.',
      }),
    }),
  );
  await page.getByRole('button', { name: 'Add key for Anthropic' }).click();
  await page.getByLabel('Anthropic API key').fill('sk-ant-0123456789abcdefWXYZ');
  await page.getByRole('button', { name: 'Save key' }).click();
  await expect(page.getByRole('alert')).toHaveText(
    'Anthropic could not be reached, so the key was not checked.',
  );
  await expect(page.getByLabel('Anthropic API key')).toBeVisible();
  expect(await axeFailures(page)).toEqual([]);
  await page.getByRole('button', { name: 'Cancel' }).click();
  await expect(providers(page).filter({ hasText: 'Anthropic' })).toContainText('No key');

  // If the keys cannot be read at all, the table says so.
  await page.route('**/api/ai/keys', (route) => route.fulfill({ status: 500, body: '' }));
  await page.reload();
  await expect(page.getByRole('alert')).toContainText('Could not load the providers.');
});

test('ai: a change made after the session has locked brings up the lock screen', async ({
  page,
}) => {
  const server = await open(page, '/ai');
  await page.getByRole('button', { name: 'Add key for Anthropic' }).click();
  await page.getByLabel('Anthropic API key').fill('sk-ant-0123456789abcdefWXYZ');
  server.lockNow();
  await page.getByRole('button', { name: 'Save key' }).click();
  await expect(page.getByRole('heading', { name: 'Locked' })).toBeVisible();

  // Unlocked, the screen does not blame the key: nothing was wrong with it.
  await page.getByLabel('Passphrase').fill(GOOD);
  await page.getByRole('button', { name: 'Unlock' }).click();
  await expect(page.getByRole('heading', { name: 'Locked' })).toHaveCount(0);
  await expect(page.getByRole('alert')).toHaveCount(0);
  await page.getByRole('button', { name: 'Save key' }).click();
  await expect(providers(page).filter({ hasText: 'Anthropic' })).toContainText('Connected');
});

test('ai: reaching the monthly limit pauses AI and says so; no limit never pauses', async ({
  page,
}) => {
  await open(page, '/ai');
  await expect(page.getByText('$4.20 of $10.00 this month')).toBeVisible();
  const limit = page.getByLabel('Monthly limit in dollars');
  // What is not an amount is not sent: the limit stays as it was.
  await limit.fill('-3');
  await limit.press('Enter');
  await expect(page.getByText('$4.20 of $10.00 this month')).toBeVisible();
  await limit.fill('4');
  await limit.press('Enter');
  await expect(page.getByText('$4.20 of $4.00 this month')).toBeVisible();
  await expect(page.getByRole('status')).toContainText('AI is paused');
  await expect(page).toHaveScreenshot('ai-paused-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  await page.getByRole('search').getByRole('button', { name: 'Ask' }).click();
  const bar = page.getByRole('search').getByLabel('Ask', { exact: true });
  await bar.fill('Anything new?');
  await bar.press('Enter');
  await expect(page.getByText(/AI is paused: this month's limit is reached/)).toBeVisible();

  await unfold(page, 'Settings');
  await page.getByRole('link', { name: 'AI', exact: true }).click();
  await page.getByRole('switch', { name: 'Monthly limit' }).click();
  await expect(page.getByRole('status')).toHaveCount(0);
  await expect(page.getByLabel('Monthly limit in dollars')).toBeDisabled();
  await expect(page.getByText('$4.20 this month')).toBeVisible();
});

test('ai: usage can be viewed for last month', async ({ page }) => {
  await open(page, '/ai');
  const usage = page.getByRole('table', { name: 'Usage' });
  await expect(usage.getByRole('row').last()).toContainText('$4.20');
  await page.getByRole('button', { name: 'Last month' }).click();
  await expect(usage.getByRole('row').last()).toContainText('$7.85');

  // A month with no calls says so and has no total; a call on a model with no price says that.
  await page.route('**/api/ai/usage?period=last', (route) =>
    route.fulfill({ json: { rows: [], cost: 0 } }),
  );
  await page.route('**/api/ai/usage?period=this', (route) =>
    route.fulfill({
      json: {
        rows: [
          {
            feature: 'ask',
            model: 'gpt-5.5',
            requests: 2,
            tokens_in: 900,
            tokens_out: 40,
            cost: null,
          },
        ],
        cost: 0,
      },
    }),
  );
  await page.reload();
  await expect(usage.getByRole('row').nth(1)).toContainText('No price');
  await page.getByRole('button', { name: 'Last month' }).click();
  await expect(usage).toContainText('No AI use in this period.');
  await expect(usage.getByText('Total')).toHaveCount(0);
});

test('read later: Done removes the row and updates the totals', async ({ page }) => {
  await open(page, '/later');
  await expect(page.getByText('5 items · 1 h 22 min')).toBeVisible();
  await page.getByRole('button', { name: /^Remove from list: Kiln firing schedules/ }).click();
  await expect(page.getByText('4 items · 40 min')).toBeVisible();
  await expect(page.getByRole('link', { name: /^Read later/ })).toHaveText(/4$/);
});

test('read later: j and k move along the rows, l takes one off, z puts it back', async ({
  page,
}) => {
  await open(page, '/later');
  const rows = page.locator('main [data-row]');
  const first = await rows.first().textContent();
  await page.keyboard.press('j');
  await expect(rows.nth(0)).toBeFocused();
  await page.keyboard.press('j');
  await expect(rows.nth(1)).toBeFocused();
  await page.keyboard.press('k');
  await page.keyboard.press('l');
  const notice = page.getByRole('status').filter({ hasText: 'Removed from Read later' });
  await expect(notice).toBeVisible();
  await expect(rows).toHaveCount(4);
  // The keyboard is on the row that was under it.
  await expect(rows.nth(0)).toBeFocused();
  await page.keyboard.press('z');
  await expect(rows).toHaveCount(5);
  await expect(page.getByRole('link', { name: first ?? '', exact: true })).toBeVisible();
  await expect(notice).toHaveCount(0);
  await page.keyboard.press('j');
  await page.keyboard.press('Enter');
  await expect(page).toHaveURL(/\/stream\?item=/);
});

test('a save that did not work is said', async ({ page }) => {
  await open(page, '/stream');
  await page.route('**/api/items/*', (route) =>
    route.request().method() === 'PATCH'
      ? route.fulfill({ status: 503, json: { detail: 'Busy' } })
      : route.fallback(),
  );
  await page.keyboard.press('s');
  await expect(
    page.getByRole('status').filter({ hasText: /^Not (saved|changed)\. / }),
  ).toBeVisible();
});

test('watches: add one of a kind, refuse a duplicate, switch one off, remove one', async ({
  page,
}) => {
  await open(page, '/watches');
  const table = page.getByRole('table', { name: 'Watches' });
  const field = page.getByLabel('Keyword, person or topic');
  // A topic is judged by a model, and is marked as such.
  await page
    .getByRole('group', { name: 'Kind of watch' })
    .getByRole('button', { name: 'Topic' })
    .click();
  await field.fill('sqlite');
  await field.press('Enter');
  await expect(table.getByRole('row')).toHaveCount(7);
  await expect(field).toHaveValue('');
  const added = table.getByRole('row', { name: /sqlite/ });
  await expect(added).toContainText('Topic');
  // The badge is for a match a model judged, not for the kind of watch.
  await expect(added.getByText('AI', { exact: true })).toHaveCount(0);
  await expect(added).toContainText('No matches');
  // The same again is refused by the server, which says why; what was typed stays.
  await field.fill('SQLite');
  await field.press('Enter');
  await expect(page.getByRole('alert')).toHaveText('There is already a watch for that.');
  await expect(table.getByRole('row')).toHaveCount(7);
  await expect(field).toHaveValue('SQLite');

  // Off, a watch is not counted and its matches are not listed.
  const matches = page.getByRole('table', { name: 'Latest matches' }).getByRole('row');
  await expect(page.getByRole('link', { name: /^Watches/ })).toHaveText(/19$/);
  await expect(matches).toHaveCount(4);
  await page.getByRole('switch', { name: 'Watch rate limits' }).click();
  await expect(page.getByRole('link', { name: /^Watches/ })).toHaveText(/12$/);
  await expect(matches).toHaveCount(3);
  // A switched-off watch is dimmed but must stay readable.
  expect(await axeFailures(page)).toEqual([]);

  // Removed at once, with Undo offered; left alone for ten seconds it is gone for good.
  await page.getByRole('button', { name: 'Remove watch kiln' }).click();
  await expect(table.getByRole('row')).toHaveCount(6);
  const notice = page.getByRole('status').filter({ hasText: 'removed' });
  await notice.getByRole('button', { name: 'Undo' }).click();
  await expect(table.getByRole('row')).toHaveCount(7);
  await page.getByRole('button', { name: 'Remove watch kiln' }).click();
  await page.clock.runFor(11_000);
  await expect(table.getByRole('row')).toHaveCount(6);
  await expect(page.getByRole('link', { name: /^Watches/ })).toHaveText(/8$/);

  // A match opens its item in the Stream.
  await matches.getByRole('link', { name: /^Show HN: A local-first archive/ }).click();
  await expect(page).toHaveURL(/\/stream\?item=3$/);
});

test('watches: a topic that cannot be judged says why; with none, the screen says so', async ({
  page,
}) => {
  await fakeServer(page);
  const problem =
    'No model is chosen for Watch matching, so this topic is not looked for. Choose one under AI.';
  await page.route('**/api/watches', (route) =>
    route.fulfill({
      json: {
        watches: [
          { id: 1, name: 'local-first', kind: 'topic', on: true, week: 0, last: null, problem },
        ],
        matches: [],
      },
    }),
  );
  await page.goto('/watches');
  await expect(page.getByRole('row', { name: /local-first/ })).toContainText(problem);
  await expect(page.getByText('No matches yet.')).toBeVisible();
  // The sidebar's counts arrive on their own: the picture is taken once they are in.
  await expect(page.getByRole('link', { name: /^Watches/ })).toHaveText(/19$/);
  await expect(page.getByRole('link', { name: /^Stream/ })).toHaveText(/22$/);
  await expect(page).toHaveScreenshot('watches-problem-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  await page.unroute('**/api/watches');
  await page.route('**/api/watches', (route) =>
    route.fulfill({ json: { watches: [], matches: [] } }),
  );
  await page.reload();
  await expect(page.getByText('No watches yet. Add a keyword, person or topic.')).toBeVisible();
  // Today says so too, where its watches would be.
  await page.getByRole('link', { name: 'Today', exact: true }).click();
  await expect(page.getByText('No matches yet.')).toBeVisible();
});

test("links: a bare address is a one-line card with its page's title and icon; a worded link keeps its words", async ({
  page,
}) => {
  await open(page, '/rss');
  const card = page.getByRole('link', { name: 'Working notes: what a week view is for' });
  await expect(card).toBeVisible();
  await expect(card).toHaveAttribute('href', 'https://fieldnotes.example/calendar/working-notes');
  await expect(card.locator('img')).toBeVisible();
  // The card is no taller than the line it sits in.
  const tall = await card.evaluate((a) => {
    const line = parseFloat(getComputedStyle(a.parentElement ?? a).lineHeight);
    return a.getBoundingClientRect().height - line;
  });
  expect(tall).toBeLessThanOrEqual(0.5);

  // A link with words of its own keeps them, with its site's icon in front and the page's
  // title on hover.
  const worded = page.getByRole('link', { name: 'An earlier note' });
  await expect(worded).toHaveText('An earlier note');
  await expect(worded).toHaveAttribute('title', 'An earlier note on calendars');
  await expect(worded.locator('img')).toBeVisible();

  // The address is still in the text, unseen, so a highlight made after the card is marked
  // where it was made, now and after a reload.
  await selectText(page, 'kept up to date');
  await page.getByRole('button', { name: 'Highlight', exact: true }).click();
  await expect(page.getByRole('main').locator('mark')).toHaveText('kept up to date');
  await page.reload();
  await showRead(page);
  await expect(page.getByRole('main').locator('mark')).toHaveText('kept up to date');
  expect(await axeFailures(page)).toEqual([]);
});

test('rss: choosing a feed and an article', async ({ page }) => {
  await open(page, '/rss');
  // Feeds are listed by title, and the first one is open.
  await expect(page.getByRole('heading', { level: 2 })).toHaveText(
    'Designing a calendar that does less',
  );
  await expect(page.getByRole('link', { name: /^RSS/ })).toHaveText(/7$/);

  // The article is drawn from blocks. A link in it leaves Munim in a new tab, telling the site
  // nothing about where the reader came from.
  const link = page.getByRole('link', { name: 'An earlier note' });
  await expect(link).toHaveAttribute('href', 'https://fieldnotes.example/earlier');
  await expect(link).toHaveAttribute('target', '_blank');
  await expect(link).toHaveAttribute('rel', 'noreferrer');
  // An image that cannot be had says so where it would have been.
  const missing = page.getByText('An image could not be loaded: The month view it replaces');
  await missing.scrollIntoViewIfNeeded();
  // The line across the top follows the scrolling: the picture is taken once it has.
  await expect(page.getByRole('progressbar', { name: 'Read so far' })).not.toHaveAttribute(
    'aria-valuenow',
    '0',
  );
  await expect(page).toHaveScreenshot('rss-article-end-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  await page.getByRole('button', { name: /^Wire Notes/ }).click();
  await expect(page.getByRole('heading', { level: 2 })).toHaveText(
    'The case for boring sync protocols',
  );
  await page.getByRole('button', { name: /What a retry budget is/ }).click();
  await expect(page.getByRole('heading', { level: 2 })).toHaveText('What a retry budget is');
  // Its length is told in words and in the minutes they take.
  await expect(page.getByText('Wire Notes · 2d · 903 words · 4 min')).toBeVisible();
  await expect(page.getByRole('link', { name: 'Open original' })).toHaveAttribute(
    'href',
    /^https:\/\/example\.com\/items\/\d+$/,
  );
});

test('rss: adding a feed opens it; an address that is not a feed says so', async ({ page }) => {
  await open(page, '/rss');
  const field = page.getByLabel('Feed URL');
  await field.fill('https://example.com/a-page');
  await page.getByRole('button', { name: 'Add feed' }).click();
  await expect(page.getByRole('alert')).toHaveText('That address is not an RSS or Atom feed.');
  await expect(page).toHaveScreenshot('rss-add-problem-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  await field.fill('https://example.com/feed.xml');
  await expect(page.getByRole('alert')).toBeHidden();
  await page.getByRole('button', { name: 'Add feed' }).click();
  await expect(page.getByRole('heading', { level: 2 })).toHaveText('The first example');
  await expect(page.getByRole('button', { name: /^Example Feed/ })).toHaveAttribute(
    'aria-current',
    'true',
  );
  await expect(field).toHaveValue('');
  await expect(page.getByRole('link', { name: /^RSS/ })).toHaveText(/8$/);

  await field.fill('https://example.com/feed.xml');
  await page.getByRole('button', { name: 'Add feed' }).click();
  await expect(page.getByRole('alert')).toHaveText('That feed is already here.');
  // The complaint goes away when another feed is chosen.
  await page.getByRole('button', { name: /^Wire Notes/ }).click();
  await expect(page.getByRole('alert')).toBeHidden();
});

for (const theme of ['Dark', 'Light'] as const) {
  test(`rss: removing a feed asks first and says what happens to its articles (${theme})`, async ({
    page,
  }) => {
    await open(page, '/rss', theme);
    await page.getByRole('button', { name: /^Wire Notes/ }).click();
    await expect(page.getByText('2 articles')).toBeVisible();
    await page.getByRole('button', { name: 'Remove feed: Wire Notes' }).click();

    // One of its two articles is highlighted, so it stays.
    const dialog = page.getByRole('dialog', { name: 'Remove feed' });
    await expect(dialog.getByRole('heading')).toHaveText('Remove Wire Notes?');
    await expect(dialog).toContainText(
      'Munim stops following this feed. 1 article is deleted. The 1 you saved, queued or highlighted is kept.',
    );
    // The safe answer has the focus, so Enter does not delete anything.
    await expect(dialog.getByRole('button', { name: 'Cancel' })).toBeFocused();
    await expect(page).toHaveScreenshot(`rss-remove-feed-${theme.toLowerCase()}.png`);
    expect(await axeFailures(page)).toEqual([]);
  });
}

test('rss: a removed feed is gone, with its articles, except what was kept', async ({ page }) => {
  await open(page, '/rss');
  await page.getByRole('button', { name: /^Wire Notes/ }).click();
  await page.getByRole('button', { name: 'Remove feed: Wire Notes' }).click();
  const dialog = page.getByRole('dialog', { name: 'Remove feed' });

  // Cancel, and Escape, change nothing.
  await dialog.getByRole('button', { name: 'Cancel' }).click();
  await expect(dialog).toHaveCount(0);
  await page.getByRole('button', { name: 'Remove feed: Wire Notes' }).click();
  await page.keyboard.press('Escape');
  await expect(dialog).toHaveCount(0);
  await expect(page.getByRole('button', { name: /^Wire Notes/ })).toBeVisible();

  await page.getByRole('button', { name: 'Remove feed: Wire Notes' }).click();
  await dialog.getByRole('button', { name: 'Remove feed' }).click();
  await expect(dialog).toHaveCount(0);
  await expect(page.getByRole('button', { name: /^Wire Notes/ })).toHaveCount(0);
  // The first feed is shown again, and the count of feed articles follows: the one that was
  // kept no longer belongs to a feed, so it is in the Stream but not on this screen.
  await expect(page.getByRole('heading', { level: 2 })).toHaveText(
    'Designing a calendar that does less',
  );
  await expect(page.getByRole('link', { name: /^RSS/ })).toHaveText(/5$/);

  // The highlighted article is still in the stream, under the feed's name; the other is not.
  await page.getByRole('link', { name: /^Stream/ }).click();
  await expect(page).toHaveURL(/\/stream/);
  await showRead(page);
  await expect(
    page.getByRole('button', { name: /^The case for boring sync protocols/ }),
  ).toBeVisible();
  await expect(
    page.getByRole('row').filter({ hasText: 'The case for boring sync protocols' }),
  ).toContainText('Wire Notes');
  await expect(page.getByRole('button', { name: /^What a retry budget is/ })).toHaveCount(0);
});

test('rss: the removal dialog counts an article saved a moment ago', async ({ page }) => {
  await open(page, '/rss');
  await page.getByRole('button', { name: /^Wire Notes/ }).click();
  await page.getByRole('button', { name: /What a retry budget is/ }).click();
  await page.getByRole('article').getByRole('button', { name: 'Save' }).click();
  await expect(page.getByRole('article').getByRole('button', { name: 'Saved' })).toBeVisible();
  await page.getByRole('button', { name: 'Remove feed: Wire Notes' }).click();
  // Its other article was already highlighted, so now both stay.
  await expect(page.getByRole('dialog', { name: 'Remove feed' })).toContainText(
    'Its 2 articles you saved, queued or highlighted are kept. Nothing is deleted.',
  );
});

test('rss: if a feed cannot be removed, the dialog says so and stays', async ({ page }) => {
  await open(page, '/rss');
  await page.route('**/api/feeds/*', (route) => route.abort());
  await page.getByRole('button', { name: /^Remove feed:/ }).click();
  const dialog = page.getByRole('dialog', { name: 'Remove feed' });
  await dialog.getByRole('button', { name: 'Remove feed' }).click();
  await expect(dialog.getByRole('alert')).toHaveText('Could not reach the server.');
  await expect(dialog).toBeVisible();
});

test('rss: with no feeds, and when the server fails, the screen says so', async ({ page }) => {
  await fakeServer(page);
  await page.route('**/api/feeds', (route) =>
    route.fulfill({ status: 200, contentType: 'application/json', body: '[]' }),
  );
  await page.goto('/rss');
  await expect(page.getByText('No feeds yet. Add one below.')).toBeVisible();
  await expect(page.getByText('Add a feed by its address to start reading.')).toBeVisible();
  await expect(page).toHaveScreenshot('rss-empty-dark.png');

  await page.unroute('**/api/feeds');
  await page.route('**/api/feeds', (route) => route.fulfill({ status: 500, body: '' }));
  await page.reload();
  await expect(page.getByRole('alert')).toContainText('Could not load your feeds.');
  await expect(page).toHaveScreenshot('rss-failed-dark.png');
  await page.unroute('**/api/feeds');
  await page.getByRole('button', { name: 'Try again' }).click();
  await expect(page.getByRole('button', { name: /^Wire Notes/ })).toBeVisible();
});

test('connections: only sources Munim reads are listed, and feeds show their real state', async ({
  page,
}) => {
  await open(page, '/connections');
  // Every source listed is one Munim really reads: none is shown as not available.
  await expect(page.getByRole('row').filter({ hasText: 'Reddit' })).toHaveCount(0);
  const rss = page.getByRole('row').filter({ hasText: 'RSS' });
  await expect(rss).toContainText('5 feeds');
  await expect(rss).toContainText('31 min ago');
  await expect(rss).toContainText('Connected');
  // What is not built has no row and no button: it is said in words.
  await expect(
    page.getByText('Calendar, Mail and Budget are planned and not built yet'),
  ).toBeVisible();
  await expect(page.getByRole('button', { name: /^Later/ })).toHaveCount(0);
  // A feed added this minute was fetched "Just now", not "0 min ago".
  await page.getByRole('link', { name: 'Manage feeds' }).click();
  await expect(page).toHaveURL(/\/rss$/);
  await page.getByLabel('Feed URL').fill('https://feeds.example/new.xml');
  await page.getByRole('button', { name: 'Add feed' }).click();
  await expect(page.getByRole('button', { name: /^Example Feed/ })).toBeVisible();
  await unfold(page, 'Settings');
  await page.getByRole('link', { name: 'Connections' }).click();
  await expect(rss).toContainText('6 feeds');
  await expect(rss).toContainText('Just now');
});

test('x: a token is pasted in under Connections, and a watch is then switched on for X', async ({
  page,
}) => {
  await open(page, '/watches');
  // Without a token the switch cannot be used, and the screen says where X is set up. A topic
  // has no such switch: X can only be asked for words and accounts.
  const onX = page.getByRole('switch', { name: 'Look on X for rate limits' });
  await expect(onX).toBeDisabled();
  await expect(page.getByRole('switch', { name: 'Look on X for local-first' })).toHaveCount(0);
  await page.getByRole('link', { name: 'set up X under Connections' }).click();

  const row = page.getByRole('row').filter({ hasText: 'Watches only' });
  await expect(row).toContainText('Not set up');
  await expect(row).toContainText('Disconnected');
  await page.getByRole('button', { name: 'Set up X' }).click();
  const setup = page.getByRole('region', { name: 'X setup' });
  await expect(setup).toContainText('at most 10 posts');
  await expect(page).toHaveScreenshot('connections-x-setup-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  await setup.getByLabel('X Bearer Token').fill('AAAA-made-up-token-for-the-test-WXYZ');
  await setup.getByRole('button', { name: 'Save' }).click();
  // Only its last characters are shown, never the token.
  await expect(row).toContainText('Token ending WXYZ');
  await expect(row).toContainText('Connected');
  await expect(setup).toHaveCount(0);
  await expect(page.getByText('made-up-token')).toHaveCount(0);

  await page.getByRole('link', { name: /^Watches/ }).click();
  await expect(onX).toBeEnabled();
  await onX.click();
  await expect(onX).toHaveAttribute('aria-checked', 'true');
  await expect(page.getByRole('link', { name: 'set up X under Connections' })).toHaveCount(0);
  await expect(page).toHaveScreenshot('watches-on-x-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  // Disconnected, the token is forgotten.
  await unfold(page, 'Settings');
  await page.getByRole('link', { name: 'Connections', exact: true }).click();
  // It asks first, and says what is lost.
  await page.getByRole('button', { name: 'Disconnect X' }).click();
  const asked = page.getByRole('dialog', { name: 'Disconnect X' });
  await expect(asked).toContainText('forgets the token');
  await asked.getByRole('button', { name: 'Disconnect X' }).click();
  await expect(row).toContainText('Not set up');
});

test('connections: YouTube is disconnected, and can be connected again with one click', async ({
  page,
}) => {
  await open(page, '/connections');
  const row = page.getByRole('row').filter({ hasText: 'YouTube' });
  await expect(row).toContainText('Your subscriptions');
  await expect(row).toContainText('9 min ago');
  await expect(row).toContainText('Connected');
  await expect(page.getByRole('region', { name: 'YouTube setup' })).toHaveCount(0);

  // It asks first: backing out leaves it connected, and saying yes disconnects it.
  await page.getByRole('button', { name: 'Disconnect YouTube' }).click();
  const asked = page.getByRole('dialog', { name: 'Disconnect YouTube' });
  await expect(asked).toContainText('forgets the sign-in');
  await asked.getByRole('button', { name: 'Cancel' }).click();
  await expect(row).toContainText('Connected');
  await page.getByRole('button', { name: 'Disconnect YouTube' }).click();
  await asked.getByRole('button', { name: 'Disconnect YouTube' }).click();
  await expect(row).toContainText('Ready to connect');
  await expect(row).toContainText('Disconnected');
  // The client ID and secret stay, so connecting again is a link to Google's sign-in.
  await expect(page.getByRole('link', { name: 'Connect YouTube' })).toHaveAttribute(
    'href',
    '/api/sources/youtube/start',
  );
  await expect(page.getByRole('region', { name: 'YouTube setup' })).toContainText(
    'The client ID and secret are saved.',
  );
});

for (const theme of ['Dark', 'Light'] as const) {
  test(`connections: YouTube is set up with a Google client ID and secret (${theme})`, async ({
    page,
  }) => {
    const server = await open(page, '/connections', theme);
    server.youtubeFresh();
    await page.reload();
    const row = page.getByRole('row').filter({ hasText: 'YouTube' });
    await expect(row).toContainText('Not set up');
    await page.getByRole('button', { name: 'Set up YouTube' }).click();

    const setup = page.getByRole('region', { name: 'YouTube setup' });
    // The address the owner must give Google is shown to be copied.
    await expect(setup).toContainText('http://localhost:4173/api/sources/youtube/callback');
    await expect(setup).toContainText('Google ends the sign-in after 7 days');
    await expect(page).toHaveScreenshot(`connections-youtube-setup-${theme.toLowerCase()}.png`);
    expect(await axeFailures(page)).toEqual([]);

    await setup.getByLabel('Client ID').fill('short');
    await setup.getByLabel('Client secret').fill('short');
    await setup.getByRole('button', { name: 'Save' }).click();
    await expect(setup.getByRole('alert')).toHaveText(
      'That is too short to be a client ID and secret.',
    );

    await setup.getByLabel('Client ID').fill('1234567890-abc.apps.googleusercontent.com');
    await setup.getByLabel('Client secret').fill('a-made-up-client-secret');
    await setup.getByRole('button', { name: 'Save' }).click();
    await expect(row).toContainText('Ready to connect');
    await expect(page.getByRole('link', { name: 'Connect YouTube' })).toBeVisible();
    // Neither value is shown again.
    await expect(page.getByText('a-made-up-client-secret')).toHaveCount(0);
    await expect(setup.getByLabel('Client secret')).toHaveCount(0);
  });
}

test('connections: a sign-in to Google that failed says why', async ({ page }) => {
  const server = await open(page, '/connections');
  server.youtubeFresh('Google sign-in was cancelled.');
  await page.reload();
  await expect(page.getByRole('region', { name: 'YouTube setup' }).getByRole('status')).toHaveText(
    'Google sign-in was cancelled.',
  );
  await expect(page.getByRole('link', { name: 'Connect YouTube' })).toBeVisible();
});

test('connections: Hacker News is switched off and on at the server', async ({ page }) => {
  await open(page, '/connections');
  const row = page.getByRole('row').filter({ hasText: 'Hacker News' });
  await expect(row).toContainText('Front page');
  await expect(row).toContainText('2 min ago');
  await expect(row).toContainText('Connected');
  await page.getByRole('button', { name: 'Disconnect Hacker News' }).click();
  await expect(row).toContainText('Disconnected');
  // It is the server's state, so it is still off after a reload.
  await page.reload();
  await expect(row).toContainText('Disconnected');
  await page.getByRole('button', { name: 'Connect Hacker News' }).click();
  await expect(row).toContainText('Connected');

  // If the server cannot be asked, the row says so and its button does nothing.
  await page.route('**/api/sources/hacker-news', (route) =>
    route.fulfill({ status: 500, body: '' }),
  );
  await page.reload();
  await expect(row).toContainText('Could not load');
  await expect(page.getByRole('button', { name: 'Connect Hacker News' })).toBeDisabled();
});

test('settings: the Encryption card says what this install does, and no more', async ({ page }) => {
  await open(page, '/settings');
  const card = page.locator('section').filter({ hasText: 'Encryption' }).first();
  await expect(card).toContainText('Secrets are sealed');
  await expect(card).toContainText('kept as plain text in the database');
  await expect(card).toContainText('A file in the data folder, master.key');
  await expect(card).toContainText('1 API key, 1 source sign-in');
  await expect(card).toContainText('Kept only as a hash, never as written');
  // The tests reach the app over http on this machine, and the card says exactly that.
  await expect(card).toContainText('Not encrypted, and it never leaves this machine');
  // None of the handoff's claims, which are false for this app.
  for (const claim of ['End-to-end', 'Keys stay on your devices', 'cannot read']) {
    await expect(page.getByText(claim)).toHaveCount(0);
  }

  // If the facts cannot be read, it says so instead of guessing.
  await page.route('**/api/security', (route) => route.fulfill({ status: 500, body: '' }));
  await page.reload();
  await expect(card).toContainText('Could not load');
  await expect(card).toContainText('Kept only as a hash');
});

test('settings: export is a download; deleting everything asks for the passphrase', async ({
  page,
}) => {
  await open(page, '/settings');
  const exportLink = page.getByRole('link', { name: 'Export everything' });
  await expect(exportLink).toHaveAttribute('href', '/api/export');
  await expect(exportLink).toHaveAttribute('download', '');

  await page.getByRole('button', { name: 'Delete all data' }).click();
  const field = page.getByLabel('Passphrase to confirm deleting');
  await expect(field).toBeFocused();
  await expect(
    page.getByText('This cannot be undone. Enter your passphrase to confirm.'),
  ).toBeVisible();
  await expect(page).toHaveScreenshot('settings-delete-all-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  // Cancel changes nothing; neither does a wrong passphrase.
  await page.getByRole('button', { name: 'Cancel' }).click();
  await expect(field).toHaveCount(0);
  await page.getByRole('button', { name: 'Delete all data' }).click();
  await field.fill('not it');
  await page.getByRole('button', { name: 'Delete everything' }).click();
  await expect(page.getByRole('alert')).toHaveText('That passphrase is not right.');
  await expect(page.getByRole('link', { name: /^Stream/ })).toHaveText(/22$/);

  await field.fill(GOOD);
  await page.getByRole('button', { name: 'Delete everything' }).click();
  await expect(page.getByRole('status')).toHaveText('Everything was deleted.');
  await expect(field).toHaveCount(0);
  // Every count follows, and the owner is still signed in.
  await expect(page.getByRole('link', { name: /^Stream/ })).toHaveText(/0$/);
  await expect(page.getByRole('link', { name: /^Highlights/ })).toHaveText(/0$/);
  await page.getByRole('link', { name: /^Stream/ }).click();
  await expect(
    page.getByText('Nothing here yet. Connect a source and its items appear here.'),
  ).toBeVisible();
});

test('settings: after three wrong passphrases, deleting has to wait', async ({ page }) => {
  await open(page, '/settings');
  await page.getByRole('button', { name: 'Delete all data' }).click();
  const field = page.getByLabel('Passphrase to confirm deleting');
  for (let i = 0; i < 3; i++) {
    await field.fill('wrong');
    await page.getByRole('button', { name: 'Delete everything' }).click();
    await expect(page.getByRole('alert')).toHaveText('That passphrase is not right.');
    await field.fill('');
  }
  await field.fill(GOOD);
  await page.getByRole('button', { name: 'Delete everything' }).click();
  await expect(page.getByRole('alert')).toHaveText(/Too many attempts\. Try again in 30 seconds\./);
  await expect(page.getByRole('link', { name: /^Stream/ })).toHaveText(/22$/);
});

test('settings: appearance applies at once and survives a reload', async ({ page }) => {
  // Not open(): its init script would reset the saved theme on reload.
  await fakeServer(page);
  await page.goto('/settings');
  await page.getByRole('button', { name: 'Light' }).click();
  await page.getByRole('button', { name: 'Blue' }).click();
  await page.getByRole('button', { name: 'Roomy' }).click();
  const html = page.locator('html');
  await expect(html).toHaveAttribute('data-theme', 'light');
  await page.reload();
  await expect(html).toHaveAttribute('data-theme', 'light');
  await expect(page.getByRole('button', { name: 'Blue' })).toHaveAttribute('aria-pressed', 'true');
  await expect(page.getByRole('button', { name: 'Roomy' })).toHaveAttribute('aria-pressed', 'true');
});

test('first run: the passphrase must be long enough and repeated exactly', async ({ page }) => {
  await open(page, '/', 'Dark', 'Comfortable', 'setup');
  const first = page.getByLabel('Passphrase', { exact: true });
  await expect(first).toBeFocused();
  await first.fill('short');
  await page.getByLabel('Repeat passphrase').fill('short');
  await page.getByRole('button', { name: 'Create and open Munim' }).click();
  await expect(page.getByRole('alert')).toHaveText('Use at least 12 characters.');
  await expect(page.getByRole('heading', { name: 'Set a passphrase' })).toBeVisible();

  await first.fill(GOOD);
  await page.getByLabel('Repeat passphrase').fill('four unrelated wordz');
  await page.getByRole('button', { name: 'Create and open Munim' }).click();
  await expect(page.getByRole('alert')).toHaveText('The two entries do not match.');
  await expect(page).toHaveScreenshot('setup-problem-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  await page.getByLabel('Repeat passphrase').fill(GOOD);
  await page.getByRole('button', { name: 'Create and open Munim' }).click();
  await expect(page).toHaveURL(/\/today$/);
  await expect(page.getByRole('heading', { name: 'Today' })).toBeVisible();
});

test('sign-in: a wrong passphrase is refused, the right one opens the page that was asked for', async ({
  page,
}) => {
  await open(page, '/saved', 'Dark', 'Comfortable', 'signed_out');
  const field = page.getByLabel('Passphrase');
  await field.fill('wrong');
  await field.press('Enter');
  await expect(page.getByRole('alert')).toHaveText('That passphrase is not right.');
  await expect(field).toHaveValue('');
  await expect(page).toHaveScreenshot('sign-in-wrong-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  await field.fill(GOOD);
  await field.press('Enter');
  await expect(page.getByRole('heading', { name: 'Saved' })).toBeVisible();
  await expect(page).toHaveURL(/\/saved$/);
});

test('sign-in: after three wrong passphrases the server makes even the right one wait', async ({
  page,
}) => {
  await page.clock.install();
  const server = await open(page, '/', 'Dark', 'Comfortable', 'signed_out', false);
  const field = page.getByLabel('Passphrase');
  const button = page.getByRole('button', { name: 'Sign in' });
  for (let i = 0; i < 3; i++) {
    await field.fill('wrong');
    await button.click();
    // The field empties when the answer arrives; a click before that would be ignored.
    await expect(field).toHaveValue('');
    await expect(page.getByRole('alert')).toHaveText('That passphrase is not right.');
  }
  // Stop the clock, so the countdown stays at 30 for the screenshot. A second ahead, because the
  // page's clock may already be past this process's "now", and it cannot be set backwards.
  await page.clock.pauseAt(Date.now() + 1000);
  await field.fill(GOOD);
  await button.click();
  await expect(page.getByRole('alert')).toHaveText('Too many attempts. Try again in 30 seconds.');
  await expect(button).toBeDisabled();
  await expect(field).toBeDisabled();
  await expect(page).toHaveScreenshot('sign-in-waiting-dark.png');

  await page.clock.fastForward(12_000);
  await expect(page.getByRole('alert')).toHaveText('Too many attempts. Try again in 18 seconds.');

  server.waitIsOver();
  await page.clock.fastForward(18_000);
  await expect(button).toBeEnabled();
  await expect(page.getByRole('alert')).toBeHidden();
  await field.fill(GOOD);
  await button.click();
  await expect(page.getByRole('heading', { name: 'Today' })).toBeVisible();
});

test('sign-in by email: a code is sent, a wrong one is refused, the right one opens Munim', async ({
  page,
}) => {
  await fakeServer(page, 'signed_out');
  await page.route('**/api/session', (route) =>
    route.fulfill({ json: { state: 'signed_out', sign_in: 'email' } }),
  );
  await page.goto('/today');
  // Nobody types an address: the code can only go to the owner's.
  await expect(page.getByRole('textbox')).toHaveCount(0);
  await expect(page).toHaveScreenshot('sign-in-email-dark.png');
  await page.getByRole('button', { name: 'Send me a code' }).click();
  const field = page.getByLabel('Code');
  await expect(field).toBeFocused();
  await expect(page).toHaveScreenshot('sign-in-email-code-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  await field.fill('00000000');
  await field.press('Enter');
  await expect(page.getByRole('alert').first()).toHaveText(
    'That code is not right, or is no longer good. Ask for a new one.',
  );
  await field.fill(GOOD_CODE);
  await field.press('Enter');
  await expect(page.getByRole('heading', { name: 'Today' })).toBeVisible();
});

test('sign-in by email: the settings say so, there is no lock, and deleting everything takes a mailed code', async ({
  page,
}) => {
  await fakeServer(page);
  // Or the devices' ages in the picture would follow the real date.
  await page.clock.setFixedTime(NOW);
  await page.route('**/api/session', (route) =>
    route.fulfill({ json: { state: 'open', sign_in: 'email' } }),
  );
  await page.goto('/settings');
  await expect(
    page.getByText('You sign in with a code sent to the owner', { exact: false }),
  ).toBeVisible();
  await expect(page.getByRole('button', { name: 'Lock now' })).toHaveCount(0);
  await expect(page.getByRole('button', { name: 'Change' })).toHaveCount(0);
  // Signing a device out is how it is closed.
  await expect(page.getByRole('button', { name: 'Sign out', exact: true })).toBeVisible();
  await expect(page.getByRole('link', { name: /^Stream/ })).toHaveText(/22$/);
  await expect(page).toHaveScreenshot('settings-email-sign-in-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  await page.getByRole('button', { name: 'Delete all data' }).click();
  await expect(
    page.getByText('A code was sent to your email: enter it to confirm.', { exact: false }),
  ).toBeVisible();
  const code = page.getByLabel('Code to confirm deleting');
  await code.fill('111111');
  await page.getByRole('button', { name: 'Delete everything' }).click();
  await expect(page.getByText('That code is not right, or is no longer good.')).toBeVisible();
  await code.fill(GOOD_CODE);
  await page.getByRole('button', { name: 'Delete everything' }).click();
  await expect(page.getByText('Everything was deleted.')).toBeVisible();
});

test("sign-in on an install with no mail: the code is in the server's log, and the screens say so", async ({
  page,
}) => {
  await fakeServer(page, 'signed_out');
  let state = 'signed_out';
  await page.route('**/api/session', (route) => route.fulfill({ json: { state, sign_in: 'log' } }));
  await page.goto('/settings');
  await expect(page.getByText('This install has no mail', { exact: false })).toBeVisible();
  await page.getByRole('button', { name: 'Send me a code' }).click();
  await expect(
    page.getByText("A code was written to the server's log.", { exact: false }),
  ).toBeVisible();
  await page.getByLabel('Code').fill(GOOD_CODE);
  state = 'open';
  await page.getByLabel('Code').press('Enter');
  await expect(
    page.getByText('You sign in with a code that Munim writes to its own log', { exact: false }),
  ).toBeVisible();
  await expect(page.getByRole('button', { name: 'Lock now' })).toHaveCount(0);
});

test('idle lock: with nothing touched for the chosen time the screen locks itself', async ({
  page,
}) => {
  await page.clock.install();
  await open(page, '/settings', 'Dark', 'Comfortable', 'open', false);
  await page
    .getByRole('group', { name: 'Lock after' })
    .getByRole('button', { name: '5 min', exact: true })
    .click();
  await expect(page.getByRole('button', { name: '5 min', exact: true })).toHaveAttribute(
    'aria-pressed',
    'true',
  );
  // Not yet, a little before the time is up.
  await page.clock.fastForward('04:30');
  await expect(page.getByRole('heading', { name: 'Security and settings' })).toBeVisible();
  // And then it is: the app is covered and cannot be reached, by pointer, keyboard or reader.
  await page.clock.fastForward('01:00');
  await expect(page.getByRole('heading', { name: 'Locked' })).toBeVisible();
  await expect(page.locator('[inert]').getByText('Sign-in and lock')).toHaveCount(1);
});

test('if the server cannot be reached the app says so, and Try again asks it again', async ({
  page,
}) => {
  await page.route('**/api/**', (route) => route.abort());
  await page.goto('/today');
  await expect(page.getByRole('alert')).toContainText('Could not load Munim.');
  await expect(page).toHaveScreenshot('unreachable-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  await page.unroute('**/api/**');
  await fakeServer(page);
  await page.getByRole('button', { name: 'Try again' }).click();
  await expect(page.getByRole('heading', { name: 'Today' })).toBeVisible();
});

test('a session that the server has locked or ended is followed by the app', async ({ page }) => {
  await open(page, '/settings');
  await expect(page.getByText('Safari on iPhone')).toBeVisible();
  // The server locks the session behind the app's back, as its own idle clock would.
  await page.evaluate(() => fetch('/api/lock', { method: 'POST' }));
  await page
    .getByRole('group', { name: 'Lock after' })
    .getByRole('button', { name: '1 hour' })
    .click();
  await expect(page.getByRole('heading', { name: 'Locked' })).toBeVisible();
});

for (const theme of ['Dark', 'Light']) {
  test(`lock: covers the app, and unlocking returns to the same place (${theme})`, async ({
    page,
  }) => {
    await open(page, '/settings', theme);
    await page.getByRole('button', { name: 'Lock now' }).click();
    await expect(page.getByRole('heading', { name: 'Locked' })).toBeVisible();
    // The app underneath is inert: not clickable, not focusable, not read aloud.
    const app = page.locator('div[inert]');
    await expect(app).toHaveCount(1);
    await expect(app.getByRole('link', { name: /^Today/ })).toHaveCount(1);
    for (let i = 0; i < 8; i++) {
      await page.keyboard.press('Tab');
      expect(await page.evaluate(() => !!document.activeElement?.closest('[inert]'))).toBe(false);
    }
    await expect(page).toHaveScreenshot(`locked-${theme.toLowerCase()}.png`);
    expect(await axeFailures(page)).toEqual([]);

    await page.getByLabel('Passphrase').fill('nope');
    await page.getByRole('button', { name: 'Unlock' }).click();
    await expect(page.getByRole('alert')).toHaveText('That passphrase is not right.');

    await page.getByLabel('Passphrase').fill(GOOD);
    await page.getByRole('button', { name: 'Unlock' }).click();
    await expect(page.getByRole('heading', { name: 'Locked' })).toHaveCount(0);
    await expect(app).toHaveCount(0);
    await expect(page).toHaveURL(/\/settings$/);
    await expect(page.getByRole('heading', { name: 'Security and settings' })).toBeVisible();
  });
}

test('lock: signing out from the lock screen leaves the app', async ({ page }) => {
  await open(page, '/settings');
  await page.getByRole('button', { name: 'Lock now' }).click();
  // The settings screen underneath has a Sign out of its own; this is the lock screen's.
  await page
    .locator('section', { has: page.getByRole('heading', { name: 'Locked' }) })
    .getByRole('button', { name: 'Sign out' })
    .click();
  await expect(page.getByRole('heading', { name: 'Sign in' })).toBeVisible();
});

test('settings: idle lock can be retimed or switched off', async ({ page }) => {
  await open(page, '/settings');
  await expect(page.getByText('After 15 minutes without activity')).toBeVisible();
  await page
    .getByRole('group', { name: 'Lock after' })
    .getByRole('button', { name: '1 hour' })
    .click();
  await expect(page.getByText('After 1 hour without activity')).toBeVisible();
  await page.getByRole('switch', { name: 'Lock when idle' }).click();
  await expect(page.getByText('Munim stays open until you sign out')).toBeVisible();
  await expect(page.getByRole('group', { name: 'Lock after' })).toHaveCount(0);
});

test('settings: changing the passphrase checks the current one and the new one', async ({
  page,
}) => {
  await open(page, '/settings');
  const NEW = 'a brand new phrase';
  await expect(page.getByText('Safari on iPhone')).toBeVisible();
  await page.getByRole('button', { name: 'Change' }).click();
  await page.getByLabel('Current passphrase').fill('nope');
  await page.getByLabel('New passphrase', { exact: true }).fill(NEW);
  await page.getByLabel('Repeat new passphrase').fill(NEW);
  await page.getByRole('button', { name: 'Save passphrase' }).click();
  await expect(page.getByRole('alert')).toHaveText('The current passphrase is not right.');
  await expect(page).toHaveScreenshot('settings-forms-open-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  await page.getByLabel('Current passphrase').fill(GOOD);
  await page.getByLabel('Repeat new passphrase').fill('something else here');
  await page.getByRole('button', { name: 'Save passphrase' }).click();
  await expect(page.getByRole('alert')).toHaveText('The two entries do not match.');

  await page.getByLabel('New passphrase', { exact: true }).fill('short');
  await page.getByLabel('Repeat new passphrase').fill('short');
  await page.getByRole('button', { name: 'Save passphrase' }).click();
  await expect(page.getByRole('alert')).toHaveText('Use at least 12 characters.');

  await page.getByLabel('New passphrase', { exact: true }).fill(NEW);
  await page.getByLabel('Repeat new passphrase').fill(NEW);
  await page.getByRole('button', { name: 'Save passphrase' }).click();
  await expect(page.getByRole('status')).toHaveText(/Passphrase changed/);
  await expect(page.getByLabel('Current passphrase')).toHaveCount(0);
});

test('settings: revoking a device removes it; signing out leaves the app', async ({ page }) => {
  await open(page, '/settings');
  await expect(page.getByText('This device · Active now')).toBeVisible();
  await expect(page.getByText('2 hours ago')).toBeVisible();
  await page.getByRole('button', { name: 'Sign out Safari on iPhone' }).click();
  await expect(page.getByText('Safari on iPhone')).toHaveCount(0);
  await expect(page.getByText('Firefox on Linux')).toBeVisible();
  await page.getByRole('button', { name: 'Sign out', exact: true }).click();
  await expect(page.getByRole('heading', { name: 'Sign in' })).toBeVisible();
});

test('keyboard: g then a letter goes to a view, and typing in a field is left alone', async ({
  page,
}) => {
  await open(page, '/today');
  await page.keyboard.press('g');
  await page.keyboard.press('s');
  await expect(page).toHaveURL(/\/stream$/);
  await page.keyboard.press('g');
  await page.keyboard.press(',');
  await expect(page).toHaveURL(/\/settings$/);

  await page.keyboard.press('g');
  await page.keyboard.press('s');
  const search = page.getByLabel('Search the stream');
  await search.focus();
  await page.keyboard.type('gv');
  await expect(search).toHaveValue('gv');
  await expect(page).toHaveURL(/\/stream$/);
});

const threadHeading = (page: Page) =>
  page.getByRole('complementary', { name: 'Thread' }).getByRole('heading');

test('keyboard: j and k move through the stream, and s, l, a act on the selected item', async ({
  page,
}) => {
  await open(page, '/stream');
  await page.keyboard.press('j');
  await expect(threadHeading(page)).toHaveText(/^Shipped offline sync/);
  await page.keyboard.press('j');
  await expect(threadHeading(page)).toHaveText(/^Show HN/);
  await page.keyboard.press('k');
  await expect(threadHeading(page)).toHaveText(/^Shipped offline sync/);
  await page.keyboard.press('k');
  await page.keyboard.press('k'); // stops at the first row
  await expect(threadHeading(page)).toHaveText(/^What finally got you/);

  await page.keyboard.press('j');
  await page.keyboard.press('s');
  await expect(page.getByRole('link', { name: /^Saved/ })).toHaveText(/9$/);
  await page.keyboard.press('l');
  await expect(page.getByRole('link', { name: /^Read later/ })).toHaveText(/6$/);
  await page.keyboard.press('a');
  await expect(page.getByLabel('Ask about this thread')).toBeFocused();
});

test('keyboard: the last row scrolls into view, and "g s" does not also save', async ({ page }) => {
  await open(page, '/stream');
  for (let i = 0; i < 21; i++) await page.keyboard.press('j');
  await expect(threadHeading(page)).toHaveText(/^What a retry budget is/);
  await expect(rows(page).last()).toBeInViewport();

  await page.keyboard.press('g');
  await page.keyboard.press('s');
  await expect(page).toHaveURL(/\/stream$/);
  await expect(page.getByRole('link', { name: /^Saved/ })).toHaveText(/8$/);
});

test('keyboard: / focuses the ask bar; rss moves with j and k', async ({ page }) => {
  await open(page, '/rss');
  await page.getByRole('button', { name: /^Wire Notes/ }).click();
  await expect(page.getByRole('heading', { level: 2 })).toHaveText(
    'The case for boring sync protocols',
  );
  await page.keyboard.press('j');
  await expect(page.getByRole('heading', { level: 2 })).toHaveText('What a retry budget is');
  await page.keyboard.press('j'); // stops at the last article
  await page.keyboard.press('k');
  await expect(page.getByRole('heading', { level: 2 })).toHaveText(
    'The case for boring sync protocols',
  );
  await page.keyboard.press('/');
  await expect(page.getByRole('search').getByLabel('Search')).toBeFocused();
  await expect(page.getByRole('search').getByLabel('Search')).toHaveValue('');
});

test('keyboard: single-key shortcuts can be switched off; the commands shortcut still works', async ({
  page,
}) => {
  await open(page, '/settings');
  await page.getByRole('switch', { name: 'Single-key shortcuts' }).click();
  await page.keyboard.press('g');
  await page.keyboard.press('s');
  await expect(page).toHaveURL(/\/settings$/);
  await page.keyboard.press('?');
  await expect(page.getByRole('dialog')).toHaveCount(0);
  await page.keyboard.press('ControlOrMeta+k');
  await expect(page.getByRole('dialog', { name: 'Commands' })).toBeVisible();
});

test('keyboard: no shortcut acts behind a dialog or the lock screen', async ({ page }) => {
  await open(page, '/stream');
  await page.getByRole('button', { name: 'Preview video' }).first().click();
  await page.keyboard.press('j');
  await page.keyboard.press('ControlOrMeta+k');
  await expect(page.getByRole('dialog')).toHaveCount(1);
  await page.keyboard.press('Escape');
  await expect(threadHeading(page)).toHaveText(/^What finally got you/);

  await page.keyboard.press('g');
  await page.keyboard.press(',');
  await page.getByRole('button', { name: 'Lock now' }).click();
  await page.getByLabel('Passphrase').blur();
  await page.keyboard.press('g');
  await page.keyboard.press('s');
  await page.keyboard.press('ControlOrMeta+k');
  await expect(page).toHaveURL(/\/settings$/);
  await expect(page.getByRole('heading', { name: 'Locked' })).toBeVisible();
  await expect(page.getByRole('dialog')).toHaveCount(0);
});

test('shortcut list opens with ? and from settings, and closes with Escape', async ({ page }) => {
  await open(page, '/today');
  await page.keyboard.press('?');
  const help = page.getByRole('dialog', { name: 'Keyboard shortcuts' });
  await expect(help).toBeVisible();
  await expect(page).toHaveScreenshot('shortcuts-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  await page.keyboard.press('Escape');
  await expect(help).toBeHidden();

  await page.goto('/settings');
  await page.getByRole('button', { name: 'Show' }).click();
  await expect(help).toBeVisible();
  await help.getByRole('button', { name: 'Close' }).click();
  await expect(help).toBeHidden();
});

for (const theme of ['Dark', 'Light']) {
  test(`command palette: looks right and is accessible (${theme})`, async ({ page }) => {
    await open(page, '/today', theme);
    await page.keyboard.press('ControlOrMeta+k');
    await expect(page.getByRole('dialog', { name: 'Commands' })).toBeVisible();
    await expect(page.getByRole('combobox')).toBeFocused();
    await expect(page).toHaveScreenshot(`palette-${theme.toLowerCase()}.png`);
    expect(await axeFailures(page)).toEqual([]);
  });
}

test('command palette: filter, move with arrows, run with Enter, or ask what was typed', async ({
  page,
}) => {
  await open(page, '/today');
  await page.getByRole('button', { name: /^Commands/ }).click();
  const field = page.getByRole('combobox');
  const options = page.getByRole('option');

  await field.fill('saved');
  await expect(options).toHaveText(['Go to Savedg v', 'Search: saved', 'Ask: saved']);
  await field.press('Enter');
  await expect(page).toHaveURL(/\/saved$/);
  await expect(page.getByRole('dialog')).toHaveCount(0);

  await page.keyboard.press('ControlOrMeta+k');
  await field.fill('go to');
  await field.press('ArrowDown');
  await expect(options.nth(1)).toHaveAttribute('aria-selected', 'true');
  await field.press('ArrowUp');
  await field.press('ArrowUp'); // wraps to the last option
  await expect(options.last()).toHaveAttribute('aria-selected', 'true');
  await expect(options.last()).toHaveText('Ask: go to');

  // What was typed is searched for, which is free, before it is asked, which is not.
  await field.fill('What changed in sync this week?');
  await expect(options).toHaveText([
    'Search: What changed in sync this week?',
    'Ask: What changed in sync this week?',
  ]);
  await field.press('ArrowDown');
  await field.press('Enter');
  await expect(page).toHaveURL(/\/ask$/);
  await expect(
    page.getByRole('region', { name: 'Conversation' }).getByText('What changed in sync this week?'),
  ).toBeVisible();
});

test('command palette: actions change the theme, open the shortcut list, and lock', async ({
  page,
}) => {
  await open(page, '/today');
  const field = page.getByRole('combobox');
  await page.keyboard.press('ControlOrMeta+k');
  await field.fill('light theme');
  await field.press('Enter');
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'light');

  await page.keyboard.press('ControlOrMeta+k');
  await page.getByRole('option', { name: /^Keyboard shortcuts/ }).click();
  await expect(page.getByRole('dialog', { name: 'Keyboard shortcuts' })).toBeVisible();
  await page.keyboard.press('Escape');

  await page.keyboard.press('ControlOrMeta+k');
  await field.fill('lock');
  await field.press('Enter');
  await expect(page.getByRole('heading', { name: 'Locked' })).toBeVisible();
});

/** Selects the first occurrence of `text` on the page, as dragging over it would. */
async function selectText(page: Page, text: string) {
  // The text may still be on its way from the server.
  await expect(page.getByText(text).first()).toBeVisible();
  await page.evaluate((wanted) => {
    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
    while (walker.nextNode()) {
      const node = walker.currentNode;
      const at = node.textContent?.indexOf(wanted) ?? -1;
      if (at < 0) continue;
      const range = document.createRange();
      range.setStart(node, at);
      range.setEnd(node, at + wanted.length);
      const selection = getSelection();
      selection?.removeAllRanges();
      selection?.addRange(range);
      return;
    }
    throw new Error(`"${wanted}" is not on the page`);
  }, text);
}

test('highlights: selected comment text can be highlighted, is marked in place, and is listed', async ({
  page,
}) => {
  await open(page, '/stream');
  await selectText(page, 'Saving was the thing.');
  const button = page.getByRole('button', { name: 'Highlight', exact: true });
  await expect(button).toBeVisible();
  await expect(page).toHaveScreenshot('highlight-selection-dark.png');
  await button.click();
  await expect(button).toHaveCount(0);
  await expect(page.locator('mark', { hasText: 'Saving was the thing.' })).toBeVisible();
  await expect(page.getByRole('link', { name: /^Highlights/ })).toHaveText(/6$/);
  expect(await axeFailures(page)).toEqual([]);

  // Text that is already highlighted, or part of it, offers nothing and cannot be stored again.
  for (const again of ['Saving was the thing.', 'was the']) {
    await selectText(page, again);
    await expect(button).toHaveCount(0);
    await page.keyboard.press('h');
    await expect(page.getByRole('link', { name: /^Highlights/ })).toHaveText(/6$/);
  }
  // Text that runs from a highlight into plain text is a new, longer highlight.
  await page.evaluate(() => {
    const mark = document.querySelector('aside mark');
    const after = mark?.nextSibling;
    if (!mark?.firstChild || !after) throw new Error('expected a mark followed by text');
    const range = document.createRange();
    range.setStart(mark.firstChild, 0);
    range.setEnd(after, ' Once everything'.length);
    getSelection()?.removeAllRanges();
    getSelection()?.addRange(range);
  });
  await expect(button).toBeVisible();
  await button.click();
  await expect(page.locator('aside mark')).toHaveText('Saving was the thing. Once everything');
  await expect(page.getByRole('link', { name: /^Highlights/ })).toHaveText(/7$/);

  await page.getByRole('link', { name: /^Highlights/ }).click();
  const first = page
    .locator('section')
    .filter({ has: page.locator('mark', { hasText: 'Saving was the thing.' }) })
    .last();
  await expect(first).toContainText('What finally got you to move your feeds');
  await expect(first).toContainText('Today');
});

test('highlights: the h key works; text outside an article or comment cannot be highlighted', async ({
  page,
}) => {
  await open(page, '/rss');
  await page.getByRole('button', { name: /^Low Tech Notes/ }).click();
  await expect(page.getByText('I stopped polling every fifteen minutes')).toBeVisible();
  await selectText(page, 'I stopped polling every fifteen minutes');
  await page.keyboard.press('h');
  await expect(page.locator('mark', { hasText: 'I stopped polling' })).toBeVisible();
  await expect(page.getByRole('link', { name: /^Highlights/ })).toHaveText(/6$/);

  await selectText(page, 'A year of running my own feed reader');
  await expect(page.getByRole('button', { name: 'Highlight', exact: true })).toHaveCount(0);
});

test('highlights: a highlight can cross italic text, and is still there after a reload', async ({
  page,
}) => {
  await open(page, '/rss');
  await expect(page.getByText('nobody asked')).toBeVisible();
  // "question nobody asked: what" starts in plain text, crosses the italic words and ends in
  // plain text again.
  await page.evaluate(() => {
    const italic = [...document.querySelectorAll('article span')].find(
      (span) => span.textContent === 'nobody asked',
    );
    const before = italic?.previousSibling;
    const after = italic?.nextSibling;
    if (!before?.textContent || !after) throw new Error('expected text around the italic words');
    const range = document.createRange();
    range.setStart(before, before.textContent.indexOf('question'));
    range.setEnd(after, ': what'.length);
    getSelection()?.removeAllRanges();
    getSelection()?.addRange(range);
  });
  await page.keyboard.press('h');
  const marks = page.locator('article mark');
  await expect(marks).toHaveText(['question ', 'nobody asked', ': what']);
  await expect(page.getByRole('link', { name: /^Highlights/ })).toHaveText(/6$/);
  await page.reload();
  await showRead(page);
  await expect(marks).toHaveText(['question ', 'nobody asked', ': what']);
  expect(await axeFailures(page)).toEqual([]);
});

test('highlights: a stored quote is marked where it appears in the article', async ({ page }) => {
  await open(page, '/rss');
  await page.getByRole('button', { name: /^Plain Crypto/ }).click();
  await expect(
    page.locator('article mark', { hasText: 'recovery is where most schemes quietly give' }),
  ).toBeVisible();
});

test('highlights: notes can be added and edited, and a highlight removed, down to none', async ({
  page,
}) => {
  await open(page, '/highlights');
  await page.getByRole('button', { name: /^Add note: Chunking by reply tree/ }).click();
  await expect(page.getByRole('textbox', { name: 'Note' })).toBeFocused();
  await page.getByRole('textbox', { name: 'Note' }).fill('Try this on the digest.');
  await page.getByRole('button', { name: 'Save note' }).click();
  await expect(page.getByText('Try this on the digest.')).toBeVisible();

  await page.getByRole('button', { name: /^Edit note: Chunking by reply tree/ }).click();
  await expect(page.getByRole('textbox', { name: 'Note' })).toHaveValue('Try this on the digest.');
  await expect(page).toHaveScreenshot('highlights-editing-dark.png');
  await page.getByRole('button', { name: 'Cancel' }).click();
  await expect(page.getByText('Try this on the digest.')).toBeVisible();

  for (let left = 5; left > 0; left--) {
    await expect(page.getByRole('link', { name: /^Highlights/ })).toHaveText(
      new RegExp(`${String(left)}$`),
    );
    await page
      .getByRole('button', { name: /^Remove:/ })
      .first()
      .click();
  }
  await expect(page.getByText('No highlights yet.')).toBeVisible();
  await page.getByRole('link', { name: /^Today/ }).click();
  await expect(page.getByText('No highlights yet.')).toBeVisible();
});

test('highlights: they are searched, copied and taken away as Markdown', async ({
  page,
  context,
}) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write']);
  await open(page, '/highlights');
  const cards = page.locator('mark');
  await expect(cards).toHaveCount(5);
  await page.getByRole('button', { name: 'With a note' }).click();
  await expect(cards).toHaveCount(3);
  // Every word typed is looked for: in the words, the note, the title and the tags.
  const field = page.getByRole('searchbox', { name: 'Search highlights' });
  await field.fill('weekly sync');
  await expect(cards).toHaveText([/Incremental sync is fast/]);
  await page.getByRole('button', { name: /^Copy: Incremental/ }).click();
  await expect(page.getByRole('button', { name: /^Copied: Incremental/ })).toBeVisible();
  expect(await page.evaluate(() => navigator.clipboard.readText())).toMatch(/^Incremental sync/);

  const waiting = page.waitForEvent('download');
  await page.getByRole('button', { name: 'Download 1 as Markdown' }).click();
  const file = await waiting;
  expect(file.suggestedFilename()).toBe('munim-highlights.md');
  const written = await readFile(await file.path(), 'utf8');
  expect(written).toContain('# The case for boring sync protocols');
  expect(written).toContain('> Incremental sync is fast');
  expect(written).not.toContain('Chunking');

  await field.fill('cheese');
  await expect(page.getByText('No highlight has those words.')).toBeVisible();
  await expect(page.getByRole('button', { name: /as Markdown/ })).toHaveCount(0);
  expect(await axeFailures(page)).toEqual([]);
});

test('highlights: one pressed in the text opens its note, its tags, Copy and Remove', async ({
  page,
}) => {
  await open(page, '/rss');
  await page.getByRole('button', { name: /^Plain Crypto/ }).click();
  const mark = page.locator('article mark');
  const card = page.getByRole('dialog', { name: 'Highlight' });
  await mark.click();
  const note = card.getByRole('textbox', { name: 'Note' });
  await expect(note).toBeFocused();
  await expect(note).toHaveValue('Check this against our own recovery flow.');
  await expect(page).toHaveScreenshot('highlight-card-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  // Pressing elsewhere puts it away, unless a note is half written; Escape always does.
  await page.getByRole('heading', { level: 1 }).first().click({ force: true });
  await expect(card).toHaveCount(0);
  await mark.focus();
  await page.keyboard.press('Enter');
  await note.fill('Changed.');
  await page.getByRole('heading', { level: 1 }).first().click({ force: true });
  await expect(note).toHaveValue('Changed.');
  await page.keyboard.press('Escape');
  await expect(card).toHaveCount(0);
  await expect(mark).toBeFocused();

  await page.keyboard.press('Enter');
  await expect(note).toHaveValue('Check this against our own recovery flow.');
  await note.fill('Changed.');
  await card.getByRole('button', { name: 'Save note' }).click();
  await expect(card).toHaveCount(0);
  await mark.click();
  await expect(note).toHaveValue('Changed.');
  await card.getByRole('button', { name: 'Add tag to this highlight' }).click();
  await page.keyboard.type('crypto');
  await page.keyboard.press('Enter');
  await expect(card.getByRole('link', { name: 'crypto' })).toBeVisible();
  await card.getByRole('button', { name: 'Remove highlight' }).click();
  await expect(card).toHaveCount(0);
  await expect(mark).toHaveCount(0);
  await expect(page.getByRole('link', { name: /^Highlights/ })).toHaveText(/4$/);
});

test('highlights: marks and notes made with a Pencil are shown, opened and listed', async ({
  page,
}) => {
  const server = await open(page, '/stream');
  const item = FAKE_ITEMS.find(({ title }) => title.startsWith('Designing a calendar'));
  server.hasPencilMarks(item?.id ?? 0);
  await page.goto(`/stream?item=${String(item?.id)}`);
  const thread = page.getByRole('complementary', { name: 'Thread' });
  const card = page.getByRole('dialog', { name: 'Highlight' });
  // A sign after the words says there is a note. The text itself is as it was.
  const sign = thread.getByRole('button', { name: 'Open the handwritten note' });
  await sign.scrollIntoViewIfNeeded();
  await expect(thread.getByText('A calendar is a list with opinions about time.')).toBeVisible();
  await expect(thread.locator('svg path[d^="M"]').first()).toBeAttached();
  await expect(page).toHaveScreenshot('pencil-pane-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  // Its handwriting is shown above the words read from it, which can be put right.
  await sign.click();
  await expect(card.getByRole('img', { name: 'Put this on the wall' })).toBeVisible();
  const note = card.getByRole('textbox', { name: 'Note' });
  await expect(note).toHaveValue('Put this on the wall');
  await expect(page).toHaveScreenshot('pencil-card-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  await note.fill('Put this on a wall');
  await page.keyboard.press('Enter');
  await expect(card).toHaveCount(0);

  // Words with a line under them and no note are pressed themselves; so is the sign on a drawing.
  await thread.locator('mark', { hasText: 'The next thing' }).click();
  await expect(note).toHaveValue('');
  await page.keyboard.press('Escape');
  await thread.getByRole('button', { name: 'Open the typed note' }).click();
  await expect(note).toHaveValue('Too much here');
  await page.keyboard.press('Escape');

  // Expanded, the notes stand in a margin, in place of the signs.
  await thread.getByRole('button', { name: 'Expand' }).click();
  const notes = page.getByRole('group', { name: 'Notes' });
  await expect(notes.getByRole('button')).toHaveCount(3);
  await expect(sign).toBeHidden();
  await notes.getByRole('button', { name: /Try a week/ }).scrollIntoViewIfNeeded();
  await expect(page).toHaveScreenshot('pencil-margin-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  await notes.getByRole('button', { name: /Try a week/ }).click();
  await expect(card.getByText('Written down from your voice.')).toBeVisible();
  await page.keyboard.press('Escape');

  // The digest has its line and its sign; words in it can be highlighted as an item's can.
  await page.getByRole('link', { name: /^Digest/ }).click();
  await expect(page.locator('mark', { hasText: 'The busiest discussion' })).toBeVisible();
  await expect(page.getByRole('button', { name: 'Open the typed note' })).toBeVisible();
  await selectText(page, 'your feeds published long pieces');
  await page.getByRole('button', { name: 'Highlight', exact: true }).click();
  await expect(page.locator('mark', { hasText: 'published long pieces' })).toBeVisible();

  // All of them are listed as they were marked, and by how their notes were made.
  await page.getByRole('link', { name: /^Highlights/ }).click();
  await expect(page.getByText('Put this on a wall')).toHaveCount(0);
  await expect(page.getByRole('img', { name: 'Put this on a wall' })).toBeVisible();
  await expect(page).toHaveScreenshot('pencil-highlights-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  await page.getByRole('button', { name: 'Spoken' }).click();
  await expect(page.getByText('Try a week with only the list.')).toBeVisible();
  await expect(page.getByText('The next thing, with a countdown')).toHaveCount(0);
});

test('later: a page is saved by its address, from the field or the palette; one that is not a page says so', async ({
  page,
}) => {
  await open(page, '/later');
  const field = page.getByLabel('Page address');
  await field.fill('https://example.com/paper.pdf');
  await page.getByRole('button', { name: 'Save page' }).click();
  await expect(page.getByRole('alert')).toContainText('That address is not a web page.');
  await expect(page.getByRole('alert')).toContainText('https://example.com/paper.pdf');
  await expect(page).toHaveScreenshot('later-page-problem-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  await field.fill('https://example.com/a-page');
  await expect(page.getByRole('alert')).toBeHidden();
  await field.press('Enter');
  const row = page.getByRole('row', { name: /A saved example page/ });
  await expect(row).toContainText('example.com');
  await expect(row.getByTitle('Web pages')).toBeVisible();
  await expect(field).toHaveValue('');
  await expect(page.getByRole('link', { name: /^Read later/ })).toHaveText(/6$/);
  await unfold(page, 'Sources');
  await expect(page.getByRole('link', { name: /^Web pages/ })).toHaveText(/1$/);

  await page.getByRole('link', { name: /^Stream/ }).click();
  await page.keyboard.press('ControlOrMeta+k');
  await page.getByRole('combobox').fill('https://blog.example/post');
  await page.getByRole('option', { name: 'Save page: https://blog.example/post' }).click();
  await expect(page).toHaveURL(/\/later$/);
  await expect(page.getByRole('row', { name: /blog\.example/ })).toBeVisible();
});

test('stream: a saved page is removed at once, and Undo brings it back', async ({ page }) => {
  await open(page, '/later');
  await page.getByLabel('Page address').fill('https://example.com/a-page');
  await page.getByLabel('Page address').press('Enter');
  await expect(page.getByRole('row', { name: /A saved example page/ })).toBeVisible();

  await unfold(page, 'Sources');
  await page.getByRole('link', { name: /^Web pages/ }).click();
  await expect(page).toHaveURL(/\/stream\/web/);
  await showRead(page);
  const saved = page.getByRole('row', { name: /A saved example page/ });
  const notice = page.getByRole('status').filter({ hasText: 'Page removed' });
  // It goes at once, nothing is asked, and for ten seconds Undo is offered.
  await page.getByRole('button', { name: 'Remove', exact: true }).click();
  await expect(saved).toHaveCount(0);
  await expect(notice).toBeVisible();
  await expect(page).toHaveScreenshot('stream-remove-page-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  await notice.getByRole('button', { name: 'Undo' }).click();
  await expect(saved).toBeVisible();
  await expect(notice).toHaveCount(0);
  // Nothing was asked of the server: it is still counted.
  await expect(page.getByRole('link', { name: /^Web pages/ })).toHaveText(/1$/);

  // Left alone for ten seconds, it is removed for real.
  await page.getByRole('button', { name: 'Remove', exact: true }).click();
  await page.clock.runFor(11_000);
  await expect(notice).toHaveCount(0);
  await expect(page.getByRole('link', { name: /^Web pages/ })).toHaveText(/0$/);
  await expect(page.getByText('No pages saved yet.')).toBeVisible();
  await expect(page.getByRole('link', { name: /^Read later/ })).toHaveText(/5$/);
  // No other item offers it.
  await page.getByRole('link', { name: /^Stream/ }).click();
  await expect(page).toHaveURL(/\/stream/);
  await showRead(page);
  await expect(page.getByRole('button', { name: 'Remove', exact: true })).toHaveCount(0);
});

test('connections: newsletters show their address and senders; one is blocked, one unsubscribed from', async ({
  page,
}) => {
  await open(page, '/connections');
  const row = page.getByRole('row', { name: /Newsletters/ });
  await expect(row).toContainText('read@news.example.com');
  await expect(row).toContainText('Connected');
  await page.getByRole('button', { name: 'Manage newsletters' }).click();
  const panel = page.getByRole('region', { name: 'Newsletters' });
  await expect(panel.getByRole('row', { name: /Deals Daily/ })).toContainText('blocked');
  await expect(page).toHaveScreenshot('connections-newsletters-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  await panel.getByRole('button', { name: 'Block Plain Crypto Letters' }).click();
  await expect(panel.getByRole('row', { name: /Plain Crypto Letters/ })).toContainText('blocked');
  await panel.getByRole('button', { name: 'Unblock Plain Crypto Letters' }).click();
  await expect(panel.getByRole('row', { name: /Plain Crypto Letters/ })).not.toContainText(
    'blocked',
  );

  // Only a sender that offers the one-click unsubscribe has the button.
  await expect(panel.getByRole('button', { name: /^Unsubscribe from/ })).toHaveCount(1);
  await panel.getByRole('button', { name: 'Unsubscribe from Low Tech Weekly' }).click();
  const dialog = page.getByRole('dialog', { name: 'Unsubscribe' });
  await expect(dialog).toContainText('Unsubscribe from Low Tech Weekly?');
  await expect(page).toHaveScreenshot('connections-unsubscribe-dark.png');
  await dialog.getByRole('button', { name: 'Unsubscribe', exact: true }).click();
  await expect(dialog).toBeHidden();
  await expect(panel.getByRole('row', { name: /Low Tech Weekly/ })).toContainText('unsubscribed');
  await expect(panel.getByRole('button', { name: /^Unsubscribe from/ })).toHaveCount(0);
});

test('stream: a reply is folded with those under it, stays folded after a reload, and unfolds', async ({
  page,
}) => {
  await open(page, '/stream');
  const thread = page.getByRole('complementary', { name: 'Thread' });
  await expect(thread.getByText('tin_orchard')).toBeVisible();
  await thread.getByRole('button', { name: 'Fold reply by marrow_fern' }).click();
  // Its own words and the reply under it are gone; the next top-level reply is not.
  await expect(thread.getByText('tin_orchard')).toHaveCount(0);
  await expect(thread.getByText('Saving was the thing.', { exact: false })).toHaveCount(0);
  await expect(thread.getByText('2 hidden')).toBeVisible();
  await expect(thread.getByText('quietpacket')).toBeVisible();
  await expect(page).toHaveScreenshot('stream-folded-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  await page.reload();
  await expect(thread.getByText('2 hidden')).toBeVisible();
  const unfold = thread.getByRole('button', { name: 'Unfold reply by marrow_fern' });
  await expect(unfold).toHaveAttribute('aria-expanded', 'false');
  await unfold.click();
  await expect(thread.getByText('tin_orchard')).toBeVisible();
  await expect(thread.getByText('hidden')).toHaveCount(0);

  // The line with the name folds too, for the pointer.
  await thread.getByText('marrow_fern').first().click();
  await expect(thread.getByRole('button', { name: 'Unfold reply by marrow_fern' })).toBeVisible();
});

test('reading pane: it expands to fill the area, its edge can be dragged, and both are kept', async ({
  page,
}) => {
  await open(page, '/stream');
  const thread = page.getByRole('complementary', { name: 'Thread' });
  const list = page.getByRole('table', { name: 'Stream' });
  const width = async () => (await thread.boundingBox())?.width ?? 0;
  const narrow = await width();

  // The edge follows the pointer, and arrow keys move it too.
  const edge = thread.getByRole('separator', { name: 'Width of the reading pane' });
  const box = await edge.boundingBox();
  if (!box) throw new Error('no edge');
  await page.mouse.move(box.x + 4, box.y + 200);
  await page.mouse.down();
  await page.mouse.move(box.x - 196, box.y + 200, { steps: 4 });
  await page.mouse.up();
  const dragged = await width();
  expect(dragged - narrow).toBeGreaterThan(190);
  await edge.press('ArrowRight');
  await expect.poll(width).toBe(dragged - 24);
  await expect(page).toHaveScreenshot('stream-pane-wide-dark.png');

  await thread.getByRole('button', { name: 'Expand' }).click();
  await expect(list).toBeHidden();
  // With the list put away, the thread is the page's main part.
  await expect(
    page.getByRole('main', { name: 'Thread' }).getByRole('button', { name: 'Show list' }),
  ).toHaveAttribute('aria-pressed', 'true');
  await expect(page).toHaveScreenshot('stream-pane-filled-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  // Kept in this browser: still filled after a reload, and the width is there under it.
  await page.reload();
  await expect(list).toBeHidden();
  await page.keyboard.press('f');
  await expect(list).toBeVisible();
  // Asked until it is so: the pane is drawn again as the list comes back.
  await expect.poll(width).toBe(dragged - 24);
  // A double click on the edge puts the screen's own split back.
  await edge.dblclick();
  await expect.poll(width).toBeCloseTo(narrow, 0);
});

test('reading pane: the RSS article and the Ask conversation expand too, each on its own', async ({
  page,
}) => {
  await open(page, '/rss');
  await page.getByRole('button', { name: 'Expand' }).click();
  // The lists are put away; the page still says which screen it is.
  await expect(page.getByRole('button', { name: /^Low Tech Notes/ })).toBeHidden();
  await expect(page.getByRole('heading', { level: 1, name: 'RSS' })).toHaveCount(1);
  await expect(page).toHaveScreenshot('rss-pane-filled-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  // Ask was not expanded with it.
  await page.getByRole('link', { name: 'Ask', exact: true }).click();
  await expect(page.getByRole('table', { name: 'Conversations' })).toBeVisible();
  await page.keyboard.press('f');
  await expect(page.getByRole('table', { name: 'Conversations' })).toBeHidden();
  await expect(page.getByRole('button', { name: 'Show list' })).toBeVisible();
  expect(await axeFailures(page)).toEqual([]);
  await expect(page).toHaveScreenshot('ask-pane-filled-dark.png');
});

test('ai tools: the AI box is hidden until its button is pressed, and the choice is kept', async ({
  page,
}) => {
  await open(page, '/stream');
  const thread = page.getByRole('complementary', { name: 'Thread' });
  const button = thread.getByRole('button', { name: 'AI tools' });
  await expect(button).toHaveAttribute('aria-pressed', 'false');
  await expect(page.getByLabel('Ask about this thread')).toHaveCount(0);

  await button.click();
  await expect(page.getByLabel('Ask about this thread')).toBeVisible();
  await expect(button).toHaveAttribute('aria-pressed', 'true');
  await expect(page).toHaveScreenshot('stream-ai-tools-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  // Kept on the server: there after a reload, and on the RSS screen too.
  await page.reload();
  await showRead(page);
  await expect(page.getByLabel('Ask about this thread')).toBeVisible();
  await unfold(page, 'Sources');
  await page.getByRole('link', { name: /^RSS/ }).click();
  await expect(page).toHaveURL(/\/rss/);
  await showRead(page);
  await expect(page.getByLabel('Ask about this article')).toBeVisible();
  await page.getByRole('button', { name: 'AI tools' }).click();
  await expect(page.getByLabel('Ask about this article')).toHaveCount(0);

  // The a key brings it back, with the cursor in its field.
  await page.keyboard.press('a');
  await expect(page.getByLabel('Ask about this article')).toBeFocused();
});

for (const [theme, square] of [
  ['Dark', '1px'],
  ['Light', '0px'],
] as const) {
  test(`icons: one too dark to see has a light square behind it, ${theme}`, async ({ page }) => {
    await open(page, '/today', theme);
    await page.route('**/api/feeds/*/icon', (route) =>
      route.fulfill({
        contentType: 'image/svg+xml',
        body: '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><path d="M5 2h6v12H5z"/></svg>',
      }),
    );
    await page.goto('/stream');
    await showRead(page);
    const lost = page.locator('img[data-dark-icon]').first();
    await expect(lost).toBeVisible();
    const padding = await lost.evaluate((el) => getComputedStyle(el).padding);
    expect(padding).toBe(square);
    // An icon that can be seen is left as it is.
    await expect(page.locator('img[src="/api/sources/HN/icon"]').first()).not.toHaveAttribute(
      'data-dark-icon',
    );
  });
}

test('worth reading: a linked page and the comments are each asked about where they are', async ({
  page,
}) => {
  const sent: unknown[] = [];
  page.on('request', (request) => {
    if (request.method() === 'POST' && request.url().endsWith('/worth')) {
      sent.push(request.postDataJSON());
    }
  });
  const server = await open(page, '/stream');
  const post = FAKE_ITEMS.find((item) => item.source === 'HN');
  const id = post?.id ?? 0;
  server.hasLinkedPage(id);
  await page.goto(`/stream?item=${String(id)}`);
  await showRead(page);
  const pane = page.getByRole('complementary', { name: 'Thread' });
  const linked = pane.getByRole('region', { name: /^Linked page/ });
  await linked.getByRole('button', { name: 'Is it worth reading?' }).click();
  await expect(linked.getByRole('region', { name: 'Is it worth reading' })).toBeVisible();
  // The comments are asked about above them, and no longer among the AI tools.
  const comments = pane.getByRole('button', { name: 'Are the comments worth reading?' });
  await expect(comments).toBeVisible();
  await pane.getByRole('button', { name: 'AI tools' }).click();
  await expect(pane.getByRole('button', { name: 'Is it worth reading?' })).toHaveCount(0);
  await comments.click();
  await expect(pane.getByRole('region', { name: 'Are the comments worth reading' })).toBeVisible();
  expect(sent).toEqual([{ url: 'https://lowtech.example/a-year' }, { item_id: id }]);
  expect(await axeFailures(page)).toEqual([]);
});

test('worth reading: nothing is sent until it is asked, and the answer marks the text', async ({
  page,
}) => {
  const id = FAKE_ITEMS[0]?.id ?? 0;
  const sent: string[] = [];
  page.on('request', (request) => {
    if (request.method() === 'POST' && request.url().endsWith('/worth')) sent.push(request.url());
  });
  const server = await open(page, '/stream');
  server.hasChapters(id);
  server.isStillReading(true);
  await page.goto(`/stream?item=${String(id)}`);
  await showRead(page);
  const thread = page.getByRole('complementary', { name: 'Thread' });
  const card = thread.getByRole('region', { name: 'Are the comments worth reading' });
  await expect(card).toHaveCount(0);
  expect(sent).toEqual([]);

  // Asked, it can be stopped, and is then as if it had never been asked.
  const ask = thread.getByRole('button', { name: 'Are the comments worth reading?' });
  await expect(ask).toHaveAttribute(
    'title',
    /1,640 words, about 2,200 tokens, and only when pressed/,
  );
  await ask.click();
  await expect(card.getByText('Reading 1,640 words…')).toBeVisible();
  await expect(page).toHaveScreenshot('worth-reading-dark.png');
  await card.getByRole('button', { name: 'Stop' }).click();
  await expect(card).toHaveCount(0);
  await ask.click();
  server.isStillReading(false);
  await expect(card.getByText('Skim it', { exact: true })).toBeVisible();
  expect(sent).toHaveLength(2);

  const marks = thread.locator('[data-judged]');
  await expect(marks).toHaveCount(4);
  await expect(page).toHaveScreenshot('worth-done-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  // The first good part is brought into view with its reason.
  const why = thread.locator('[data-why]');
  await card.getByRole('button', { name: 'Go to the first good part' }).click();
  await expect(marks.first()).toBeFocused();
  // Pointed at, a passage's line says why it was marked, under its words, which stay as they were.
  const low = thread.getByRole('button', { name: 'Low quality: A sweeping claim' });
  const text = thread.locator('[data-unit="3"]');
  const words = await text.innerText();
  await low.hover();
  await expect(why).toHaveText('AILow qualityA sweeping claim with nothing behind it.');
  expect(await text.innerText()).toBe(words);
  await expect(page).toHaveScreenshot('worth-reason-dark.png');
  // A press holds it open; another puts it away.
  await low.click();
  await page.mouse.move(0, 0);
  await expect(why).toBeVisible();
  await low.click();
  await page.mouse.move(0, 0);
  await expect(why).toHaveCount(0);
  // The marks can be put away and brought back.
  await card.getByRole('switch', { name: 'Marks' }).click();
  await expect(marks).toHaveCount(0);
  await card.getByRole('switch', { name: 'Marks' }).click();
  await expect(marks).toHaveCount(4);

  // Kept: opened again it is there, and nothing more is sent. In light too.
  await page.addInitScript(() => {
    localStorage.setItem('munim.theme', JSON.stringify({ theme: 'Light' }));
  });
  await page.reload();
  await expect(card.getByText('Skim it', { exact: true })).toBeVisible();
  await expect(page).toHaveScreenshot('worth-done-light.png');
  expect(await axeFailures(page)).toEqual([]);
  expect(sent).toHaveLength(2);
});

test('worth reading: asked of a page in its preview', async ({ page }) => {
  await open(page, '/rss');
  await page.getByRole('link', { name: 'An earlier note' }).click();
  await page.getByRole('menuitem', { name: 'Preview' }).click();
  const preview = page.getByRole('dialog', { name: 'Preview' });
  await preview.getByRole('button', { name: 'Is it worth reading?' }).click();
  await expect(preview.getByText('Skim it', { exact: true })).toBeVisible();
  await expect(preview.locator('[data-judged=good]')).toHaveCount(1);
  await expect(page).toHaveScreenshot('worth-preview-dark.png');
  expect(await axeFailures(page)).toEqual([]);
});

test('fact check: selected words are checked once when asked, and the answer is kept', async ({
  page,
}) => {
  const id = FAKE_ITEMS[0]?.id ?? 0;
  const sent: string[] = [];
  page.on('request', (request) => {
    if (request.method() === 'POST' && request.url().endsWith('/facts'))
      sent.push(request.postData() ?? '');
  });
  const server = await open(page, '/stream');
  server.hasChapters(id);
  server.isStillReading(true);
  await page.goto(`/stream?item=${String(id)}`);
  await showRead(page);
  const thread = page.getByRole('complementary', { name: 'Thread' });
  const unit = thread.locator('[data-unit="0"]').first();
  await unit.selectText();
  const press = page.getByRole('button', { name: 'Fact check', exact: true });
  await expect(press).toBeVisible();
  await expect(page).toHaveScreenshot('fact-select-dark.png');
  expect(sent).toEqual([]);
  await press.click();

  // While it searches, the pages found so far are shown.
  const card = thread.getByRole('region', { name: 'Fact check' });
  await expect(card.getByText('Searching the web…')).toBeVisible();
  await expect(card.getByRole('link', { name: 'The year’s own records' })).toBeVisible();
  await expect(card.getByText('records.example')).toBeVisible();
  await expect(page).toHaveScreenshot('fact-searching-dark.png');
  await card.getByRole('button', { name: 'Stop' }).click();
  await expect(card).toHaveCount(0);
  await expect(thread.getByRole('button', { name: /^Fact check:/ })).toHaveCount(0);

  await unit.selectText();
  await press.click();
  server.isStillReading(false);
  await expect(card.getByText('Partly right')).toBeVisible();
  await expect(card.getByRole('link')).toHaveCount(2);
  await expect(page).toHaveScreenshot('fact-done-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  // Escape puts away the answer, not the item; its sign opens it again, and nothing is sent.
  await page.keyboard.press('Escape');
  await expect(card).toHaveCount(0);
  await expect(unit).toBeVisible();
  await page.addInitScript(() => {
    localStorage.setItem('munim.theme', JSON.stringify({ theme: 'Light' }));
  });
  await page.reload();
  await thread.getByRole('button', { name: 'Fact check: Partly right' }).click();
  await expect(card.getByText('Partly right')).toBeVisible();
  await expect(page).toHaveScreenshot('fact-done-light.png');
  expect(await axeFailures(page)).toEqual([]);
  expect(sent).toHaveLength(2);
});

test('worth reading: what was said shows as a small picture in every list', async ({ page }) => {
  const SAID = ['Read it all', 'Skim it', 'Skip it', 'Read the replies'];
  const server = await open(page, '/stream');
  // Every item there is: a feed's own articles are not in FAKE_ITEMS.
  server.hasVerdicts(
    Object.fromEntries(Array.from({ length: 200 }, (_, id) => [id, SAID[id % SAID.length] ?? ''])),
  );
  await page.reload();
  await showRead(page);
  const rows = page.getByRole('table').first();
  for (const said of SAID)
    await expect(rows.getByRole('img', { name: said }).first()).toBeVisible();
  await expect(page).toHaveScreenshot('verdicts-stream-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  await page.goto('/later');
  await expect(page.getByRole('img', { name: /it all|Skim|Skip|replies/ }).first()).toBeVisible();
  await expect(page).toHaveScreenshot('verdicts-later-dark.png');
  for (const path of ['/saved', '/rss']) {
    await page.goto(path);
    if (path === '/rss') await page.getByRole('button', { name: 'Unread' }).click();
    // In a feed's list it is in the row's button, whose name says it.
    await expect(page.locator('svg[aria-label*=" "]:has(title)').first()).toBeVisible();
  }
});

test('a selection over several paragraphs is one highlight, and one fact check', async ({
  page,
}) => {
  const id = FAKE_ITEMS[0]?.id ?? 0;
  const sent: { end_unit?: number; quote?: string }[] = [];
  page.on('request', (request) => {
    if (request.method() === 'POST' && /\/(facts|highlights)$/.test(request.url()))
      sent.push(request.postDataJSON() as (typeof sent)[number]);
  });
  const server = await open(page, '/stream');
  server.hasChapters(id);
  await page.goto(`/stream?item=${String(id)}`);
  const thread = page.getByRole('complementary', { name: 'Thread' });
  const select = () =>
    thread.evaluate((el) => {
      const [from, to] = [0, 2].map((n) => el.querySelector(`[data-unit="${String(n)}"]`));
      const range = document.createRange();
      const [first, last] = [from, to].map((unit) =>
        document.createTreeWalker(unit ?? el, NodeFilter.SHOW_TEXT).nextNode(),
      );
      if (first && last) {
        range.setStart(first, 2);
        range.setEnd(last, 9);
      }
      document.getSelection()?.removeAllRanges();
      document.getSelection()?.addRange(range);
    });
  await expect(thread.locator('[data-unit="2"]')).toBeVisible();
  await select();
  await page.getByRole('button', { name: 'Highlight', exact: true }).click();
  await expect(thread.locator('[data-unit] mark')).toHaveCount(3);
  expect(sent[0]).toMatchObject({ unit: 0, start: 2, end_unit: 2, end: 9 });
  expect(sent[0]?.quote?.split('\n')).toHaveLength(3);
  await expect(page).toHaveScreenshot('highlight-over-paragraphs-dark.png');
  // Pressed anywhere, it is the one highlight.
  await thread.locator('[data-unit="1"] mark').click();
  const card = page.getByRole('dialog', { name: 'Highlight' });
  await card.getByRole('button', { name: 'Remove highlight' }).click();
  await expect(thread.locator('[data-unit] mark')).toHaveCount(0);

  await select();
  await page.getByRole('button', { name: 'Fact check', exact: true }).click();
  await expect(thread.getByText('Partly right')).toHaveCount(1);
  await expect(thread.getByRole('button', { name: /^Fact check:/ })).toHaveCount(1);
  expect(sent[1]).toMatchObject({ unit: 0, end_unit: 2 });
});

test('fact check: with no model it says so, and a post from X cannot be checked', async ({
  page,
}) => {
  const server = await open(page, '/stream');
  server.hasNoModel('fact');
  await showRead(page);
  const thread = page.getByRole('complementary', { name: 'Thread' });
  const press = page.getByRole('button', { name: 'Fact check', exact: true });
  await thread.locator('[data-unit]').first().selectText();
  await press.click();
  await expect(thread.getByText('Choose one for Fact check under AI.')).toBeVisible();
  await expect(thread.getByRole('link', { name: 'Open AI settings' })).toBeVisible();
  const post = FAKE_ITEMS.find((item) => item.source === 'X')?.id ?? 0;
  await page.goto(`/stream?item=${String(post)}`);
  await thread.locator('[data-unit]').first().selectText();
  await expect(page.getByRole('button', { name: 'Highlight', exact: true })).toBeVisible();
  await expect(press).toHaveCount(0);
});

test('text settings: the font, size, spacing and width of an open item are the owner’s, and are kept', async ({
  page,
}) => {
  await open(page, '/stream');
  const thread = page.getByRole('complementary', { name: 'Thread' });
  const button = thread.getByRole('button', { name: 'Text', exact: true });
  const card = thread.getByRole('region', { name: 'Text' });
  const reply = thread.locator('[data-highlight-reply="0"] p').first();
  const look = (of: Locator) =>
    of.evaluate((el) => {
      const style = getComputedStyle(el);
      return [style.fontFamily.split(',')[0], style.fontSize, style.lineHeight].join(' ');
    });

  // Closed until asked for, and the text is as designed until something is chosen.
  await expect(card).toHaveCount(0);
  expect(await look(reply)).toBe('"IBM Plex Sans" 13.5px 19.575px');
  await button.click();
  await expect(card.getByRole('button', { name: 'Sans' })).toHaveAttribute('aria-pressed', 'true');

  // A font's name is written in that font, and a size's at that size.
  expect(await look(card.getByRole('button', { name: 'Serif' }))).toContain('"IBM Plex Serif"');
  expect(await look(card.getByRole('button', { name: 'Largest' }))).toContain(' 16px ');

  // Each choice is seen at once in the text under the card: here, in a reply.
  await card.getByRole('button', { name: 'Serif' }).click();
  await card.getByRole('button', { name: 'Larger' }).click();
  await card.getByRole('button', { name: 'Loose' }).click();
  await card.getByRole('button', { name: 'Wide' }).click();
  expect(await look(reply)).toBe('"IBM Plex Serif" 16.2px 26.73px');
  // Who wrote the reply, and the item's title, are not the item's text: they stay as they were.
  expect(await look(thread.getByRole('heading', { level: 2 }))).toContain('"IBM Plex Sans" 17px');
  await expect(page).toHaveScreenshot('stream-text-settings-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  // Kept in this browser, with the theme.
  const kept = await page.evaluate(
    () => JSON.parse(localStorage.getItem('munim.theme') ?? '{}') as Record<string, string>,
  );
  expect(kept).toMatchObject({ face: 'Serif', size: 'Larger', spacing: 'Loose', width: 'Wide' });

  // An article follows them too, with its lines as long as was chosen; the card is closed again.
  await button.click();
  await expect(card).toHaveCount(0);
  await unfold(page, 'Sources');
  await page.getByRole('link', { name: /^RSS/ }).click();
  await expect(page).toHaveURL(/\/rss/);
  await showRead(page);
  const line = page.getByRole('main').locator('p[data-unit]').first();
  expect(await look(line)).toBe('"IBM Plex Serif" 18px 33.3px');
  // 76 characters of its own size, where the design has 60.
  expect(await line.evaluate((el) => getComputedStyle(el).maxWidth)).toBe('820.8px');
});

test('text settings: the card in the light theme', async ({ page }) => {
  await open(page, '/stream', 'Light');
  const thread = page.getByRole('complementary', { name: 'Thread' });
  await thread.getByRole('button', { name: 'Text', exact: true }).click();
  await thread.getByRole('region', { name: 'Text' }).getByRole('button', { name: 'Serif' }).click();
  await expect(page).toHaveScreenshot('stream-text-settings-light.png');
  expect(await axeFailures(page)).toEqual([]);
});

test('opening: an item is opened from Saved, Read later, Today and its highlight', async ({
  page,
}) => {
  await open(page, '/saved');
  const saved = page.getByRole('table', { name: 'Saved' }).getByRole('link').first();
  const title = await saved.innerText();
  await saved.click();
  await expect(page).toHaveURL(/\/stream\?item=\d+$/);
  await expect(
    page.getByRole('complementary', { name: 'Thread' }).getByRole('heading', { level: 2 }),
  ).toHaveText(title);

  await page.getByRole('link', { name: /^Read later/ }).click();
  await page.getByRole('table', { name: 'Read later' }).getByRole('link').first().click();
  await expect(page).toHaveURL(/\/stream\?item=\d+$/);

  // On Today, a queued item and a recent highlight are links too; the highlight opens its
  // item at the words highlighted.
  await page.getByRole('link', { name: 'Today' }).click();
  await expect(page.getByText('Replies to you')).toHaveCount(0);
  const queued = page
    .getByRole('main')
    .getByRole('link', { name: /Backups: what is your restore/ });
  await expect(queued.first()).toHaveAttribute('href', /^\/stream\?item=\d+$/);
  await page.getByRole('link', { name: 'Highlights' }).first().click();
  const from = page.getByRole('main').getByRole('link').first();
  await expect(from).toHaveAttribute('href', /^\/stream\?item=\d+&quote=/);
});

test('today: a new install says where things come from', async ({ page }) => {
  await fakeServer(page);
  await page.clock.setFixedTime(NOW);
  // Nothing has come in, from anywhere.
  await page.route('**/api/items*', (route) =>
    route.fulfill({ status: 200, contentType: 'application/json', body: '[]' }),
  );
  await page.route('**/api/counts', (route) =>
    route.fulfill({
      json: {
        stream: 0,
        later: 0,
        saved: 0,
        highlights: 0,
        watches: 0,
        sources: {},
        fresh: {},
        problems: 0,
      },
    }),
  );
  await page.goto('/today');
  const start = page.getByText('Nothing here yet. Switch on a source under');
  await expect(start.getByRole('link', { name: 'Connections' })).toHaveAttribute(
    'href',
    '/connections',
  );
  await expect(start.getByRole('link', { name: 'RSS' })).toHaveAttribute('href', '/rss');
});

test('stream: moving to the next item asks only for what is not already known', async ({
  page,
}) => {
  await open(page, '/stream');
  await expect(page.getByRole('complementary', { name: 'Thread' })).toBeVisible();
  const asked: string[] = [];
  page.on('request', (request) => {
    const url = new URL(request.url());
    if (url.pathname.startsWith('/api/')) asked.push(`${request.method()} ${url.pathname}`);
  });
  await page.keyboard.press('j');
  await expect(page.getByRole('link', { name: /^Stream/ })).toBeVisible();
  await expect.poll(() => asked.filter((call) => call === 'GET /api/counts').length).toBe(1);
  // The item opened, the mark that it was read, and the counts. Not the whole list again, nor
  // the feeds, nor the item a second time.
  expect(asked.filter((call) => call.startsWith('PATCH /api/items/'))).toHaveLength(1);
  expect(asked.filter((call) => /^GET \/api\/items\/\d+$/.test(call))).toHaveLength(1);
  expect(asked).not.toContain('GET /api/items');
  expect(asked).not.toContain('GET /api/feeds');
});

test('activity: each run is a line; problems, X and calls to a model can be shown alone', async ({
  page,
}) => {
  const server = await open(page, '/activity');
  await expect(page.getByRole('heading', { name: 'Activity' })).toBeVisible();
  const log = page.getByRole('table', { name: 'Activity' });
  // One line for a run however many feeds it checked, with each failing feed by its name.
  await expect(log.getByText('12 feeds').first()).toBeVisible();
  await expect(log.getByText('The Slow Server: The address answers 404.')).toBeVisible();
  // A search of X says how many posts X returned, which is what it charged for.
  await expect(log.getByText('3 posts returned')).toBeVisible();
  // A call to a model says its tokens, and its cost or that none is known.
  await expect(log.getByText('19,020 tokens · $0.0582')).toBeVisible();
  await expect(log.getByText('2,140 tokens · cost unknown')).toBeVisible();
  await expect(log.getByText('Not saved')).toBeVisible();
  await expect(page).toHaveScreenshot('activity-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  const show = page.getByRole('group', { name: 'Show' });
  await show.getByRole('button', { name: 'Problems' }).click();
  await expect(log.getByText('Front page')).toBeHidden();
  await expect(log.getByText('This page has too little text to keep.')).toBeVisible();
  await expect(log.getByText('X answered 402, so nothing was fetched.')).toBeVisible();

  await show.getByRole('button', { name: 'X', exact: true }).click();
  await expect(log.getByText('rate limits')).toBeVisible();
  await expect(log.getByText('12 feeds')).toBeHidden();

  await show.getByRole('button', { name: 'AI', exact: true }).click();
  await expect(log.getByText('Watch matching · gpt-5.4-mini')).toBeVisible();
  await expect(log.getByText('rate limits')).toBeHidden();

  // Nothing fetched yet, and a log that cannot be read, each say so.
  server.activityIs('empty');
  await show.getByRole('button', { name: 'All' }).click();
  await expect(log.getByText('Nothing fetched yet.')).toBeVisible();
  server.activityIs('failing');
  await show.getByRole('button', { name: 'Problems' }).click();
  await expect(page.getByRole('alert')).toContainText('Could not load the activity log.');
});

test('activity: the light theme', async ({ page }) => {
  await open(page, '/activity', 'Light');
  await expect(page.getByText('3 posts returned')).toBeVisible();
  await expect(page).toHaveScreenshot('activity-light.png');
  expect(await axeFailures(page)).toEqual([]);
});

test('links: pressing any link that leaves Munim asks whether to open it, preview it, save it or read it later', async ({
  page,
  context,
}) => {
  await open(page, '/rss');
  const worded = page.getByRole('link', { name: 'An earlier note' });
  const menu = page.getByRole('menu', { name: 'Link' });
  await worded.click();
  // Nothing is opened yet: the four choices are under the link, the first one focused.
  await expect(menu.getByRole('menuitem')).toHaveText(['Open', 'Preview', 'Save', 'Read later']);
  await expect(menu.getByRole('menuitem', { name: 'Open' })).toBeFocused();
  expect(context.pages()).toHaveLength(1);
  await expect(page).toHaveScreenshot('link-menu-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  await page.keyboard.press('ArrowDown');
  await expect(menu.getByRole('menuitem', { name: 'Preview' })).toBeFocused();
  // Escape puts it away and gives the link the focus back; the article stays open.
  await page.keyboard.press('Escape');
  await expect(menu).toBeHidden();
  await expect(worded).toBeFocused();

  // Save keeps the page among the saved and says so, without leaving the article.
  const saved = page.getByRole('link', { name: /^Saved/ });
  await expect(saved).toContainText('8');
  await worded.press('Enter');
  await menu.getByRole('menuitem', { name: 'Save' }).click();
  await expect(page.getByRole('status', { name: 'Link' })).toHaveText('Saved');
  await expect(saved).toContainText('9');
  await expect(page.getByRole('heading', { level: 2 })).toHaveText(
    'Designing a calendar that does less',
  );
  // Pressing elsewhere puts the answer away.
  await page.getByRole('heading', { level: 2 }).click();
  await expect(page.getByRole('status', { name: 'Link' })).toBeHidden();

  // A bare address, drawn as a card, is a link like any other: Read later queues its page.
  await page.getByRole('link', { name: 'Working notes: what a week view is for' }).click();
  await menu.getByRole('menuitem', { name: 'Read later' }).click();
  await expect(page.getByRole('status', { name: 'Link' })).toHaveText('Added to Read later');
  await expect(page.getByRole('link', { name: /^Read later/ })).toContainText('6');
  await page.keyboard.press('Escape');

  // A page that cannot be kept says why, in the same place.
  await worded.evaluate((a: HTMLAnchorElement) => (a.href = 'https://fieldnotes.example/a.pdf'));
  await worded.click();
  await menu.getByRole('menuitem', { name: 'Save' }).click();
  await expect(page.getByRole('alert', { name: 'Link' })).toHaveText(
    'That address is not a web page.',
  );
  await page.keyboard.press('Escape');

  // Open opens the page in a new tab, as a link did before.
  await worded.click();
  const opening = context.waitForEvent('page');
  await menu.getByRole('menuitem', { name: 'Open' }).click();
  await (await opening).close();
  await expect(menu).toBeHidden();

  // The article's own "Open original" opens at once: its Save is the button beside it.
  const original = context.waitForEvent('page');
  await page.getByRole('link', { name: 'Open original' }).click();
  await (await original).close();
  await expect(menu).toBeHidden();

  // With a modifier key the click is the browser's own: no menu.
  await worded.click({ modifiers: ['ControlOrMeta'] });
  await expect(menu).toBeHidden();
});

test('links: Preview shows the page over the screen, and keeps it without leaving', async ({
  page,
}) => {
  await open(page, '/rss');
  const worded = page.getByRole('link', { name: 'An earlier note' });
  const preview = page.getByRole('dialog', { name: 'Preview' });
  await worded.click();
  await page.getByRole('menuitem', { name: 'Preview' }).click();
  await expect(preview.getByRole('heading', { name: 'What a week view is for' })).toBeVisible();
  await expect(preview.getByText('fieldnotes.example · 1,840 words · 8 min')).toBeVisible();
  await expect(page).toHaveScreenshot('link-preview-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  // Kept from the preview, which stays open and says so.
  await preview.getByRole('button', { name: 'Save' }).click();
  await expect(preview.getByRole('button', { name: 'Saved' })).toBeVisible();
  await preview.getByRole('button', { name: 'Read later' }).click();
  await expect(preview.getByRole('button', { name: 'In Read later' })).toBeVisible();

  // A link in the previewed page asks too, in the dialog; Escape puts only the menu away.
  await preview.getByRole('link', { name: 'the first note' }).click();
  await expect(preview.getByRole('menuitem')).toHaveText(['Open', 'Preview', 'Save', 'Read later']);
  await page.keyboard.press('Escape');
  await expect(preview.getByRole('menuitem')).toHaveCount(0);
  await expect(preview).toBeVisible();

  // Escape puts the preview away; the link has the cursor again, and the lists have the page.
  await page.keyboard.press('Escape');
  await expect(preview).toBeHidden();
  await expect(worded).toBeFocused();
  await expect(page.getByRole('link', { name: /^Saved/ })).toContainText('9');
  await expect(page.getByRole('link', { name: /^Read later/ })).toContainText('6');

  // A page with nothing to show says why, and can still be opened.
  await worded.evaluate((a: HTMLAnchorElement) => (a.href = 'https://fieldnotes.example/a.pdf'));
  await worded.click();
  await page.getByRole('menuitem', { name: 'Preview' }).click();
  await expect(preview.getByRole('alert')).toHaveText('That address is not a web page.');
  await expect(preview.getByRole('link', { name: 'Open' })).toBeVisible();
  await expect(preview.getByRole('button', { name: 'Save' })).toBeHidden();
  await preview.getByRole('button', { name: 'Close' }).click();
  await expect(preview).toBeHidden();
});

test('links: a preview in the light theme', async ({ page }) => {
  await open(page, '/rss', 'Light');
  await page.getByRole('link', { name: 'An earlier note' }).click();
  await page.getByRole('menuitem', { name: 'Preview' }).click();
  await expect(page.getByRole('heading', { name: 'What a week view is for' })).toBeVisible();
  await expect(page).toHaveScreenshot('link-preview-light.png');
  expect(await axeFailures(page)).toEqual([]);
});

test('links: the menu in the light theme, after a page is saved', async ({ page }) => {
  await open(page, '/rss', 'Light');
  await page.getByRole('link', { name: 'An earlier note' }).click();
  await page.getByRole('menuitem', { name: 'Save' }).click();
  await expect(page.getByRole('status', { name: 'Link' })).toHaveText('Saved');
  await expect(page).toHaveScreenshot('link-menu-saved-light.png');
  expect(await axeFailures(page)).toEqual([]);
});

test('today: what is new, watched and highlighted is there to open', async ({ page }) => {
  await open(page, '/today');
  const main = page.getByRole('main');
  // When a source was last checked, and that one last went wrong: the way to the activity log.
  // The page that was refused since is no source's trouble.
  const checked = main.getByRole('link', { name: /^Last checked/ });
  await expect(checked).toHaveText('Last checked 6m ago · 1 source has a problem');
  await expect(checked).toHaveAttribute('href', '/activity');

  // The digest names what it drew on, each item once, to open from here.
  const digest = main.getByRole('heading', { name: 'Drawn from' }).locator('xpath=..');
  await expect(digest.getByRole('link')).toHaveCount(4);

  // What is new and not in the sitting, by its picture, to open or to keep for later.
  const fresh = main.getByRole('region', { name: 'New since yesterday' });
  await expect(fresh.getByText('All of it is in your sitting, or read.')).toBeVisible();
  await main.getByRole('slider', { name: 'Minutes you have' }).press('Home');
  await expect(fresh.getByRole('link', { name: 'Open Stream' })).toHaveAttribute('href', '/stream');
  const tile = fresh.getByRole('button', { name: /^Read later: / }).first();
  await expect(tile).toBeVisible();
  await tile.click();
  await expect(fresh.getByRole('button', { name: /^In Read later: / })).toBeVisible();
  await expect(page.getByRole('link', { name: /^Read later 6/ })).toBeVisible();

  // Each watch has its newest match; only one a model judged is marked as its work.
  const watches = main.getByRole('region', { name: 'Watches' });
  await expect(watches.getByRole('link', { name: /Glaze test 14/ })).toBeVisible();
  await expect(watches.getByText('AI', { exact: true })).toHaveCount(1);

  // The day's highlights come one at a time.
  const highlights = main.getByRole('region', { name: 'From your highlights' });
  await expect(highlights.getByText('1 of 3 for today')).toBeVisible();
  await highlights.getByRole('button', { name: 'Next highlight' }).click();
  await expect(highlights.getByText('2 of 3 for today')).toBeVisible();

  // What is most discussed is in the sitting, and opens in the Stream.
  await main
    .getByRole('region', { name: 'A sitting' })
    .getByRole('link', { name: /Show HN: A local-first archive/ })
    .click();
  await expect(page).toHaveURL(/\/stream\?item=\d+/);
  await expect(page.getByRole('heading', { name: 'Stream', level: 1 })).toBeVisible();
  await expect(
    page.getByRole('heading', {
      level: 2,
      name: 'Show HN: A local-first archive for everything you read',
    }),
  ).toBeVisible();
});

test('digest: an item it names says what it is, in its own words, and opens', async ({ page }) => {
  await open(page, '/digest');
  const main = page.getByRole('main');
  // A feed's article: its first words and its feed. They are the article's own, not a model's.
  const article = main.getByRole('link', { name: /A year of running my own feed reader/ });
  await expect(article).toContainText('I started the year with 130 feeds');
  await expect(article).toContainText('Low Tech Notes');
  // A discussion with no text of its own says where it is from and how many replied.
  const thread = main.getByRole('link', { name: /Show HN: A local-first archive/ });
  await expect(thread).toContainText('612 points · 388 replies');
  // A video is shown with its still.
  const video = main.getByRole('link', { name: /Building a home server rack/ });
  // The still is on the left; its source's icon is the picture after it.
  await expect(video.locator('img').first()).toHaveAttribute(
    'src',
    /^\/api\/items\/\d+\/images\/0$/,
  );
  expect(await axeFailures(page)).toEqual([]);
  await article.click();
  await expect(page).toHaveURL(/\/stream\?item=\d+$/);
});

test('history: back and forward step through what was visited, and never leave Munim', async ({
  page,
}) => {
  await open(page, '/today');
  const history = page.getByRole('group', { name: 'History' });
  const back = history.getByRole('button', { name: 'Back' });
  const forward = history.getByRole('button', { name: 'Forward' });
  // Nothing was visited before this, so there is nowhere to go either way.
  await expect(back).toBeDisabled();
  await expect(forward).toBeDisabled();

  await page.getByRole('link', { name: /^Stream/ }).click();
  await page.getByRole('link', { name: /^Saved/ }).click();
  await expect(page).toHaveURL(/\/saved$/);
  await expect(back).toBeEnabled();
  await expect(forward).toBeDisabled();

  await back.click();
  await expect(page).toHaveURL(/\/stream$/);
  await expect(forward).toBeEnabled();
  await back.click();
  await expect(page).toHaveURL(/\/today$/);
  await expect(back).toBeDisabled();

  await forward.click();
  await forward.click();
  await expect(page).toHaveURL(/\/saved$/);
  await expect(forward).toBeDisabled();
  expect(await axeFailures(page)).toEqual([]);
});

test('progress: a long article opens where it was left, says how much is left, and keeps the place', async ({
  page,
}) => {
  // An article of eight minutes that was left 64% of the way down, on this device or another.
  const server = await open(page, '/today');
  server.readSoFar(18, 0.64);
  await unfold(page, 'Sources');
  await page.getByRole('navigation').getByRole('link', { name: /^RSS/ }).click();
  await expect(page).toHaveURL(/\/rss/);
  await showRead(page);
  const pane = page.getByRole('article');
  const bar = page.getByRole('progressbar', { name: 'Read so far' });
  // It was left 64% of the way down: it opens there, and says how long it is and what is left.
  await expect(pane.getByRole('heading', { level: 2 })).toHaveText(
    'Designing a calendar that does less',
  );
  await expect.poll(() => pane.evaluate((el) => el.scrollTop)).toBeGreaterThan(30);
  await expect(bar).toHaveAttribute('aria-valuenow', '64');
  await expect(pane).toContainText('1,823 words · 8 min · 3 min left');
  // Its row in the list says the same, in place of its whole length.
  const row = page.getByRole('button', { name: /Designing a calendar that does less/ });
  await expect(row).toContainText('3 min left');
  await expect(page).toHaveScreenshot('progress-rss-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  // Reading on moves the line, and once the scrolling has paused the place is kept.
  const told = page.waitForRequest(
    (request) => request.method() === 'PATCH' && /\/api\/items\/18$/.test(request.url()),
  );
  await pane.evaluate((el) => {
    el.scrollTo({ top: el.scrollHeight });
  });
  await expect(bar).toHaveAttribute('aria-valuenow', '100');
  expect((await told).postDataJSON()).toEqual({ progress: 1 });
  // Finished, it has no place to go on from: its row says its length again.
  await expect(row).not.toContainText('min left');
  await expect(row).toContainText('8 min');

  // A short read has no line: there is nothing to come back to.
  await page.getByRole('button', { name: /^Release notes/ }).click();
  await expect(pane.getByRole('heading', { level: 2 })).toHaveText(
    'Reader 4.2: faster full-text search',
  );
  await expect(pane).toContainText('443 words · 2 min');
  await expect(bar).toHaveCount(0);
});

test('ask: a conversation is removed at once with all its questions, and Undo brings it back', async ({
  page,
}) => {
  await open(page, '/ask');
  const list = page.getByRole('table', { name: 'Conversations' });
  const rows = list.getByRole('button');
  const before = await rows.count();
  const opened = await rows.first().innerText();
  const pane = page.getByRole('region', { name: 'Conversation' });
  const notice = page.getByRole('status').filter({ hasText: 'Conversation removed' });
  // It goes at once, and the next conversation is the one open; Undo brings it back.
  await pane.getByRole('button', { name: 'Remove', exact: true }).click();
  await expect(rows).toHaveCount(before - 1);
  await expect(notice).toBeVisible();
  await expect(page).toHaveScreenshot('ask-remove-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  await notice.getByRole('button', { name: 'Undo' }).click();
  await expect(rows).toHaveCount(before);

  // Left alone for ten seconds, it is removed for real.
  await rows.first().click();
  await pane.getByRole('button', { name: 'Remove', exact: true }).click();
  await page.clock.runFor(11_000);
  await expect(notice).toHaveCount(0);
  await expect(rows).toHaveCount(before - 1);
  await expect(list).not.toContainText(opened.split('\n')[0] ?? opened);
});

test('links: a link to another place in the same text moves there and offers nothing', async ({
  page,
}) => {
  const server = await open(page, '/stream');
  server.hasFootnote(1);
  await page.goto('/stream?item=1');
  const pane = page.getByRole('complementary', { name: 'Thread' });
  const mark = pane.getByRole('link', { name: '1', exact: true });
  const note = pane.getByText('Apart from one week in March.');
  await expect(mark).toBeVisible();
  await expect(note).not.toBeInViewport();

  // The footnote's mark leads to the footnote, in place, and nothing asks what to do with it.
  await mark.click();
  await expect(note).toBeInViewport();
  await expect(page.getByRole('menu')).toHaveCount(0);
  await expect(page).toHaveURL(/\/stream\?item=1$/);

  // The way back leads to where the mark is, by the keyboard as well.
  await expect(mark).not.toBeInViewport();
  await pane.getByRole('link', { name: 'Back', exact: true }).press('Enter');
  await expect(mark).toBeInViewport();
  expect(await axeFailures(page)).toEqual([]);
});

test('table: a table in an item is drawn as one, scrolls sideways, and its cells can be searched', async ({
  page,
}) => {
  const server = await open(page, '/stream');
  server.hasTable(1);
  await page.goto('/stream?item=1');
  await showRead(page);
  const pane = page.getByRole('complementary', { name: 'Thread' });
  const table = pane.getByRole('table');
  await expect(table.getByRole('columnheader')).toHaveText([
    'Round',
    'What we changed',
    'Time',
    'Check runs',
    'Checked widths',
    'Held-back widths',
  ]);
  await expect(table.getByRole('row')).toHaveCount(3);
  await expect(table.getByRole('cell', { name: 'Fixed the half-pixel tolerance' })).toBeVisible();
  await expect(page).toHaveScreenshot('table-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  // Wider than the pane: its last column is reached by scrolling it sideways, by the keyboard.
  // Found on the page, not in the pane: expanded, the pane is the page's main part.
  const last = page.getByRole('cell', { name: '0 of 2 pass' }).first();
  await expect(last).not.toBeInViewport();
  await table.locator('xpath=..').focus();
  for (let n = 0; n < 12; n++) await page.keyboard.press('ArrowRight');
  await expect(last).toBeInViewport();

  // Expanded, the whole of it is in view.
  await pane.getByRole('button', { name: 'Expand' }).click();
  await expect(last).toBeInViewport();
  await expect(page).toHaveScreenshot('table-wide-dark.png');
});

test('table: in the light theme', async ({ page }) => {
  const server = await open(page, '/stream', 'Light');
  server.hasTable(1);
  await page.goto('/stream?item=1');
  await showRead(page);
  await expect(
    page.getByRole('complementary', { name: 'Thread' }).getByRole('table'),
  ).toBeVisible();
  await expect(page).toHaveScreenshot('table-light.png');
  expect(await axeFailures(page)).toEqual([]);
});

test('tags: an item is tagged where it is read, and each tag is a view of what is under it', async ({
  page,
}) => {
  await open(page, '/stream');
  const thread = page.getByRole('complementary', { name: 'Thread' });
  // The sidebar's group of tags, which is there only when there is a tag.
  const sidebar = page.locator('details').filter({ hasText: 'Tags' });
  // No tag yet: the sidebar has no Tags, and the item has a pill with a plus.
  await expect(sidebar).toHaveCount(0);
  const plus = thread.getByRole('button', { name: 'Add tag', exact: true });
  await plus.click();
  // Pressed, the pill is an empty tag to type in. It has no label above it and no buttons.
  const pill = thread.getByRole('combobox', { name: 'New tag' });
  await expect(pill).toBeFocused();
  await expect(plus).toHaveCount(0);

  // Enter makes it a tag, kept in lower case, and leaves an empty one for the next.
  await pill.fill('Reading Later');
  await pill.press('Enter');
  await expect(thread.getByRole('link', { name: 'reading later' })).toBeVisible();
  await expect(pill).toBeFocused();
  await expect(pill).toHaveValue('');
  // Left with a name in it, it is a tag too; and then it is the plus again.
  await pill.fill('sync');
  await expect(page).toHaveScreenshot('stream-tags-adding-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  await thread.getByRole('heading', { level: 2 }).click();
  await expect(thread.getByRole('link', { name: 'sync', exact: true })).toBeVisible();
  await expect(plus).toBeVisible();
  // Escape puts the plus back, and what was typed is not kept.
  await plus.click();
  await pill.fill('not this');
  await pill.press('Escape');
  await expect(plus).toBeVisible();
  await expect(thread.getByRole('link', { name: 'not this' })).toHaveCount(0);

  // The sidebar now lists them, each with how much is under it; one is taken off again.
  await sidebar.locator('summary').click();
  await expect(sidebar.getByRole('link', { name: /^sync/ })).toBeVisible();
  await thread.getByRole('button', { name: 'Remove tag sync' }).click();
  await expect(sidebar.getByRole('link', { name: /^sync/ })).toHaveCount(0);

  // A tag leads to its own screen: the items that have it.
  await thread.getByRole('link', { name: 'reading later' }).click();
  await expect(page).toHaveURL(/\/tags\/reading%20later$/);
  await expect(page.getByRole('heading', { level: 1, name: 'reading later' })).toBeVisible();
  const tagged = page.getByRole('table', { name: 'Items tagged reading later' });
  await expect(tagged.getByRole('row')).toHaveCount(2);
  await expect(tagged.getByRole('link')).toHaveText(FAKE_ITEMS[0]?.title ?? '');
});

test('tags: a highlight has tags of its own, and a tag shows its items and its highlights', async ({
  page,
}) => {
  const server = await open(page, '/highlights');
  // A highlight is tagged where highlights are listed.
  const card = page.locator('section').filter({ hasText: 'Chunking by reply tree' });
  await card.getByRole('button', { name: /^Add tag to/ }).click();
  await card.getByRole('combobox', { name: /^New tag for/ }).fill('threads');
  await card.getByRole('combobox', { name: /^New tag for/ }).press('Enter');
  await expect(card.getByRole('link', { name: 'threads', exact: true })).toBeVisible();

  // A tag with an item and a highlight under it shows both.
  server.hasTags(FAKE_ITEMS[2]?.id ?? 0, ['threads'], 'Chunking by reply tree');
  await page.goto('/tags/threads');
  await expect(page.getByRole('table').getByRole('link')).toHaveText(FAKE_ITEMS[2]?.title ?? '');
  await expect(page.getByRole('heading', { level: 2, name: 'Highlights' })).toBeVisible();
  await expect(page.getByText('Chunking by reply tree beats chunking by length.')).toBeVisible();
  await expect(page).toHaveScreenshot('tag-screen-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  // A tag nothing has says so.
  await page.goto('/tags/nothing');
  await expect(page.getByText('Nothing has this tag.')).toBeVisible();
});

test('tags: the tag screen in the light theme', async ({ page }) => {
  const server = await open(page, '/stream', 'Light');
  server.hasTags(FAKE_ITEMS[2]?.id ?? 0, ['threads'], 'Chunking by reply tree');
  await page.goto('/tags/threads');
  await expect(page.getByText('Chunking by reply tree beats chunking by length.')).toBeVisible();
  await expect(page).toHaveScreenshot('tag-screen-light.png');
  expect(await axeFailures(page)).toEqual([]);
});

test('contents: a long item lists its headings, marks the one being read, and moves to one', async ({
  page,
}) => {
  const id = FAKE_ITEMS[0]?.id ?? 0;
  const server = await open(page, '/stream');
  const thread = page.getByRole('complementary', { name: 'Thread' });
  // An item with too few headings has no such button.
  await expect(thread.getByRole('button', { name: 'Text' })).toBeVisible();
  await expect(thread.getByRole('button', { name: 'Contents' })).toHaveCount(0);

  server.hasChapters(id);
  await page.goto(`/stream?item=${String(id)}`);
  await showRead(page);
  const heading = (name: string) => thread.getByRole('heading', { name });
  await expect(heading('A year of upkeep')).toBeVisible();
  await thread.getByRole('button', { name: 'Contents' }).click();
  const list = thread.getByRole('navigation', { name: 'Contents' });
  await expect(list.getByRole('button')).toHaveText([
    /^Why I left the hosted readers8%$/,
    /^What wore me down31%$/,
    /^The server I ended up with54%$/,
    /^A year of upkeep77%$/,
  ]);
  // At the top, the reader is in none of them yet.
  await expect(list.locator('[aria-current]')).toHaveCount(0);
  await expect(page).toHaveScreenshot('contents-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  // Pressing one moves there and puts the list away.
  await list.getByRole('button', { name: /^The server I ended up with/ }).click();
  await expect(list).toHaveCount(0);
  await expect(heading('The server I ended up with')).toBeInViewport();
  await expect(heading('Why I left the hosted readers')).not.toBeInViewport();
  // Opened again by its key, it marks the heading the reader is now in.
  await page.keyboard.press('c');
  await expect(list.locator('[aria-current]')).toHaveText(/^The server I ended up with/);
  await page.keyboard.press('c');
  await expect(list).toHaveCount(0);
});

test('code: a piece of code says its language and is coloured by its parts', async ({ page }) => {
  for (const theme of ['Dark', 'Light']) {
    const server = await open(page, '/stream', theme);
    server.hasCode(FAKE_ITEMS[0]?.id ?? 0);
    await page.goto(`/stream?item=${String(FAKE_ITEMS[0]?.id ?? 0)}`);
    await showRead(page);
    const code = page.getByRole('complementary', { name: 'Thread' }).locator('pre');
    await expect(code.getByText('Python', { exact: true })).toBeVisible();
    // The words are the code's own, whatever their colours.
    await expect(code).toContainText('def ask(turn, retries=3):');
    const colour = (text: string) =>
      code.getByText(text, { exact: true }).evaluate((el) => getComputedStyle(el).color);
    // A keyword, a string, a number and a comment are each told apart from plain code.
    const plain = await code.evaluate((el) => getComputedStyle(el).color);
    for (const part of ['def', '"api_version"', '42', '# One question, tried again if it fails.']) {
      expect(await colour(part)).not.toBe(plain);
    }
    await expect(page).toHaveScreenshot(`stream-code-${theme.toLowerCase()}.png`);
    expect(await axeFailures(page)).toEqual([]);
  }
});

test('linked pages: a Hacker News post shows the page it links to, folded, under its own text', async ({
  page,
}) => {
  const post = FAKE_ITEMS.find((item) => item.source === 'HN');
  const server = await open(page, '/stream');
  // While the page is being fetched, its place says so, under the post's link to it.
  server.isFetchingLinkedPage(post?.id ?? 0);
  await page.goto(`/stream?item=${String(post?.id ?? 0)}`);
  await showRead(page);
  const pane = page.getByRole('complementary', { name: 'Thread' });
  await expect(pane.getByRole('status', { name: 'Fetching the linked page' })).toBeVisible();
  await expect(pane.locator('a[href="https://lowtech.example/a-year"]')).toHaveCount(1);
  await expect(page).toHaveScreenshot('stream-linked-page-fetching-dark.png');
  // It has come.
  server.isFetchingLinkedPage(undefined);
  server.hasLinkedPage(post?.id ?? 0);
  await page.reload();
  await showRead(page);
  await expect(pane.getByRole('status', { name: 'Fetching the linked page' })).toHaveCount(0);
  const linked = pane.getByRole('region', {
    name: 'Linked page: A year of running my own feed reader',
  });
  // The page's name leads to it, and says which site it is on.
  await expect(
    linked.getByRole('link', { name: 'A year of running my own feed reader' }),
  ).toHaveAttribute('href', 'https://lowtech.example/a-year');
  await expect(linked.getByText('lowtech.example', { exact: true })).toBeVisible();
  // The post's own line that is only that link is not drawn above the card: the card says it.
  await expect(pane.locator('a[href="https://lowtech.example/a-year"]')).toHaveCount(1);
  // Folded: its first words are there and its end is not, until asked for.
  const more = linked.getByRole('button', { name: 'Show more' });
  const end = linked.getByText('A reader you run yourself fails quietly');
  await expect(linked.getByText('Twelve months ago I moved every feed')).toBeVisible();
  await expect(more).toHaveAttribute('aria-expanded', 'false');
  expect(await end.evaluate((el) => el.getBoundingClientRect().top)).toBeGreaterThan(
    await more.evaluate((el) => el.getBoundingClientRect().top),
  );
  await expect(page).toHaveScreenshot('stream-linked-page-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  await more.click();
  await expect(linked.getByRole('button', { name: 'Show less' })).toHaveAttribute(
    'aria-expanded',
    'true',
  );
  expect(await end.evaluate((el) => el.getBoundingClientRect().bottom)).toBeLessThan(
    await linked
      .getByRole('button', { name: 'Show less' })
      .evaluate((el) => el.getBoundingClientRect().top + 1),
  );
  // Its words are the page's, not the post's: they have no place a highlight could be kept at.
  expect(await linked.locator('[data-unit]').count()).toBe(0);
  await expect(page).toHaveScreenshot('stream-linked-page-open-dark.png');
});

test('video: a long description is four lines until asked for, and the transcript is always shown', async ({
  page,
}) => {
  const video = FAKE_ITEMS.find(
    (item) => item.title === 'Building a home server rack from scratch',
  );
  const server = await open(page, '/stream');
  server.hasLongDescription(video?.id ?? 0);
  await page.goto(`/stream?item=${String(video?.id ?? 0)}`);
  await showRead(page);
  const pane = page.getByRole('complementary', { name: 'Thread' });
  const more = pane.getByRole('button', { name: 'Show more' });
  const end = pane.getByText('Chapters, sponsors and the music are listed');
  // Folded: its end is out of sight, and what was said in the video is right under it.
  await expect(more).toHaveAttribute('aria-expanded', 'false');
  await expect(end).not.toBeInViewport();
  await expect(
    pane.getByRole('heading', { name: 'Transcript (automatic captions)' }),
  ).toBeVisible();
  await expect(pane.getByText('measure the doorway before you build it')).toBeVisible();
  await expect(page).toHaveScreenshot('video-described-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  // Asked for, the whole of it is there, and it folds again.
  await more.click();
  await expect(end).toBeInViewport();
  const less = pane.getByRole('button', { name: 'Show less' });
  await expect(less).toHaveAttribute('aria-expanded', 'true');
  await expect(page).toHaveScreenshot('video-described-open-dark.png');
  await less.press('Enter');
  await expect(end).not.toBeInViewport();
});

test('video: a highlight after the description is made where its words are', async ({ page }) => {
  const video = FAKE_ITEMS.find(
    (item) => item.title === 'Building a home server rack from scratch',
  );
  const server = await open(page, '/stream');
  server.hasLongDescription(video?.id ?? 0);
  await page.goto(`/stream?item=${String(video?.id ?? 0)}`);
  await showRead(page);
  const pane = page.getByRole('complementary', { name: 'Thread' });
  // The transcript's second paragraph is the item's unit 4: two of description, the heading, one before it.
  await expect(pane.getByText('measure the doorway before you build it')).toHaveAttribute(
    'data-unit',
    '4',
  );
  await expect(pane.getByRole('heading', { name: /^Transcript/ })).toHaveAttribute(
    'data-unit',
    '2',
  );
});

test('video: a transcript that was not fetched is asked for with a button, and comes', async ({
  page,
}) => {
  const video = FAKE_ITEMS.find(
    (item) => item.title === 'Building a home server rack from scratch',
  );
  const server = await open(page, '/stream');
  const why = {
    head: 'Transcript not fetched.',
    text: 'The description already lists the parts and the steps, and the rest is the build itself, made to be looked at.',
    judged: true,
  };
  server.transcriptIs(video?.id ?? 0, 'missing', why);
  await page.goto(`/stream?item=${String(video?.id ?? 0)}`);
  await showRead(page);
  const pane = page.getByRole('complementary', { name: 'Thread' });
  const get = pane.getByRole('button', { name: 'Get transcript' });
  await expect(get).toBeVisible();
  await expect(pane.getByRole('heading', { name: /^Transcript/ })).toHaveCount(0);
  await expect(pane.getByRole('status')).toHaveText(`AI${why.head} ${why.text}`);
  await expect(page).toHaveScreenshot('video-no-transcript-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  // Left by a rule and not by a model: the same line, without the badge.
  const rule = { ...why, text: 'Videos over 20 minutes wait for you to ask.', judged: false };
  server.transcriptIs(video?.id ?? 0, 'missing', rule);
  await page.reload();
  await expect(pane.getByRole('status')).toHaveText(`${rule.head} ${rule.text}`);

  // Asked for by the keyboard: it says it is on its way, and then it is there.
  await get.press('Enter');
  await expect(pane.getByRole('status')).toHaveText('Getting the transcript…');
  await expect(pane.getByRole('heading', { name: 'Transcript (automatic captions)' })).toBeVisible({
    timeout: 10_000,
  });
  await expect(pane.getByText('measure the doorway before you build it')).toBeVisible();
  await expect(pane.getByRole('button', { name: 'Get transcript' })).toHaveCount(0);
});

test('video: one with no captions, or whose transcript could not be fetched, says so', async ({
  page,
}) => {
  const video = FAKE_ITEMS.find(
    (item) => item.title === 'Building a home server rack from scratch',
  );
  const server = await open(page, '/stream');
  server.transcriptIs(video?.id ?? 0, 'empty');
  await page.goto(`/stream?item=${String(video?.id ?? 0)}`);
  await showRead(page);
  const pane = page.getByRole('complementary', { name: 'Thread' });
  await expect(pane.getByRole('status')).toHaveText('This video has no English or Hindi captions.');
  await expect(pane.getByRole('button', { name: 'Try again' })).toBeVisible();
  server.transcriptIs(video?.id ?? 0, 'failed');
  await page.reload();
  await expect(pane.getByRole('status')).toHaveText(
    'The transcript could not be fetched. Activity says why.',
  );
  await expect(pane.getByRole('button', { name: 'Try again' })).toBeVisible();
});

for (const path of ['/digest', '/today', '/highlights', '/ai']) {
  test(`scrolling: ${path} scrolls within its own screen, and the page itself never moves`, async ({
    page,
  }) => {
    // Short enough that the screen does not fit.
    await page.setViewportSize({ width: 1280, height: 420 });
    await open(page, path);
    await expect(page.getByRole('main').getByRole('heading', { level: 1 })).toBeVisible();
    const sizes = await page.evaluate(() => {
      const root = document.scrollingElement ?? document.documentElement;
      root.scrollTop = 9999;
      return { page: root.scrollHeight - window.innerHeight, moved: root.scrollTop };
    });
    expect(sizes).toEqual({ page: 0, moved: 0 });
  });
}

test('reading flow: the list holds still, says where it stops, and brings older ones', async ({
  page,
}) => {
  const server = await open(page, '/stream');
  const list = page.getByRole('table', { name: 'Stream' });
  const rows = list.getByRole('row').filter({ has: page.getByRole('button') });
  // A list shorter than a page says nothing of more.
  await expect(list.getByText('Showing the newest')).toHaveCount(0);

  // A new item arrives while the list is on screen: it waits, counted, and the rows stay put.
  const first = await rows.first().innerText();
  server.arrives('Something published a moment ago');
  await page.clock.runFor(61_000);
  const arrived = list.getByRole('button', { name: '1 new item · show' });
  await expect(arrived).toBeVisible();
  expect(await rows.first().innerText()).toBe(first);
  await expect(page).toHaveScreenshot('stream-new-items-dark.png');
  await arrived.press('Enter');
  await expect(list.getByText('Something published a moment ago')).toBeVisible();
  await expect(arrived).toHaveCount(0);
  expect(await axeFailures(page)).toEqual([]);

  // Longer than a page: its end says so, and one press brings the older ones.
  server.hasOlder(230);
  await page.reload();
  await showRead(page);
  const older = list.getByRole('button', { name: 'Show older' });
  await older.scrollIntoViewIfNeeded();
  await expect(list.getByText('Showing the newest 200')).toBeVisible();
  await expect(list.getByText('An older item, number 230')).toHaveCount(0);
  await expect(page).toHaveScreenshot('stream-show-older-dark.png');
  await older.click();
  await expect(list.getByText('An older item, number 230')).toBeAttached();
  // All of them are here now, so nothing more is offered.
  await expect(older).toHaveCount(0);
});

test('reading flow: a search says where it matched, in the text or in a reply', async ({
  page,
}) => {
  const server = await open(page, '/stream');
  server.searchesText();
  await page.getByPlaceholder('Search the stream').fill('airflow');
  const list = page.getByRole('table', { name: 'Stream' });
  await expect(list.getByText('In a reply:')).toBeVisible();
  await expect(list.locator('mark', { hasText: 'airflow' })).toBeVisible();
  await expect(page).toHaveScreenshot('stream-search-snippet-dark.png');
  expect(await axeFailures(page)).toEqual([]);
});

test('reading flow: what is begun leads the sitting, and an article ends with what is next', async ({
  page,
}) => {
  const server = await open(page, '/today');
  const pieces = FAKE_ITEMS.filter((item) => item.later).slice(0, 2);
  server.readSoFar(pieces[0]?.id ?? 0, 0.8);
  server.readSoFar(pieces[1]?.id ?? 0, 0.3);
  await page.evaluate(() => {
    localStorage.removeItem('munim.sitting');
  });
  await page.goto('/today');
  const links = page.getByRole('region', { name: 'A sitting' }).getByRole('link');
  // The nearest to its end first.
  await expect(links.nth(0)).toContainText(pieces[0]?.title ?? '');
  await expect(links.nth(0)).toContainText('You are 80% through');
  await expect(links.nth(1)).toContainText(pieces[1]?.title ?? '');
  await expect(page).toHaveScreenshot('today-begun-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  // At the end of an article: that it is finished, and the next piece waiting.
  await page.goto('/rss');
  await showRead(page);
  const end = page.getByRole('region', { name: 'End of this piece' });
  await end.scrollIntoViewIfNeeded();
  await expect(end).toContainText('Finished');
  await expect(end.getByRole('link')).toBeVisible();
  await expect(page).toHaveScreenshot('rss-ending-dark.png');
});

test('today: the sitting is pulled longer and shorter, by the pointer and by the keys', async ({
  page,
}) => {
  await open(page, '/today');
  const sitting = page.getByRole('region', { name: 'A sitting' });
  const handle = sitting.getByRole('slider', { name: 'Minutes you have' });
  const says = sitting.getByRole('status');
  await expect(handle).toHaveAttribute('aria-valuenow', '40');
  const box = await handle.boundingBox();
  if (!box) throw new Error('The handle is not drawn');
  // Taken near its edge, it does not jump to the pointer.
  await page.mouse.move(box.x + 60, box.y + 36);
  await page.mouse.down();
  await page.mouse.move(box.x + 61, box.y + 36);
  await expect(handle).toHaveAttribute('aria-valuenow', '40');
  await page.mouse.move(box.x - 200, box.y + 36, { steps: 5 });
  await expect(handle).toHaveAttribute('aria-valuenow', '25');
  await expect(handle).toHaveCSS('scale', '1.1');
  await page.mouse.up();
  await expect(says).toContainText('of 25 minutes');

  await handle.press('End');
  await expect(says).toContainText('of 60 minutes');
  await handle.press('ArrowRight');
  await expect(handle).toHaveAttribute('aria-valuenow', '60');
  await handle.press('Home');
  await expect(handle).toHaveAttribute('aria-valuenow', '5');
  await handle.press('ArrowRight');
  await expect(handle).toHaveAttribute('aria-valuenow', '10');
  // The time is the same after the page is loaded again.
  await page.reload();
  await expect(handle).toHaveAttribute('aria-valuenow', '10');
});

test('today: an item is swapped, all are shuffled, and one opened stays in its place', async ({
  page,
}) => {
  await open(page, '/today');
  const sitting = page.getByRole('region', { name: 'A sitting' });
  const swaps = sitting.getByRole('button', { name: /^Swap: / });
  const names = () => swaps.evaluateAll((all) => all.map((one) => one.getAttribute('aria-label')));
  const first = await names();
  // Nothing else is short enough for the first one's place, and that is said.
  await swaps.first().focus();
  await swaps.first().press('Enter');
  await expect(sitting.getByRole('status')).toHaveText('Nothing else fits in its place.');
  expect(await names()).toEqual(first);
  // A longer one has another in its place, and the rest stay where they are.
  const long = swaps.nth(2);
  await long.focus();
  await expect(long).toHaveCSS('opacity', '1');
  await expect(page).toHaveScreenshot('today-swap-dark.png');
  await long.press('Enter');
  await expect.poll(names).not.toEqual(first);
  const second = await names();
  expect(second.filter((_, n) => n !== 2)).toEqual(first.filter((_, n) => n !== 2));
  await sitting.getByRole('button', { name: 'Shuffle' }).click();
  await expect.poll(names).not.toEqual(second);
  const third = await names();

  await sitting.getByRole('link', { name: 'Start reading' }).click();
  await expect(page).toHaveURL(/\/stream\?item=\d+$/);
  await page.getByRole('link', { name: /^Today/ }).click();
  await expect.poll(names).toEqual(third);
  await expect(sitting.getByText('Opened', { exact: true })).toHaveCount(1);
  await expect(sitting.getByRole('link', { name: 'Open the next one' })).toBeVisible();
  expect(await axeFailures(page)).toEqual([]);
});

test('stream: an item that was read is put back as unread, by its button or by u', async ({
  page,
}) => {
  await open(page, '/stream');
  const row = rows(page).filter({ hasText: 'What finally got you to move your feeds' });
  const unread = page.getByRole('button', { name: 'Mark as unread' });
  // The first row is shown but was not opened, so it is unread still.
  await expect(unread).toHaveCount(0);
  await row.getByRole('button').first().click();
  await unread.click();
  await expect(unread).toHaveCount(0);
  await row.getByRole('button').first().click();
  await expect(unread).toBeVisible();
  await page.keyboard.press('u');
  await expect(unread).toHaveCount(0);
});

test('lists: Read later, Saved, RSS and a tag say where they stop', async ({ page }) => {
  const server = await open(page, '/saved');
  const items = FAKE_ITEMS.at(-1);
  server.hasOlder(230);
  server.keepsOlder();
  for (const path of ['/later', '/saved', '/tags/old', `/rss?feed=${String(items?.feed ?? 1)}`]) {
    await page.goto(path);
    const older = page.getByRole('button', { name: 'Show older' });
    await expect(page.getByText('Showing the newest 200')).toBeAttached();
    await older.click();
    await expect(older).toHaveCount(0);
  }
});

test('rss: s saves and l puts an article on Read later', async ({ page }) => {
  await open(page, '/rss');
  await page.keyboard.press('s');
  await expect(page.getByRole('button', { name: 'Saved', exact: true })).toBeVisible();
  await page.keyboard.press('l');
  await expect(page.getByRole('button', { name: 'In Read later', exact: true })).toBeVisible();
});

for (const theme of ['Dark', 'Light']) {
  test(`digest: an earlier one is opened, and one that failed is tried again (${theme})`, async ({
    page,
  }) => {
    const server = await open(page, '/digest', theme);
    // One digest is no choice: nothing is offered.
    const days = page.getByRole('group', { name: 'Earlier digests' });
    await expect(days).toHaveCount(0);
    server.hasEarlierDigests();
    await page.reload();
    await expect(days.getByRole('button')).toHaveCount(8);
    await days.getByRole('button', { name: 'Show older' }).click();
    await expect(days.getByRole('button')).toHaveCount(10);
    await days.getByRole('button').nth(1).click();
    await expect(page.getByText('What came in 1 days ago.')).toBeVisible();
    await days.getByRole('button').nth(2).click();
    await expect(page.getByText('The model did not answer.')).toBeVisible();
    await expect(page).toHaveScreenshot(`digest-failed-${theme.toLowerCase()}.png`);
    expect(await axeFailures(page)).toEqual([]);
    await page.getByRole('button', { name: 'Try again' }).click();
    await expect(page.getByText('Writing it now.')).toBeVisible();
    await page.clock.runFor(3500);
    await expect(page.getByText('Written on the second try.')).toBeVisible();
  });
}

test('watches: a watch opens to all it found, and its words are changed', async ({ page }) => {
  await open(page, '/watches');
  await page.getByRole('link', { name: 'local-first', exact: true }).click();
  await expect(page.getByRole('heading', { level: 1 })).toHaveText('local-first');
  await expect(page.getByText('Topic · 5 this week · 15 in all')).toBeVisible();
  await expect(page.getByRole('table', { name: 'Matches' }).getByRole('row')).toHaveCount(1);
  await page.getByRole('button', { name: 'Edit watch' }).click();
  const field = page.getByRole('textbox', { name: 'Watch for' });
  await expect(field).toBeFocused();
  await expect(page).toHaveScreenshot('watch-edit-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  await field.fill('');
  await page.getByRole('button', { name: 'Save watch' }).click();
  await expect(page.getByText('Type what to watch for')).toBeVisible();
  await field.fill('kiln');
  await page.getByRole('button', { name: 'Save watch' }).click();
  await expect(page.getByText('There is already a watch for that.')).toBeVisible();
  await field.fill('offline-first');
  await page.getByRole('button', { name: 'Save watch' }).click();
  await expect(page.getByRole('heading', { level: 1 })).toHaveText('offline-first');
  // What it had found is still there.
  await expect(page.getByRole('table', { name: 'Matches' }).getByRole('row')).toHaveCount(1);
  await page.goto('/watches/999');
  await expect(page.getByText('This watch has been removed.')).toBeVisible();
});

test('ask: a question is asked of one tag or one feed, and says which', async ({ page }) => {
  const server = await open(page, '/ask');
  server.hasTags(3, ['design', 'ops']);
  await page.reload();
  await page.getByRole('button', { name: 'Tag', exact: true }).click();
  const tags = page.getByRole('group', { name: 'Which tag' });
  await expect(tags.getByRole('button', { name: 'design' })).toHaveAttribute(
    'aria-pressed',
    'true',
  );
  await tags.getByRole('button', { name: 'ops' }).click();
  await expect(page).toHaveScreenshot('ask-tag-dark.png');
  await page.getByRole('group', { name: 'What this box does' }).getByText('Ask').click();
  await expect(page.getByText('in ops')).toBeVisible();
  await page.getByRole('textbox', { name: 'Ask', exact: true }).fill('What is new?');
  await page.keyboard.press('Enter');
  const talk = page.getByRole('region', { name: 'Conversation' });
  await expect(talk.getByText('From the tag ops')).toBeVisible();
  await page.getByRole('button', { name: 'Feed', exact: true }).click();
  await page
    .getByRole('group', { name: 'Which feed' })
    .getByRole('button', { name: 'Plain Crypto' })
    .click();
  await page.getByRole('textbox', { name: 'Ask', exact: true }).fill('And here?');
  await page.keyboard.press('Enter');
  await expect(talk.getByText('From Plain Crypto')).toBeVisible();
});

test('command palette: a tag, a feed and Activity are reached by name', async ({ page }) => {
  const server = await open(page, '/today');
  server.hasTags(3, ['ops']);
  await page.reload();
  for (const [typed, option, address] of [
    ['ops', 'Go to tag: ops', /\/tags\/ops$/],
    ['wire notes', 'Go to feed: Wire Notes', /\/rss\?feed=5$/],
    ['activity', 'Go to Activity', /\/activity$/],
  ] as const) {
    await page.getByRole('button', { name: /^Commands/ }).click();
    await page.getByRole('combobox').fill(typed);
    await expect(page.getByRole('option').first()).toHaveText(option);
    await page.keyboard.press('Enter');
    await expect(page).toHaveURL(address);
  }
});

test('connections: a source is checked now, once in five minutes', async ({ page }) => {
  await open(page, '/connections');
  const check = page.getByRole('button', { name: 'Check now: Hacker News' });
  await check.click();
  await expect(check).toBeDisabled();
  await expect(page.getByText('Checking', { exact: true })).toBeVisible();
  // The clock is fixed, so the next look is brought on by hand.
  await page.clock.runFor(2500);
  await expect(check).toBeEnabled();
  await check.click();
  await expect(page.getByText(/It can be checked again in 5 min/)).toBeVisible();
});

test('activity: the log says where it stops, and shows older lines', async ({ page }) => {
  const server = await open(page, '/activity');
  server.hasLongLog(310);
  await page.reload();
  await expect(page.getByText('Showing the newest 300 lines')).toBeAttached();
  await page.getByRole('button', { name: 'Show older' }).click();
  await expect(page.getByRole('row')).toHaveCount(321);
});

test('settings: every other device is signed out at once, after a question', async ({ page }) => {
  await open(page, '/settings');
  await page.getByRole('button', { name: 'Sign out all other devices' }).click();
  const dialog = page.getByRole('dialog');
  await expect(dialog.getByRole('heading')).toHaveText('Sign out the other 2 devices?');
  await expect(dialog.getByRole('button', { name: 'Cancel' })).toBeFocused();
  await dialog.getByRole('button', { name: 'Sign out all other devices' }).click();
  await expect(page.getByText('Safari on iPhone')).toHaveCount(0);
  await expect(page.getByText('Firefox on Linux')).toHaveCount(0);
  await expect(page.getByText('Chrome on macOS')).toBeVisible();
  await expect(page.getByRole('button', { name: 'Sign out all other devices' })).toHaveCount(0);
});

test('sidebar: Settings says when a source has a problem', async ({ page }) => {
  const server = await open(page, '/today');
  server.hasProblems(1);
  await page.reload();
  await expect(page.locator('summary', { hasText: 'Settings' })).toContainText(
    '1 source has a problem',
  );
  await expect(page).toHaveScreenshot('sidebar-problem-dark.png');
  expect(await axeFailures(page)).toEqual([]);
});

test('notifications: a group, one set apart from it, and what last week would have sent', async ({
  page,
}) => {
  await open(page, '/notifications');
  const week = page.getByRole('region', { name: 'Last week, with these settings' });
  await expect(week).toContainText('Up to 17 notifications');
  await expect(week).toContainText('Newsletters 6 · RSS feeds 2');
  // Its own are folded until asked for, and one with a setting of its own says so.
  await page.getByRole('button', { name: /^Newsletters/ }).click();
  const offers = page.getByRole('row').filter({ hasText: 'Shop offers' }).getByRole('group');
  await expect(offers.getByRole('button', { name: 'Off' })).toHaveAttribute('aria-pressed', 'true');
  await page.getByRole('button', { name: 'Same as the group: Shop offers' }).click();
  await expect(offers.getByRole('button', { name: 'At once' })).toHaveAttribute(
    'aria-pressed',
    'true',
  );
  await expect(week).toContainText('Newsletters 12');
  // What is told at once or not at all has no summary to go in.
  await expect(page.getByRole('group', { name: 'Digest is ready' }).getByRole('button')).toHaveText(
    ['Off', 'At once'],
  );
  // The day's limit holds what is counted down.
  const news = page.getByRole('group', { name: 'Hacker News' });
  await news.getByRole('button', { name: 'At once' }).click();
  await expect(week).toContainText('Up to 35 notifications');
  await page.getByRole('button', { name: 'No limit' }).click();
  await expect(week).toContainText('Up to 213 notifications');
  await page.getByRole('button', { name: 'Send a test' }).click();
  await expect(page.getByText('Sent. It is on its way to your iPhone.')).toBeVisible();
  await page.getByRole('switch', { name: 'Send to my iPhone' }).click();
  await expect(week).toContainText('Notifications are off.');
  await expect(page.getByRole('button', { name: 'Send a test' })).toHaveCount(0);
});

for (const theme of ['Dark', 'Light']) {
  test(`notifications: ${theme.toLowerCase()}`, async ({ page }) => {
    await open(page, '/notifications', theme);
    await page.getByRole('button', { name: /^Newsletters/ }).click();
    await expect(page.getByText('Low Tech Weekly')).toBeVisible();
    await expect(page).toHaveScreenshot(`notifications-${theme.toLowerCase()}.png`);
    expect(await axeFailures(page)).toEqual([]);
  });
}

test('muting: words are tried first, hide what they match, and can be taken back', async ({
  page,
}) => {
  await open(page, '/muted');
  await expect(page.getByText('Nothing is muted.')).toBeVisible();
  // Pressed with nothing typed, the button says what is missing.
  await page.getByRole('button', { name: 'Mute', exact: true }).click();
  await expect(page.getByRole('alert')).toContainText('Type what to hide first.');
  await page.getByLabel('Hide titles with').fill('passkeys');
  const hidden = FAKE_ITEMS.filter(
    (item) => /passkeys/i.test(item.title) && !item.saved && !item.later && item.source !== 'WEB',
  );
  await expect(page.getByText(/This would have hidden \d+ items? last week/)).toBeVisible();
  await page.getByRole('button', { name: 'Mute', exact: true }).click();
  await expect(page.getByRole('button', { name: 'Unmute passkeys' })).toBeVisible();
  await expect(page.getByRole('row').filter({ hasText: 'Hidden by passkeys' })).toHaveCount(
    hidden.length,
  );
  await expect(page.getByRole('status').filter({ hasText: 'Muted passkeys.' })).toBeVisible();
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(page.getByText('Nothing is muted.')).toBeVisible();

  // A site's address has to be one.
  await page.getByRole('button', { name: 'Site', exact: true }).click();
  await page.getByLabel('Hide everything from').fill('paper');
  await expect(page.getByText('such as example.com.')).toBeVisible();
});

for (const theme of ['Dark', 'Light']) {
  test(`muted: ${theme.toLowerCase()}`, async ({ page }) => {
    await open(page, '/muted', theme);
    for (const [kind, label, name] of [
      ['Word or phrase', 'Hide titles with', 'the'],
      ['Site', 'Hide everything from', 'paper.example'],
    ] as const) {
      await page.getByRole('button', { name: kind, exact: true }).click();
      await page.getByLabel(label).fill(name);
      await page.getByRole('button', { name: 'Mute', exact: true }).click();
      await expect(page.getByRole('button', { name: `Unmute ${name}` })).toBeVisible();
    }
    // The notice of what was done comes and goes: it is not part of the picture.
    await expect(page).toHaveScreenshot(`muted-${theme.toLowerCase()}.png`, {
      mask: [page.getByRole('status').filter({ hasText: 'Undo' })],
    });
    expect(await axeFailures(page)).toEqual([]);
  });
}

test('muting from an open item: who posted it goes from the list, and Undo brings it back', async ({
  page,
}) => {
  await open(page, '/stream/x');
  const rows = page.getByRole('table').getByRole('row');
  const before = await rows.count();
  const thread = page.getByRole('complementary', { name: 'Thread' });
  await thread.getByRole('button', { name: 'Mute', exact: true }).click();
  const card = page.getByRole('region', { name: 'Mute' });
  await expect(card).toBeVisible();
  await expect(card).toHaveScreenshot('mute-card.png');
  await card.getByRole('button', { name: 'Mute words' }).click();
  await expect(card.getByRole('alert')).toContainText('Type a word or phrase to mute.');
  await card.getByRole('button', { name: /^Posts by/ }).click();
  await expect(card).toHaveCount(0);
  await expect.poll(() => rows.count()).toBeLessThan(before);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(rows).toHaveCount(before);
});

test('one story: it takes one row in the Stream, unfolds, and each place opens', async ({
  page,
}) => {
  const server = await open(page, '/stream');
  const pick = (source: string, n = 0) => {
    const item = FAKE_ITEMS.filter((one) => one.source === source)[n];
    if (!item) throw new Error(`expected a sample from ${source}`);
    return item;
  };
  const [lead, copy, other] = [pick('HN'), pick('RSS'), pick('RSS', 2)];
  server.oneStory(lead.id, copy.id, other.id);
  await page.reload();
  await showRead(page);
  const table = page.getByRole('table', { name: 'Stream' });
  const thread = page.getByRole('complementary', { name: 'Thread' });
  await expect(table.getByText(lead.title)).toBeVisible();
  await expect(table.getByText(copy.title)).toHaveCount(0);

  const also = table.getByRole('button', { name: 'Also in 2 other places' });
  await also.click();
  await expect(also).toHaveAttribute('aria-expanded', 'true');
  await expect(table.getByText(copy.title)).toBeVisible();
  await expect(page).toHaveScreenshot('one-story-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  // A place opens in the pane, which says where else the story is, and the story is read.
  await table.getByRole('button', { name: new RegExp(copy.title.slice(0, 20)) }).click();
  await expect(thread.getByRole('heading', { level: 2 })).toHaveText(copy.title);
  const places = thread.getByRole('region', { name: 'Also in' });
  await expect(places.getByRole('button')).toHaveCount(2);
  await expect(places).toContainText('Hacker News');
  await expect(
    table.getByRole('button', { name: new RegExp(lead.title.slice(0, 20)) }),
  ).not.toHaveClass(/font-semibold/);
  await places.getByRole('button', { name: /Hacker News/ }).click();
  await expect(thread.getByRole('heading', { level: 2 })).toHaveText(lead.title);

  // One source shows everything it has.
  await page.goto('/stream/rss');
  await showRead(page);
  await expect(table.getByText(copy.title)).toBeVisible();
  await expect(table.getByRole('button', { name: /^Also in/ })).toHaveCount(0);
});

// --- books

/** Opens the shelf with books on it. */
async function openShelf(page: Page, theme = 'Dark', path = '/books') {
  const server = await open(page, '/books', theme);
  server.books.fill();
  await page.goto(path);
  await page.locator('main h1').waitFor();
  await page.evaluate(() => document.fonts.ready);
  return server;
}
/** The line under an open book: "Page 1 of 9 · 4 min left in chapter". */
const footOf = (page: Page) => page.getByRole('button', { name: /^Page \d+ of/ });
const pageNow = async (page: Page) =>
  Number(/Page (\d+)/.exec((await footOf(page).textContent()) ?? '')?.[1]);
/** Opens the one book that has text, once its first page is drawn. */
async function openBook(page: Page, theme = 'Dark') {
  const server = await openShelf(page, theme, '/books/1');
  await expect(page.getByRole('heading', { level: 2, name: 'The hall' })).toBeVisible();
  return server;
}

for (const v of VARIANTS) {
  test(`books: ${v.name}`, async ({ page }) => {
    await page.setViewportSize({ width: v.width, height: 800 });
    const server = await open(page, '/books', v.theme, v.density);
    server.books.fill();
    await page.reload();
    await expect(page.getByRole('link', { name: 'Continue reading' })).toBeVisible();
    await page.evaluate(() => document.fonts.ready);
    await expect(page).toHaveScreenshot(`books-${v.name}.png`);
    if (v.axe) expect(await axeFailures(page)).toEqual([]);
  });
}

test('books: an empty shelf says how to fill it', async ({ page }) => {
  await open(page, '/books');
  await expect(page.getByRole('heading', { name: 'No books yet' })).toBeVisible();
  await expect(page).toHaveScreenshot('books-empty-dark.png');
});

test('books: the shelves, and finding a book by its words', async ({ page }) => {
  await openShelf(page);
  const shelf = page.getByRole('group', { name: 'Shelf' });
  await shelf.getByRole('button', { name: 'Finished' }).click();
  await expect(page.getByRole('link', { name: /^Open / })).toHaveCount(2);
  await expect(page.getByRole('img', { name: '5 of 5 stars' })).toBeVisible();
  await shelf.getByRole('button', { name: 'All' }).click();
  await page.getByRole('searchbox', { name: 'Find a book' }).fill('eliot');
  await expect(page.getByRole('link', { name: 'Open Middlemarch' })).toBeVisible();
  await expect(page.getByRole('link', { name: /^Open / })).toHaveCount(1);
  await page.getByRole('searchbox', { name: 'Find a book' }).fill('nothing like it');
  await expect(page.getByText('No book here has those words')).toBeVisible();
});

const FILE = { name: 'slow_clock_final.epub', mimeType: 'application/epub+zip' };

test('books: a file is read, looked up, put right and added', async ({ page }) => {
  const server = await openShelf(page);
  await page.getByRole('button', { name: 'Add a book' }).click();
  const dialog = page.getByRole('dialog', { name: 'Add a book' });
  await expect(dialog).toContainText('are sent to openlibrary.org');
  await expect(page).toHaveScreenshot('book-add-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  await dialog.getByLabel('Book file').setInputFiles({ ...FILE, buffer: Buffer.from('PK') });
  await expect(dialog.getByRole('heading', { name: 'Is this the book?' })).toBeVisible();
  await expect(dialog.getByLabel('Title')).toHaveValue('The Slow Clock');
  await expect(page).toHaveScreenshot('book-check-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  // A title is needed, and the plain cover may be preferred.
  await dialog.getByLabel('Title').fill(' ');
  await dialog.getByRole('button', { name: 'Add to Books' }).click();
  await expect(dialog.getByRole('alert').filter({ hasText: 'Give it a title.' })).toBeVisible();
  await dialog.getByLabel('Title').fill('My clock');
  await dialog.getByRole('button', { name: 'Plain' }).click();
  await dialog.getByRole('button', { name: 'Add to Books' }).click();
  await expect(dialog).toHaveCount(0);
  await expect(page.getByText('My clock is on your shelf')).toBeVisible();
  expect(server.books.find(9)).toMatchObject({ title: 'My clock', cover: null });
  await expect(page.getByRole('link', { name: /^Books/ })).toContainText('7');
});

test('books: another match can be chosen, and Cancel takes the book off again', async ({
  page,
}) => {
  const server = await openShelf(page);
  server.books.answers('none');
  await page.getByRole('button', { name: 'Add a book' }).click();
  const dialog = page.getByRole('dialog', { name: 'Add a book' });
  await dialog.getByLabel('Book file').setInputFiles({ ...FILE, buffer: Buffer.from('PK') });
  await expect(dialog).toContainText('Open Library has no sure match');
  await dialog.getByRole('button', { name: 'Search Open Library' }).click();
  await dialog.getByRole('button', { name: 'Search', exact: true }).click();
  await dialog.getByRole('button', { name: /^The Slow Clock/ }).click();
  await expect(dialog.getByLabel('Author', { exact: true })).toHaveValue('Ada Finch');
  await dialog.getByRole('button', { name: 'Cancel' }).click();
  await expect(page.getByText('The Slow Clock was not added')).toBeVisible();
  await expect(page.getByRole('link', { name: /^Books/ })).toBeVisible();
  await page.getByRole('button', { name: 'Undo' }).click();
  expect(server.books.find(9)).toBeDefined();

  // Open Library out of reach is no reason not to have the book.
  server.books.answers('down');
  await page.getByRole('button', { name: 'Add a book' }).click();
  await dialog.getByLabel('Book file').setInputFiles({ ...FILE, buffer: Buffer.from('PK') });
  await expect(dialog).toContainText('Open Library could not be asked');
  await expect(dialog.getByRole('button', { name: 'Add to Books' })).toBeEnabled();
});

test('books: details, with a rating, a shelf, and removing with Undo', async ({ page }) => {
  const server = await openShelf(page);
  await page.getByRole('button', { name: 'Details', exact: true }).click();
  const dialog = page.getByRole('dialog', { name: 'Book' });
  await expect(dialog).toContainText('Description from Open Library');
  await expect(page).toHaveScreenshot('book-details-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  await dialog.getByRole('button', { name: 'Refresh details' }).click();
  await expect(dialog).toContainText('The Slow Hours, 2');
  await expect(page.getByText('Details refreshed')).toBeAttached();
  await dialog.getByRole('button', { name: '4 of 5' }).click();
  await expect(dialog.getByRole('button', { name: '4 of 5' })).toHaveAttribute(
    'aria-pressed',
    'true',
  );
  await dialog.getByRole('button', { name: 'Finished' }).click();
  await expect.poll(() => server.books.find(1)).toMatchObject({ rating: 4, shelf: 'done' });
  await dialog.getByRole('button', { name: 'Remove book' }).click();
  await expect(page.getByRole('link', { name: 'Open The Slow Clock' })).toHaveCount(0);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(page.getByRole('link', { name: 'Open The Slow Clock' })).toBeVisible();
  expect(server.books.find(1)).toBeDefined();
});

for (const [name, theme, width] of [
  ['dark', 'Dark', 1280],
  ['light', 'Light', 1280],
  ['dark-920', 'Dark', 920],
] as const) {
  test(`an open book: ${name}`, async ({ page }) => {
    await page.setViewportSize({ width, height: 800 });
    await openBook(page, theme);
    await expect(page).toHaveScreenshot(`book-${name}.png`);
    expect(await axeFailures(page)).toEqual([]);
  });
}

test('an open book: pages turn, and the place is kept', async ({ page }) => {
  const server = await openBook(page);
  await expect(page.getByRole('button', { name: 'Previous page' })).toBeDisabled();
  await page.keyboard.press('ArrowRight');
  // The bars go while reading, and come back when the pointer goes to them.
  const bar = page.locator('main header');
  await expect(bar).toHaveAttribute('inert', '');
  await expect.poll(() => server.books.find(1)?.at).toBeGreaterThan(0);
  const kept = server.books.find(1)?.at;
  await expect(page).toHaveScreenshot('book-quiet-dark.png');
  await page.mouse.move(600, 200);
  await page.mouse.move(600, 10);
  await expect(bar).not.toHaveAttribute('inert', '');

  // Opened again, it is where it was left.
  await page.reload();
  await expect(footOf(page)).not.toHaveText(/^Page 1 /);
  const left = await pageNow(page);
  // To the end and back to the start, and no page is skipped or shown twice.
  const next = page.getByRole('button', { name: 'Next page' });
  let last = left;
  while (await next.isEnabled()) {
    await next.click();
    await page.mouse.move(600, 10);
    const now = await pageNow(page);
    expect(now).toBeGreaterThanOrEqual(last);
    last = now;
  }
  await expect(page.getByRole('heading', { level: 2, name: 'Notes' })).toBeVisible();
  await expect.poll(() => server.books.find(1)?.at).not.toBe(kept);
  for (
    let n = 0;
    n < 40 && (await page.getByRole('button', { name: 'Previous page' }).isEnabled());
    n++
  ) {
    await page.keyboard.press('ArrowLeft');
  }
  await expect(page.getByRole('heading', { level: 2, name: 'The hall' })).toBeVisible();

  await page.keyboard.press('Escape');
  await expect(page).toHaveURL(/\/books$/);
});

test('an open book: contents, a note and the way back', async ({ page }) => {
  await openBook(page);
  await page.keyboard.press('c');
  const panel = page.getByRole('complementary', { name: 'Contents' });
  await expect(panel.getByRole('button', { name: /^The hall/ })).toHaveAttribute(
    'aria-current',
    'location',
  );
  await expect(page).toHaveScreenshot('book-contents-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  await panel.getByRole('button', { name: /^Eleven minutes/ }).click();
  await expect(page.getByRole('heading', { level: 2, name: 'Eleven minutes' })).toBeVisible();
  await page.getByRole('button', { name: 'Back to page 1' }).click();
  await expect(page.getByRole('heading', { level: 2, name: 'The hall' })).toBeVisible();
  // The mark of a note leads to the note.
  await page.getByRole('link', { name: '1', exact: true }).click();
  await expect(page.getByText('The hand was her own.')).toBeVisible();
  await expect(page.getByRole('button', { name: 'Back to page 1' })).toBeVisible();
});

test('an open book: every button is in reach beside a panel in the narrowest window', async ({
  page,
}) => {
  await page.setViewportSize({ width: 920, height: 800 });
  await openBook(page);
  await page.keyboard.press('b');
  await page.keyboard.press('a');
  await expect(page.getByRole('complementary', { name: 'Ask about this book' })).toBeVisible();
  const [bar, first, last] = await Promise.all([
    page.locator('main header').boundingBox(),
    page.getByRole('link', { name: 'Books', exact: true }).boundingBox(),
    page.getByRole('button', { name: 'Bookmarked' }).boundingBox(),
  ]);
  expect(first?.x).toBeGreaterThanOrEqual(bar?.x ?? 0);
  expect((last?.x ?? 0) + (last?.width ?? 0)).toBeLessThanOrEqual(
    (bar?.x ?? 0) + (bar?.width ?? 0),
  );
  await expect(page).toHaveScreenshot('book-panel-920.png');
});

test('an open book: bookmarks', async ({ page }) => {
  const server = await openBook(page);
  await page.keyboard.press('b');
  await expect(page.getByRole('button', { name: 'Bookmarked' })).toBeVisible();
  await page.keyboard.press('c');
  const panel = page.getByRole('complementary', { name: 'Contents' });
  await panel.getByRole('button', { name: /^Bookmarks/ }).click();
  await panel.getByRole('button', { name: /^Eleven|^The hall/ }).waitFor();
  await panel.getByRole('button', { name: 'Remove the bookmark on page 1' }).click();
  await expect(panel).toContainText('No bookmarks yet');
  expect(server.books.find(1)?.bookmarks).toEqual([]);
});

test('an open book: a search leads to the words and marks them', async ({ page }) => {
  await openBook(page);
  await page.keyboard.press('f');
  const box = page.getByRole('searchbox', { name: 'Search this book' });
  await expect(box).toBeFocused();
  await box.fill('her own');
  const panel = page.getByRole('complementary', { name: 'Search this book' });
  await expect(panel.getByText('1 place', { exact: true })).toBeVisible();
  await panel.getByRole('button', { name: /her own/ }).click();
  await expect(page.locator('main [lang] mark')).toHaveText('her own');
  await expect(page).toHaveScreenshot('book-search-dark.png');
  expect(await axeFailures(page)).toEqual([]);
});

test('an open book: how its text is set, and its page', async ({ page }) => {
  await openBook(page);
  await page.keyboard.press('ArrowRight');
  await page.keyboard.press('t');
  const before = await footOf(page).textContent();
  const choose = (group: string, name: string) =>
    page
      .getByRole('group', { name: group, exact: true })
      .getByRole('button', { name, exact: true });
  for (const [group, name] of [
    ['Size', 'Largest'],
    ['Font', 'Sans'],
    ['Move by', 'Scrolling'],
    ['Page', 'Paper'],
  ] as const) {
    await choose(group, name).click();
    await expect(choose(group, name)).toHaveAttribute('aria-pressed', 'true');
    // The same words are on screen, however they are set.
    await expect(footOf(page)).toHaveText(before ?? '');
  }
  await expect(page).toHaveScreenshot('book-paper-scrolling.png');
  expect(await axeFailures(page)).toEqual([]);
  await choose('Page', 'Black').click();
  await choose('Move by', 'Pages').click();
  await expect(footOf(page)).toHaveText(before ?? '');
  await expect(page).toHaveScreenshot('book-black-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  // Kept for the next book, and for none of the rest of the app.
  await page.reload();
  await expect(page.locator('main')).toHaveAttribute('data-ground', 'black');
});

/** Selects words on the page of an open book with the mouse, as a hand does. */
async function selectIn(page: Page, words: string) {
  const ends = await page.locator('[data-highlight-book]').evaluate((root, wanted) => {
    const walk = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
    for (let node = walk.nextNode(); node; node = walk.nextNode()) {
      const at = node.textContent?.indexOf(wanted) ?? -1;
      if (at < 0) continue;
      const range = document.createRange();
      range.setStart(node, at);
      range.setEnd(node, at + wanted.length);
      const boxes = [...range.getClientRects()];
      const [first, last] = [boxes[0], boxes.at(-1)];
      if (!first || !last || first.left < 0 || first.left > window.innerWidth) continue;
      return [first.left, first.top + first.height / 2, last.right, last.top + last.height / 2];
    }
    return null;
  }, words);
  const [x = 0, y = 0, toX = 0, toY = 0] = ends ?? [];
  await page.mouse.move(x + 0.5, y);
  await page.mouse.down();
  await page.mouse.move((x + toX) / 2, toY);
  await page.mouse.move(toX, toY);
  await page.mouse.up();
}

test('an open book: words are highlighted, noted and coloured', async ({ page }) => {
  await openBook(page);
  await selectIn(page, 'folded paper');
  // No Fact check in a book.
  await expect(page.getByRole('button', { name: 'Fact check' })).toHaveCount(0);
  await page.getByRole('button', { name: 'Note', exact: true }).click();
  const card = page.getByRole('dialog', { name: 'Highlight' });
  await expect(card.getByLabel('Note')).toBeFocused();
  await page.keyboard.type('Whose hand?');
  await card.getByRole('button', { name: 'Violet' }).click();
  await expect(card.getByRole('button', { name: 'Violet' })).toHaveAttribute(
    'aria-pressed',
    'true',
  );
  expect(await axeFailures(page)).toEqual([]);
  await expect(page).toHaveScreenshot('book-note-dark.png');
  await card.getByRole('button', { name: 'Save note' }).click();
  await expect(card).toHaveCount(0);
  await expect(page.locator('mark.bg-mark-violet')).toHaveText('folded paper');

  // The next is made in the colour last picked, by its key.
  await selectIn(page, 'eleven minutes behind');
  await page.keyboard.press('h');
  await expect(page.locator('mark.bg-mark-violet')).toHaveCount(2);
  await page.keyboard.press('n');
  const panel = page.getByRole('complementary', { name: 'Highlights' });
  await expect(panel.getByRole('listitem')).toHaveCount(2);
  await panel.getByRole('button', { name: 'With a note' }).click();
  await expect(panel.getByRole('listitem')).toHaveText(/folded paperWhose hand\?Page 1/);
  await panel.getByRole('button', { name: 'Blue' }).click();
  await expect(panel).toContainText('Nothing matches this filter.');

  // Among all the highlights it is the book's, not a model's, and leads to its page.
  await page.goto('/highlights');
  await page.getByRole('button', { name: 'In books' }).click();
  await expect(page.getByRole('link', { name: 'The Slow Clock' })).toHaveCount(2);
  await expect(page.getByText('· Ada Finch · Page 1').first()).toBeVisible();
  await expect(page.locator('main').getByText('AI', { exact: true })).toHaveCount(0);
  await expect(page).toHaveScreenshot('highlights-books-dark.png');
  await page.getByRole('link', { name: 'The Slow Clock' }).first().click();
  await expect(page).toHaveURL(/\/books\/1$/);
  await expect(page.locator('mark.bg-mark-violet').first()).toBeVisible();
});

test('an open book: a word is looked up, and Escape puts one thing away at a time', async ({
  page,
}) => {
  await openBook(page);
  await selectIn(page, 'slow');
  await page.getByRole('button', { name: 'Look up' }).click();
  const meaning = page.getByRole('dialog', { name: 'Meaning of slow' });
  await expect(meaning).toContainText('Of a clock: behind.');
  await expect(meaning.getByRole('link', { name: 'From Wiktionary' })).toBeVisible();
  await expect(page).toHaveScreenshot('book-look-up-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  await page.keyboard.press('Escape');
  await expect(meaning).toHaveCount(0);
  await expect(page).toHaveURL(/\/books\/1$/);
  // More than one word has no entry to look up: it can be copied.
  await selectIn(page, 'folded paper');
  await expect(page.getByRole('button', { name: 'Look up' })).toHaveCount(0);
  await expect(page.getByRole('button', { name: 'Copy' })).toBeVisible();
});

test('an open book: a question is answered from what was read, and leads to its page', async ({
  page,
}) => {
  const server = await openBook(page);
  await selectIn(page, 'folded paper');
  await page.getByRole('button', { name: 'Ask about these words' }).click();
  const panel = page.getByRole('complementary', { name: 'Ask about this book' });
  const field = panel.getByRole('textbox', { name: 'Ask about this book' });
  await expect(field).toBeFocused();
  await expect(field).toHaveValue('What does “folded paper” mean here?');
  await page.keyboard.press('Enter');
  await expect(panel.getByText('It is not slow')).toBeVisible();
  const first = server.books.asked();
  expect(first?.upto).toBeGreaterThan(0);
  expect(first?.upto).toBeLessThan(server.books.find(1)?.letters ?? 0);
  await expect(panel).toContainText(/From the book up to page \d/);
  await expect(page).toHaveScreenshot('book-ask-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  // The words it rests on are marked on their page.
  await panel.getByRole('button', { name: /the clock was not slow at all/ }).click();
  await expect(page.locator('[data-highlight-book] mark')).toHaveText(
    'the clock was not slow at all',
  );
  await panel.getByRole('switch', { name: 'No spoilers' }).click();
  await panel.getByRole('button', { name: 'What has happened so far?' }).click();
  await expect(panel).toContainText('From the whole book');
  expect(server.books.asked()?.upto).toBeNull();

  await panel.getByRole('button', { name: 'Remove these questions' }).click();
  await expect(panel.getByText('It is not slow')).toHaveCount(0);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(panel.getByText('It is not slow').first()).toBeVisible();
});

test('an article: a highlight is given another colour', async ({ page }) => {
  await open(page, '/highlights');
  await page.getByRole('group', { name: 'Colour' }).getByRole('button', { name: 'Red' }).click();
  await expect(page.getByText('No highlight here is red.')).toBeVisible();
});

test('your reading: on the shelf and on Today, of one book and of all', async ({ page }) => {
  const server = await openShelf(page);
  const box = page.getByRole('region', { name: 'Your reading' });
  // Nothing has been timed yet: the shelf says what will be here, and Today says nothing.
  await expect(box).toContainText('Read a few pages');
  server.books.fillReading();
  await page.reload();
  await expect(box).toContainText('The Slow Clock');
  await expect(box.locator('dl')).toHaveText(
    /Time read7 minLength6 of 7 pagesPages a minute0\.6Sessions3Average session2 minLeft at your pace3 min/,
  );
  await expect(box).toContainText(
    'Each piece was read in one session. The paler part was not timed.',
  );
  const pieces = box.getByRole('toolbar').getByRole('button');
  await pieces.nth(2).focus();
  await page.keyboard.press('ArrowLeft');
  await expect(pieces.nth(1)).toBeFocused();
  await expect(box).toContainText(/: 1 page in 1 min, from page 3/);
  await expect(page).toHaveScreenshot('books-reading-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  await page.goto('/');
  await expect(box).toBeVisible();
  await box.getByRole('button', { name: 'All books' }).click();
  await expect(box.getByRole('listitem')).toHaveCount(3);
  await expect(box.getByRole('img', { name: 'Finished' })).toBeVisible();
  await expect(box).toContainText('436 pages in 3 books');
  await box.scrollIntoViewIfNeeded();
  await expect(box).toHaveScreenshot('today-reading-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  // A book's name opens it.
  await box.getByRole('link', { name: 'The Slow Clock' }).click();
  await expect(page).toHaveURL(/\/books\/\d+$/);
});

test('your reading: what was read aloud is told apart', async ({ page }) => {
  const server = await openShelf(page);
  server.books.fillReading();
  server.books.listen();
  await page.reload();
  const box = page.getByRole('region', { name: 'Your reading' });
  await expect(box.locator('dl')).toHaveText(
    /Time read7 minLength.*Time listened10 minUsual speed1\.5×Saved by speed5 minPages a minute0\.6Sessions4Average session4 min/,
  );
  await expect(box).toContainText('What you listened to is blue.');
  await expect(
    box.getByRole('button', { name: /: listened to 1 page in 10 min, from page 6/ }),
  ).toBeVisible();
  expect(await axeFailures(page)).toEqual([]);
});

test('an open book: a page counts once it is left, for as long as it was in view', async ({
  page,
}) => {
  const server = await openBook(page);
  const later = async (seconds: number) => {
    await page.clock.setFixedTime(await page.evaluate((s) => Date.now() + s * 1000, seconds));
  };
  const { pagesRead } = server.books;
  await later(40);
  await page.keyboard.press('ArrowRight');
  await expect.poll(() => pagesRead.length).toBe(1);
  expect(pagesRead[0]).toMatchObject({ seconds: 40, start: 0 });
  const { end } = pagesRead[0] as { end: number };
  expect(end).toBeGreaterThan(1000);

  // Elsewhere from the second page: it was looked at, and not read to its end.
  await later(15);
  await page.keyboard.press('c');
  await page
    .getByRole('complementary')
    .getByRole('button', { name: /Eleven minutes/ })
    .click();
  await expect.poll(() => pagesRead.length).toBe(2);
  expect(pagesRead[1]).toEqual({ seconds: 15, start: end, end });

  // Closed, the page on screen is told of too.
  await later(20);
  await page.getByRole('link', { name: 'Books', exact: true }).click();
  await expect.poll(() => pagesRead.length).toBe(3);
  expect(pagesRead[2]).toMatchObject({ seconds: 20 });
});

test('today: a part of the book is in the sitting, and says where it ends', async ({ page }) => {
  await openShelf(page, 'Dark', '/');
  const sitting = page.getByRole('region', { name: 'A sitting' });
  const slab = sitting.getByRole('link', { name: /The Slow Clock/ });
  await expect(slab).toContainText('To the end of The hall');
  await page.mouse.move(0, 0);
  await expect(page).toHaveScreenshot('today-book-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  // Swapped away it stays out, and comes back once the shuffle starts over.
  await sitting.getByRole('button', { name: 'Swap: The Slow Clock' }).click();
  await expect(slab).toHaveCount(0);
  const shuffle = sitting.getByRole('button', { name: 'Shuffle' });
  await expect(async () => {
    await shuffle.click();
    await expect(slab).toHaveCount(1, { timeout: 200 });
  }).toPass();

  await slab.click();
  await expect(page.getByRole('heading', { level: 2, name: 'The hall' })).toBeVisible();
  const notice = page.getByText('That was your sitting');
  await expect(notice).toHaveCount(0);
  await expect(async () => {
    await page.keyboard.press('ArrowRight');
    await expect(notice).toBeVisible({ timeout: 300 });
  }).toPass();
  await expect(page).toHaveScreenshot('book-sitting-end-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  await page.getByRole('link', { name: 'Back to Today' }).click();
  await expect(slab).toContainText('Read');
});

test('today: a sitting left as it was made is still there after its book', async ({ page }) => {
  await openShelf(page, 'Dark', '/');
  const sitting = page.getByRole('region', { name: 'A sitting' });
  const says = sitting.getByRole('status');
  await expect(says).toHaveText('5 items, 40 of 40 minutes');
  await sitting.getByRole('link', { name: /The Slow Clock/ }).click();
  const back = page.getByRole('link', { name: 'Back to Today' });
  await expect(async () => {
    await page.keyboard.press('ArrowRight');
    await expect(back).toBeVisible({ timeout: 300 });
  }).toPass();
  // The pointer brings the bars back, and what it goes to stays where it was.
  const was = await back.boundingBox();
  await page.mouse.move(640, 30);
  await page.mouse.move(640, 60);
  await expect(page.getByRole('link', { name: 'Books', exact: true })).toBeVisible();
  expect(await back.boundingBox()).toEqual(was);
  await back.click();
  await expect(sitting.getByRole('link', { name: /The Slow Clock/ })).toContainText('Read');
  await expect(says).toHaveText('5 items, 40 of 40 minutes');
});

test('books by mail: the address, what went wrong, and what came today', async ({ page }) => {
  const server = await openShelf(page);
  // Not set up: nothing is said of it.
  await page.getByRole('button', { name: 'Add a book' }).click();
  await expect(page.getByRole('dialog')).toContainText('openlibrary.org');
  await expect(page.getByRole('dialog').getByText('Or mail it to')).toHaveCount(0);

  server.books.byMail('letter.epub: This file is not a book Munim can read.');
  await page.reload();
  await expect(page.getByText('Came by mail')).toBeVisible();
  await page.getByRole('button', { name: 'Add a book' }).click();
  const dialog = page.getByRole('dialog');
  await expect(dialog).toContainText('Only mail from me@example.com is taken.');
  await expect(dialog).toContainText('letter.epub: ');
  await expect(page).toHaveScreenshot('books-mail-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  await page.goto('/');
  const fresh = page.getByRole('region', { name: 'New since yesterday' });
  await expect(fresh.getByRole('button', { name: /Gitanjali/ })).toContainText('by mail');
  await fresh.scrollIntoViewIfNeeded();
  await expect(fresh).toHaveScreenshot('today-mailed-dark.png');
  await fresh.getByRole('button', { name: /Gitanjali/ }).click();
  await expect(page.getByRole('dialog', { name: 'Book' })).toContainText('Gitanjali');
});

test('connections: the addresses books are mailed to and from', async ({ page }) => {
  const server = await open(page, '/connections');
  const card = page.getByRole('region', { name: 'Books by mail' });
  const manage = page.getByRole('button', { name: /books by mail$/ });
  await manage.click();
  await expect(card).toContainText('needs a Resend key');
  server.books.canMail();
  await page.reload();
  await manage.click();
  const [to, from] = [card.getByLabel('Address for books'), card.getByLabel('Addresses you send')];
  await expect(to).toHaveAttribute('placeholder', 'book@news.example.com');
  await to.fill('book@news.example.com');
  await from.fill('me@example.com, work@example.com');
  await from.press('Enter');
  await expect(page.getByText('Books can now be mailed to book@news.example.com')).toBeAttached();
  await page.reload();
  const row = page.getByRole('row').filter({ hasText: 'Books by mail' });
  await expect(row).toContainText('book@news.example.com');
  await expect(row).toContainText('Connected');
  await manage.click();
  await expect(from).toHaveValue('me@example.com, work@example.com');
  await expect(page).toHaveScreenshot('connections-book-mail-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  // Emptied, it is off.
  await to.fill('');
  await from.fill('');
  await card.getByRole('button', { name: 'Save addresses' }).click();
  await expect(page.getByText('Books by mail is off')).toBeAttached();
});

test('explain: chosen words are said simply once when asked, then simpler, and are kept', async ({
  page,
}) => {
  const id = FAKE_ITEMS[0]?.id ?? 0;
  const sent: unknown[] = [];
  page.on('request', (request) => {
    if (request.method() === 'POST' && /\/(facts|asks)$/.test(request.url()))
      sent.push(request.postDataJSON());
  });
  const server = await open(page, '/stream');
  server.hasChapters(id);
  server.isStillReading(true);
  await page.goto(`/stream?item=${String(id)}`);
  await showRead(page);
  const thread = page.getByRole('complementary', { name: 'Thread' });
  const unit = thread.locator('[data-unit="0"]').first();
  await unit.selectText();
  await page.getByRole('button', { name: 'Explain', exact: true }).click();
  const card = thread.getByRole('region', { name: 'Explanation' });
  await expect(card.getByText('Putting it simply…')).toBeVisible();
  await expect(page).toHaveScreenshot('explain-waiting-dark.png');
  server.isStillReading(false);
  await expect(card.getByText('In simple words')).toBeVisible();
  await expect(card.getByText('Archive', { exact: true })).toBeVisible();
  await expect(page).toHaveScreenshot('explain-done-dark.png');
  expect(await axeFailures(page)).toEqual([]);

  await card.getByRole('button', { name: 'Simpler' }).click();
  await expect(card.getByText(/^Put everything in one place/)).toBeVisible();
  expect(sent).toMatchObject([
    { kind: 'explain', level: 0 },
    { kind: 'explain', level: 1 },
  ]);
  // Asking more is a question the owner reads before it is sent.
  await card.getByRole('button', { name: 'Ask more' }).click();
  await expect(card.getByLabel('Ask about these words')).toHaveValue(
    /^What does “.*” mean here\?$/,
  );
  expect(sent).toHaveLength(2);
  await page.keyboard.press('Escape');
  await expect(card).toHaveCount(0);

  // One sign for the words, which opens what was kept. In light too.
  await page.addInitScript(() => {
    localStorage.setItem('munim.theme', JSON.stringify({ theme: 'Light' }));
  });
  await page.reload();
  const sign = thread.getByRole('button', { name: /^Explanation:/ });
  await expect(sign).toHaveCount(1);
  await sign.click();
  await expect(card.getByText('In simple words')).toBeVisible();
  await expect(page).toHaveScreenshot('explain-done-light.png');
  expect(await axeFailures(page)).toEqual([]);
  expect(sent).toHaveLength(2);
});

test('explain: with no model it says so; in a book it opens at the words and leaves no sign', async ({
  page,
}) => {
  const id = FAKE_ITEMS[0]?.id ?? 0;
  const server = await open(page, '/stream');
  server.hasNoModel('explain');
  await page.goto(`/stream?item=${String(id)}`);
  await showRead(page);
  const thread = page.getByRole('complementary', { name: 'Thread' });
  await thread.locator('[data-unit="0"]').first().selectText();
  await page.getByRole('button', { name: 'Explain', exact: true }).click();
  await expect(thread.getByText('Choose one for Explain under AI.')).toBeVisible();

  await openBook(page);
  await selectIn(page, 'folded paper');
  await page.getByRole('button', { name: 'Explain', exact: true }).click();
  const card = page.getByRole('region', { name: 'Explanation' });
  await expect(card.getByText('The clock was a little behind the real time.')).toBeVisible();
  await expect(page).toHaveScreenshot('book-explain-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  await card.getByRole('button', { name: 'Simpler' }).click();
  await expect(card.getByText('It ran a bit late.')).toBeVisible();
  await card.getByRole('button', { name: 'Ask more' }).click();
  const panel = page.getByRole('complementary', { name: 'Ask about this book' });
  await expect(panel.getByRole('textbox', { name: 'Ask about this book' })).toHaveValue(
    'What does “folded paper” mean here?',
  );
  await expect(card).toHaveCount(0);
});

test('continue reading: what is begun is listed and on Today, and can be finished or put back', async ({
  page,
}) => {
  const long = FAKE_ITEMS.find((item) => item.title.startsWith('SQLite'));
  const server = await open(page, '/today');
  server.hasChapters(long?.id ?? 0);
  server.readSoFar(long?.id ?? 0, 0.4);
  await page.reload();
  const today = page.getByRole('region', { name: 'Continue reading' });
  await expect(today.getByRole('link', { name: /^SQLite/ })).toBeVisible();
  await expect(page).toHaveScreenshot('today-continue-dark.png');
  await today.getByRole('link', { name: 'See all' }).click();
  await expect(page).toHaveURL(/\/continue$/);
  const row = page.getByRole('row', { name: /SQLite/ });
  await expect(row).toContainText('min left');
  await expect(page).toHaveScreenshot('continue-dark.png');
  expect(await axeFailures(page)).toEqual([]);
  await row.getByRole('button', { name: /^Finished/ }).click();
  await expect(row).toHaveCount(0);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(row).toBeVisible();
  await row.getByRole('link').click();
  await expect(page).toHaveURL(new RegExp(`item=${String(long?.id ?? 0)}`));
});
