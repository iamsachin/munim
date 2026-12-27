import { execSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { fileURLToPath } from 'node:url';
import type { AddressInfo } from 'node:net';
import { expect, test, type Page } from '@playwright/test';

/*
 * The one test that runs the web app against the real server: a fresh install, through set-up,
 * a second browser, locking, the wrong-passphrase limit, settings and the admin. The server is
 * started on an empty database by playwright.config.ts. One test, because every step builds on
 * the state the one before it left on the server.
 */

const PASSPHRASE = 'four unrelated words';
const NEW_PASSPHRASE = 'a brand new phrase';
const FIREFOX = 'Mozilla/5.0 (X11; Linux x86_64; rv:140.0) Gecko/20100101 Firefox/140.0';

/** Stands in for the wait passing: clears the server's count of wrong passphrases. */
function forgetWrongPassphrases() {
  execSync(
    'MUNIM_DEBUG=1 MUNIM_DB_NAME=munim_e2e uv run python manage.py shell -c ' +
      '"from account.models import Throttle; Throttle.objects.all().delete()"',
    { cwd: '../server', stdio: 'ignore' },
  );
}

const FEED = `<?xml version="1.0"?>
<rss version="2.0"><channel>
  <title>Low Tech Notes</title><link>https://lowtech.example/</link>
  <item><title>A year of running my own feed reader</title>
    <link>https://lowtech.example/year</link><guid>year</guid>
    <pubDate>Sat, 14 Nov 2026 06:00:00 GMT</pubDate>
    <description><![CDATA[<p>I started the year with <b>130 feeds</b>.</p>
      <script>document.title = 'hacked'</script><p>By March it was a second inbox.</p>
      <img src="http://SITE/pic.png" alt="The reader on a small screen" onerror="document.title = 'hacked'">
      <img src="http://SITE/missing.png" alt="A chart that is gone">]]></description>
  </item>
  <item><title>Reading in the evening</title>
    <link>https://lowtech.example/evening</link><guid>evening</guid>
    <pubDate>Fri, 13 Nov 2026 20:00:00 GMT</pubDate>
    <description>A short case for reading once a day.</description>
  </item>
</channel></rss>`;

/** A web site on this machine with one feed and one ordinary page, for the server to fetch. */
async function feedSite() {
  const site = createServer((request, response) => {
    if (request.url === '/pic.png') {
      response.writeHead(200, { 'Content-Type': 'image/png' });
      response.end(readFileSync(new URL('./sample.png', import.meta.url)));
    } else if (request.url === '/missing.png') {
      response.writeHead(404);
      response.end();
    } else {
      const isFeed = request.url === '/feed.xml';
      response.writeHead(200, { 'Content-Type': isFeed ? 'application/rss+xml' : 'text/html' });
      response.end(
        isFeed
          ? FEED.replaceAll('SITE', request.headers.host ?? '')
          : '<html><body>Just a page</body></html>',
      );
    }
  });
  await new Promise<void>((resolve) => site.listen(0, '127.0.0.1', resolve));
  const { port } = site.address() as AddressInfo;
  return { url: `http://127.0.0.1:${String(port)}`, close: () => site.close() };
}

const heading = (page: Page, name: string) => page.getByRole('heading', { name });

async function enter(page: Page, passphrase: string, button: string) {
  const field = page.getByLabel('Passphrase');
  await field.fill(passphrase);
  await page.getByRole('button', { name: button }).click();
}

test('a fresh install, from set-up to the admin, against the real server', async ({
  page,
  browser,
}) => {
  test.setTimeout(120_000);

  await test.step('a fresh install asks for a passphrase and opens', async () => {
    await page.goto('/saved');
    await expect(heading(page, 'Set a passphrase')).toBeVisible();
    await page.getByLabel('Passphrase', { exact: true }).fill(PASSPHRASE);
    await page.getByLabel('Repeat passphrase').fill(PASSPHRASE);
    await page.getByRole('button', { name: 'Create and open Munim' }).click();
    await expect(heading(page, 'Saved')).toBeVisible();
    // The session is a cookie from the server: a reload stays signed in.
    await page.reload();
    await expect(heading(page, 'Saved')).toBeVisible();
  });

  const other = await (await browser.newContext({ userAgent: FIREFOX })).newPage();

  await test.step('a second browser must sign in, and appears in the device list', async () => {
    await other.goto('/');
    await expect(heading(other, 'Sign in')).toBeVisible();
    await enter(other, 'not the passphrase', 'Sign in');
    await expect(other.getByRole('alert')).toHaveText('That passphrase is not right.');
    await enter(other, PASSPHRASE, 'Sign in');
    await expect(heading(other, 'Today')).toBeVisible();

    await page.goto('/settings');
    await expect(page.getByText('This device · Active now')).toBeVisible();
    await expect(page.getByText('Firefox on Linux')).toBeVisible();
  });

  await test.step('revoking the second browser signs it out', async () => {
    await page.getByRole('button', { name: 'Sign out Firefox on Linux' }).click();
    await expect(page.getByText('Firefox on Linux')).toHaveCount(0);
    await other.reload();
    await expect(heading(other, 'Sign in')).toBeVisible();
  });

  await test.step('the lock is held by the server, not the page', async () => {
    await page.getByRole('button', { name: 'Lock now' }).click();
    await expect(heading(page, 'Locked')).toBeVisible();
    await page.reload();
    await expect(heading(page, 'Locked')).toBeVisible();
  });

  await test.step('three wrong passphrases make even the right one wait', async () => {
    const field = page.getByLabel('Passphrase');
    for (let i = 0; i < 3; i++) {
      await enter(page, `wrong guess ${String(i)}`, 'Unlock');
      await expect(field).toHaveValue('');
      await expect(page.getByRole('alert')).toHaveText('That passphrase is not right.');
    }
    await enter(page, PASSPHRASE, 'Unlock');
    await expect(page.getByRole('alert')).toHaveText(
      /^Too many attempts\. Try again in \d+ seconds\.$/,
    );
    await expect(page.getByRole('button', { name: 'Unlock' })).toBeDisabled();
    // The limit is the server's, not this page's: it is still there after a reload. It is this
    // session's own count, so that guesses elsewhere cannot keep the owner from unlocking.
    await page.reload();
    await enter(page, PASSPHRASE, 'Unlock');
    await expect(page.getByRole('alert')).toHaveText(/^Too many attempts/);

    forgetWrongPassphrases();
    await page.reload();
    await enter(page, PASSPHRASE, 'Unlock');
    await expect(heading(page, 'Security and settings')).toBeVisible();
    // What was asked for behind the lock is asked for again.
    await expect(page.getByRole('region', { name: 'Books by mail' })).toContainText('Resend key');
  });

  await test.step('the idle lock setting is kept by the server', async () => {
    const times = page.getByRole('group', { name: 'Lock after' });
    await times.getByRole('button', { name: '1 hour' }).click();
    await expect(page.getByText('After 1 hour without activity')).toBeVisible();
    await page.reload();
    await expect(page.getByText('After 1 hour without activity')).toBeVisible();
    await expect(times.getByRole('button', { name: '1 hour' })).toHaveAttribute(
      'aria-pressed',
      'true',
    );
  });

  await test.step('changing the passphrase: the old one stops working', async () => {
    await page.getByRole('button', { name: 'Change' }).click();
    await page.getByLabel('Current passphrase').fill('not my passphrase');
    await page.getByLabel('New passphrase', { exact: true }).fill(NEW_PASSPHRASE);
    await page.getByLabel('Repeat new passphrase').fill(NEW_PASSPHRASE);
    await page.getByRole('button', { name: 'Save passphrase' }).click();
    await expect(page.getByRole('alert')).toHaveText('The current passphrase is not right.');
    // A wrong current passphrase must not sign this browser out.
    await expect(heading(page, 'Security and settings')).toBeVisible();

    await page.getByLabel('Current passphrase').fill(PASSPHRASE);
    await page.getByRole('button', { name: 'Save passphrase' }).click();
    await expect(page.getByRole('status')).toHaveText(/Passphrase changed/);
    await expect(page.getByText('This device · Active now')).toBeVisible();

    forgetWrongPassphrases();
    await page.getByRole('button', { name: 'Sign out', exact: true }).click();
    await expect(heading(page, 'Sign in')).toBeVisible();
    await enter(page, PASSPHRASE, 'Sign in');
    await expect(page.getByRole('alert')).toHaveText('That passphrase is not right.');
    await enter(page, NEW_PASSPHRASE, 'Sign in');
    await expect(heading(page, 'Security and settings')).toBeVisible();
  });

  await test.step('a feed is fetched by the server, stored, and read as plain text', async () => {
    const site = await feedSite();
    try {
      await page.goto('/rss');
      await expect(page.getByText('No feeds yet. Add one below.')).toBeVisible();
      const field = page.getByLabel('Feed URL');

      await field.fill(`${site.url}/a-page`);
      await page.getByRole('button', { name: 'Add feed' }).click();
      await expect(page.getByRole('alert')).toHaveText('That address is not an RSS or Atom feed.');

      await field.fill(`${site.url}/feed.xml`);
      await page.getByRole('button', { name: 'Add feed' }).click();
      await expect(page.getByRole('button', { name: /^Low Tech Notes/ })).toBeVisible();
      await expect(heading(page, 'A year of running my own feed reader')).toBeVisible();
      await expect(page.getByRole('link', { name: /^RSS/ })).toHaveText(/2$/);
      // The feed's HTML arrives as blocks of text: its script and its handlers never run.
      // In the article itself: its row in the list says how it begins, in the same words,
      // and a check that either satisfies passed or failed by which was drawn first (found
      // 2026-12-10, one full run in three).
      const text = page.locator('article');
      await expect(text.getByText('I started the year with 130 feeds.')).toBeVisible();
      await expect(text.getByText('By March it was a second inbox.')).toBeVisible();
      // Its image comes through Munim's server, never straight from the site that published it.
      const picture = page.getByRole('img', { name: 'The reader on a small screen' });
      await expect(picture).toHaveAttribute('src', /^\/api\/items\/\d+\/images\/0$/);
      await expect
        .poll(() => picture.evaluate((img: HTMLImageElement) => img.naturalWidth))
        .toBe(320);
      await expect(
        page.getByText('An image could not be loaded: A chart that is gone'),
      ).toBeVisible();
      await expect(page).toHaveTitle('RSS · Munim');
      await expect(page.getByRole('link', { name: 'Open original' })).toHaveAttribute(
        'href',
        'https://lowtech.example/year',
      );

      await page.getByRole('button', { name: /Reading in the evening/ }).click();
      await expect(page.locator('article').getByText('A short case for reading')).toBeVisible();
      // Its row says how it begins too, so the text alone does not show the server has
      // answered: the row is no longer bold once it has marked the article read.
      await expect(
        page.getByRole('button', { name: /Reading in the evening/ }).locator('.font-semibold'),
      ).toHaveCount(0);

      // Stored on the server: still there after a reload, with the site that served it gone.
      site.close();
      await page.reload();
      await expect(heading(page, 'A year of running my own feed reader')).toBeVisible();

      // A highlight is kept by where it is, so it can run from plain text into bold. "with 130
      // feeds" starts in one run of the paragraph and ends in the next.
      await expect(page.getByText('130 feeds', { exact: true })).toBeVisible();
      await page.evaluate(() => {
        const bold = [...document.querySelectorAll('article span')].find(
          (span) => span.textContent === '130 feeds',
        );
        const before = bold?.previousSibling;
        if (!bold?.firstChild || !before?.textContent) throw new Error('expected bold text');
        const range = document.createRange();
        range.setStart(before, before.textContent.indexOf('with'));
        range.setEnd(bold.firstChild, '130 feeds'.length);
        getSelection()?.removeAllRanges();
        getSelection()?.addRange(range);
      });
      await page.getByRole('button', { name: 'Highlight', exact: true }).click();
      const marks = page.locator('article mark');
      await expect(marks).toHaveText(['with ', '130 feeds']);
      await expect(page.getByRole('link', { name: /^Highlights/ })).toHaveText(/1$/);
      await page.reload();
      await expect(marks).toHaveText(['with ', '130 feeds']);

      await page.getByRole('link', { name: /^Highlights/ }).click();
      // Waited for: the feed's own list says how the article begins, in the same words.
      await expect(page.getByRole('heading', { level: 1 })).toHaveText('Highlights');
      await expect(page.locator('mark', { hasText: 'with 130 feeds' })).toBeVisible();
      await expect(
        page.getByText('A year of running my own feed reader · Low Tech Notes'),
      ).toBeVisible();
      await page.getByRole('button', { name: /^Add note:/ }).click();
      await page.getByRole('textbox', { name: 'Note' }).fill('That was too many.');
      await page.getByRole('button', { name: 'Save note' }).click();
      await page.reload();
      // Exact: the sample of the Markdown under the list has the same words in it.
      await expect(page.getByText('That was too many.', { exact: true })).toBeVisible();
      await page.getByRole('button', { name: /^Remove:/ }).click();
      await expect(page.getByText('No highlights yet.')).toBeVisible();
      await page.goto('/rss');
      await expect(heading(page, 'A year of running my own feed reader')).toBeVisible();
      await expect(marks).toHaveCount(0);
    } finally {
      site.close();
    }
  });

  await test.step('feed articles are in the stream, unread until opened', async () => {
    await page.goto('/stream');
    const rows = page.getByRole('table', { name: 'Stream' }).getByRole('row');
    await expect(rows).toHaveCount(2); // header + the one not yet read
    await page.getByRole('button', { name: 'All', exact: true }).click();
    await expect(rows).toHaveCount(3); // and the other article
    await expect(page.getByRole('link', { name: /^Stream/ })).toHaveText(/2$/);
    const year = page.getByRole('button', { name: /^A year of running my own feed reader/ });
    const evening = page.getByRole('button', { name: /^Reading in the evening/ });
    // "Reading in the evening" was opened on the RSS screen; the other never was.
    await expect(year).toHaveClass(/font-semibold/);
    await expect(evening).not.toHaveClass(/font-semibold/);

    await page.getByRole('button', { name: 'Unread', exact: true }).click();
    await expect(rows).toHaveCount(2);
    // Opened, it is read, but stays on screen until the filter is left.
    await year.click();
    await expect(year).not.toHaveClass(/font-semibold/);
    await expect(rows).toHaveCount(2);
    await page.getByRole('button', { name: 'All', exact: true }).click();
    await page.getByRole('button', { name: 'Unread', exact: true }).click();
    await expect(page.getByText('Nothing matches this filter.')).toBeVisible();
    // Read state is the server's: still read after a reload.
    await page.reload();
    await page.getByRole('button', { name: 'All', exact: true }).click();
    await expect(year).not.toHaveClass(/font-semibold/);
  });

  await test.step('saving and queueing are kept by the server', async () => {
    const thread = page.getByRole('complementary', { name: 'Thread' });
    // The article itself is read here, as plain text.
    await expect(thread.getByText('I started the year with 130 feeds.')).toBeVisible();
    await expect(thread.getByText('By March it was a second inbox.')).toBeVisible();
    await thread.getByRole('button', { name: 'Save' }).click();
    await expect(thread.getByRole('button', { name: 'Saved' })).toBeVisible();
    await thread.getByRole('button', { name: 'Read later' }).click();
    await expect(thread.getByRole('button', { name: 'In Read later' })).toBeVisible();
    await expect(thread.getByRole('link', { name: 'Open original' })).toHaveAttribute(
      'href',
      'https://lowtech.example/year',
    );

    await page.goto('/saved');
    const saved = page.getByRole('table', { name: 'Saved' }).getByRole('row');
    await expect(saved).toHaveCount(2);
    await expect(saved.nth(1)).toContainText('A year of running my own feed reader');
    await expect(saved.nth(1)).toContainText('Low Tech Notes');
    await expect(saved.nth(1)).toContainText('Full text');

    await page.goto('/later');
    await page.getByRole('button', { name: 'Unread', exact: true }).click();
    await expect(page.getByText('1 item · 1 min')).toBeVisible();
    await page.getByRole('button', { name: /^Remove from list: A year of running/ }).click();
    await expect(page.getByText('The queue is empty.')).toBeVisible();
    await expect(page.getByRole('link', { name: /^Read later/ })).toHaveText(/0$/);
    await expect(page.getByRole('link', { name: /^Saved/ })).toHaveText(/1$/);

    // What was queued and then taken off the queue is not listed on Today.
    await page.goto('/today');
    await expect(page.getByText('The queue is empty.')).toBeVisible();
  });

  await test.step('the admin opens for a signed-in owner, and sends anyone else to sign in', async () => {
    await page.goto('/admin/');
    await expect(heading(page, 'Site administration')).toBeVisible();

    forgetWrongPassphrases();
    await other.goto('/admin/');
    await expect(heading(other, 'Sign in')).toBeVisible();
    await enter(other, NEW_PASSPHRASE, 'Sign in');
    // Having signed in, it goes on to the admin page that was asked for.
    await expect(heading(other, 'Site administration')).toBeVisible();
  });

  await test.step('YouTube setup shows the address of this browser for Google to return to', async () => {
    await page.goto('/connections');
    await page.getByRole('button', { name: 'Set up YouTube' }).click();
    const setup = page.getByRole('region', { name: 'YouTube setup' });
    // Not the server's own address behind the proxy: the session lives at the browser's.
    await expect(setup).toContainText('http://localhost:4173/api/sources/youtube/callback');
    await setup.getByLabel('Client ID').fill('1234567890-madeup.apps.googleusercontent.com');
    await setup.getByLabel('Client secret').fill('a-made-up-client-secret');
    await setup.getByRole('button', { name: 'Save' }).click();
    const connect = page.getByRole('link', { name: 'Connect YouTube' });
    await expect(connect).toBeVisible();
    // The link leads to Google, carrying that same address and asking only to read.
    const start = await page.request.get('/api/sources/youtube/start', { maxRedirects: 0 });
    const google = new URL(start.headers().location ?? '');
    expect(google.origin + google.pathname).toBe('https://accounts.google.com/o/oauth2/v2/auth');
    expect(google.searchParams.get('redirect_uri')).toBe(
      'http://localhost:4173/api/sources/youtube/callback',
    );
    expect(google.searchParams.get('scope')).toBe(
      'https://www.googleapis.com/auth/youtube.readonly',
    );
    // An answer that did not start with this browser's sign-in is refused, and says so.
    await page.goto('/api/sources/youtube/callback?code=made-up&state=made-up');
    await expect(setup.getByRole('status')).toHaveText(
      'That sign-in did not start here. Connect YouTube again.',
    );
  });

  await test.step('a book is added from its file, read, and opened where it was left', async () => {
    // Not asked of the real Open Library by a test.
    await page.route('**/details', (route) =>
      route.fulfill({ status: 502, json: { detail: 'Out of reach.' } }),
    );
    await page.goto('/books');
    await page.getByRole('button', { name: 'Add a book' }).click();
    const file = new URL('./slow-clock.epub', import.meta.url);
    await page.getByLabel('Book file').setInputFiles(fileURLToPath(file));
    await page.getByRole('button', { name: 'Add to Books' }).click();
    await page.getByRole('link', { name: 'Open The Slow Clock' }).click();
    await expect(page.getByRole('heading', { level: 2, name: 'Chapter One' })).toBeVisible();
    await page.keyboard.press('c');
    const kept = page.waitForResponse((r) => r.url().endsWith('/place') && r.ok());
    await page.getByRole('button', { name: /^Chapter Two/ }).click();
    await kept;
    await expect(page.getByRole('heading', { level: 2, name: 'Chapter Two' })).toBeVisible();
    await page.goto('/books');
    await expect(page.getByRole('link', { name: 'Continue reading' })).toBeVisible();
    await page.getByRole('link', { name: 'Continue reading' }).click();
    await expect(page.getByRole('heading', { level: 2, name: 'Chapter Two' })).toBeVisible();
  });

  await test.step('everything can be exported, then deleted with the passphrase', async () => {
    await page.goto('/settings');
    const downloading = page.waitForEvent('download');
    await page.getByRole('link', { name: 'Export everything' }).click();
    const download = await downloading;
    expect(download.suggestedFilename()).toMatch(/^munim-export-\d{4}-\d{2}-\d{2}\.zip$/);
    // A zip, and one that holds the article that was saved.
    const archive = readFileSync(await download.path());
    expect(archive.subarray(0, 2).toString()).toBe('PK');
    expect(archive.includes('saved/')).toBe(true);
    expect(archive.includes('slow-clock.epub')).toBe(true);

    await page.getByRole('button', { name: 'Delete all data' }).click();
    await page.getByLabel('Passphrase to confirm deleting').fill('not the passphrase');
    await page.getByRole('button', { name: 'Delete everything' }).click();
    await expect(page.getByRole('alert')).toHaveText('That passphrase is not right.');
    await expect(page.getByRole('link', { name: /^Saved/ })).toHaveText(/1$/);

    await page.getByLabel('Passphrase to confirm deleting').fill(NEW_PASSPHRASE);
    await page.getByRole('button', { name: 'Delete everything' }).click();
    await expect(page.getByRole('status')).toHaveText('Everything was deleted.');
    await expect(page.getByRole('link', { name: /^Saved/ })).toHaveText(/0$/);
    // Gone on the server, not only from this page; and the owner is still signed in.
    await page.reload();
    await expect(page.getByRole('link', { name: /^Stream/ })).toHaveText(/0$/);
    await page.goto('/rss');
    await expect(page.getByText('No feeds yet. Add one below.')).toBeVisible();
    forgetWrongPassphrases();
  });
});
