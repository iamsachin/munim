import { useMutation } from '@tanstack/react-query';
import { useRef, useState, type ReactNode } from 'react';
import { Link } from 'react-router';
import { api, reason, type Book, type BookDetail } from '../api/client';
import { say } from '../shell/Undo';
import { SectionLabel } from '../ui/atoms';
import { Button, buttonClass } from '../ui/Button';
import { Chip } from '../ui/Chip';
import { cx } from '../ui/cx';
import { Field, Wrong } from '../ui/Field';
import { Input } from '../ui/Input';
import { Modal } from '../ui/Modal';
import { ErrorState, LoadingRows } from '../ui/States';
import { pagesIn, percent, readingTime, seriesOf } from './book';
import {
  useAddBook,
  useBook,
  useBookDetails,
  useBookMail,
  useBooks,
  useChangeBook,
  useRemoveBook,
} from './bookQueries';
import { Cover } from './Cover';
import { CopyQuote } from './Highlights';

export const SHELVES = { reading: 'Reading', want: 'Want to read', done: 'Finished' } as const;
export const bookPlace = (id: number) => `/books/${String(id)}`;
const DAY = new Intl.DateTimeFormat('en-GB', { day: 'numeric', month: 'long', year: 'numeric' });
const LIST = new Intl.ListFormat('en-GB', { type: 'disjunction' });
const FILES = '.epub,.mobi,.azw3,.azw,.prc';

function Sheet({
  label,
  title,
  wide = false,
  onClose,
  children,
}: {
  label: string;
  title: string;
  wide?: boolean;
  onClose: () => void;
  children: ReactNode;
}) {
  return (
    <Modal label={label} onClose={onClose}>
      <div
        className={cx(
          'flex max-h-full w-full flex-col gap-16 overflow-y-auto rounded-8 border border-line bg-panel p-24',
          wide ? 'max-w-820' : 'max-w-620',
        )}
      >
        <h2 className="text-title font-semibold wrap-anywhere">{title}</h2>
        {children}
      </div>
    </Modal>
  );
}

/** "English" for "en". A code the browser does not know is shown as it is. */
const languageOf = (code: string) => {
  try {
    return new Intl.DisplayNames('en', { type: 'language' }).of(code) ?? code;
  } catch {
    return code;
  }
};

/** Where a book can be mailed to, on an install set up for it, and what became of the last. */
export function MailHere() {
  const { data: mail } = useBookMail();
  if (!mail?.can) return null;
  if (!mail.address) {
    return (
      <p className="text-meta text-mute">
        Books can be mailed to Munim too: choose an address in{' '}
        <Link to="/settings">Security and settings</Link>.
      </p>
    );
  }
  return (
    <div className="flex max-w-[60ch] flex-col items-start gap-8">
      <SectionLabel>Or mail it to</SectionLabel>
      <span className="flex items-center gap-8">
        <span className="font-mono select-all">{mail.address}</span>
        <CopyQuote quote={mail.address} of="the address for books" />
      </span>
      <p className="text-mute">
        Attach the file. Only mail from {LIST.format(mail.senders)} is taken. It is on your shelf
        within about fifteen minutes.
      </p>
      <Wrong>{mail.problem}</Wrong>
    </div>
  );
}

const sizeOf = (bytes: number) =>
  bytes < 1_000_000
    ? `${String(Math.max(1, Math.round(bytes / 1000)))} KB`
    : `${(bytes / 1_000_000).toFixed(1)} MB`;

/** Title, author and cover, and another match at Open Library if this one is wrong. */
function BookFields({
  book,
  action,
  onDone,
  cancel,
  onCancel,
}: {
  book: BookDetail;
  /** The form's own button. */
  action: string;
  onDone: (book: BookDetail) => void;
  cancel: string;
  onCancel: () => void;
}) {
  const [title, setTitle] = useState(book.title);
  const [author, setAuthor] = useState(book.author);
  const [cover, setCover] = useState(book.covers.find((c) => c.src === book.cover)?.cover ?? '');
  const [missing, setMissing] = useState(false);
  const [looking, setLooking] = useState(false);
  const [words, setWords] = useState(`${book.title} ${book.author}`.trim());
  const change = useChangeBook();
  const search = useMutation({ mutationFn: api.bookMatches });
  const choose = useBookDetails();
  const now = { title: title.trim() || 'Untitled', author, cover: null };

  return (
    <div className="flex flex-col gap-24">
      <form
        id="book-fields"
        className="grid grid-cols-[172px_minmax(0,1fr)] gap-24"
        onSubmit={(e) => {
          e.preventDefault();
          setMissing(!title.trim());
          if (!title.trim()) return;
          change.mutate(
            { id: book.id, title: title.trim(), author: author.trim(), cover },
            { onSuccess: onDone },
          );
        }}
      >
        <Cover book={now} src={book.covers.find((c) => c.cover === cover)?.src ?? null} />
        <div className="flex flex-col gap-16">
          <Field label="Title" error={missing && 'Give it a title.'}>
            <Input
              size="md"
              value={title}
              onChange={(e) => {
                setTitle(e.target.value);
              }}
            />
          </Field>
          <Field label="Author">
            <Input
              size="md"
              value={author}
              onChange={(e) => {
                setAuthor(e.target.value);
              }}
            />
          </Field>
          {book.year !== null && <p className="text-mute">First published {book.year}.</p>}
        </div>
      </form>
      {book.covers.length > 1 && (
        <div className="flex flex-col gap-8">
          <SectionLabel as="h3">Cover</SectionLabel>
          <div className="flex gap-16">
            {book.covers.map((one) => (
              <button
                key={one.cover}
                type="button"
                aria-pressed={cover === one.cover}
                onClick={() => {
                  setCover(one.cover);
                }}
                className="group flex w-84 cursor-pointer flex-col gap-8 text-left text-meta text-mute aria-pressed:font-semibold aria-pressed:text-ink"
              >
                <Cover
                  book={now}
                  src={one.src}
                  className="w-full group-aria-pressed:outline-2 group-aria-pressed:outline-offset-2 group-aria-pressed:outline-ink"
                />
                {{ file: 'From the file', found: 'Open Library', '': 'Plain' }[one.cover]}
              </button>
            ))}
          </div>
        </div>
      )}
      {looking && (
        <form
          className="flex flex-col gap-8"
          onSubmit={(e) => {
            e.preventDefault();
            search.mutate(words);
          }}
        >
          <Field
            label="Search Open Library"
            hint="By title, author or ISBN. The words are sent to openlibrary.org."
            error={search.isError && reason(search.error)}
          >
            <Input
              size="md"
              value={words}
              onChange={(e) => {
                setWords(e.target.value);
              }}
            />
          </Field>
          <div>
            <Button type="submit" size="md" disabled={search.isPending}>
              {search.isPending ? 'Searching' : 'Search'}
            </Button>
          </div>
          {search.data?.length === 0 && <p className="text-mute">Nothing there has those words.</p>}
          <div className="flex flex-col">
            {search.data?.map((match) => (
              <button
                key={match.key}
                type="button"
                disabled={choose.isPending}
                onClick={() => {
                  choose.mutate(
                    { id: book.id, key: match.key },
                    {
                      onSuccess: (found) => {
                        setTitle(found.title);
                        setAuthor(found.author);
                        setCover(found.covers.find((c) => c.src === found.cover)?.cover ?? '');
                        setLooking(false);
                      },
                    },
                  );
                }}
                className="flex min-h-36 cursor-pointer items-center gap-8 border-b border-rule px-8 text-left hover:bg-card"
              >
                <span className="min-w-0 flex-1 truncate">
                  <span className="font-semibold">{match.title}</span>
                  <span className="text-mute"> {match.author}</span>
                </span>
                <span className="text-meta text-mute">{match.year}</span>
              </button>
            ))}
          </div>
          <Wrong>{choose.isError && reason(choose.error)}</Wrong>
        </form>
      )}
      <Wrong>{change.isError && reason(change.error)}</Wrong>
      <div className="flex gap-8">
        <Button type="submit" form="book-fields" variant="primary" disabled={change.isPending}>
          {action}
        </Button>
        <Button
          size="md"
          aria-expanded={looking}
          onClick={() => {
            setLooking(!looking);
          }}
        >
          Search Open Library
        </Button>
        <Button size="md" onClick={onCancel}>
          {cancel}
        </Button>
      </div>
    </div>
  );
}

const isKindle = (name: string) => /\.(mobi|azw3?|prc)$/i.test(name);

/**
 * Adds a book: a file is chosen or dropped, read by the server, looked up at Open Library, and
 * shown to be put right. It is on the shelf as soon as it is read; Cancel takes it off again.
 */
export function AddBook({ dropped, onClose }: { dropped?: File; onClose: () => void }) {
  const add = useAddBook();
  const look = useBookDetails();
  const remove = useRemoveBook();
  const shelf = useBooks();
  const input = useRef<HTMLInputElement>(null);
  const [name, setName] = useState('');
  const begun = useRef(false);

  const send = (file: File) => {
    setName(file.name);
    const there = shelf.data?.map((book) => book.id) ?? [];
    add.mutate(file, {
      onSuccess: (book) => {
        // The very same file, there already: nothing is asked and nothing can be cancelled.
        if (there.includes(book.id)) {
          say(`${book.title} is on your shelf already`);
          onClose();
        } else look.mutate({ id: book.id });
      },
    });
  };
  // A file dropped on the shelf is sent as the dialog opens, once.
  const opened = (node: HTMLElement | null) => {
    if (!node || !dropped || begun.current) return;
    begun.current = true;
    send(dropped);
  };

  // As it now is: another match may be chosen, with a title and a cover of its own.
  const book = useBook(add.data?.id).data ?? add.data;
  if (book && (look.isSuccess || look.isError)) {
    const cancel = () => {
      remove(book, `${book.title} was not added`);
      onClose();
    };
    return (
      <Sheet
        label="Add a book"
        title={book.found ? 'Is this the book?' : 'Check its details'}
        onClose={cancel}
      >
        <p className="text-mute">
          {look.isError
            ? `Open Library could not be asked: ${reason(look.error)} What is here is from the file.`
            : book.found
              ? 'Its title and author are from the file. The rest is from Open Library.'
              : 'Open Library has no sure match, so this is what the file says.'}
        </p>
        <BookFields
          book={book}
          action="Add to Books"
          onDone={(done) => {
            say(`${done.title} is on your shelf`);
            onClose();
          }}
          cancel="Cancel"
          onCancel={cancel}
        />
      </Sheet>
    );
  }
  if (add.isPending || look.isPending) {
    const steps = [
      isKindle(name) ? 'Reading the file, and turning it into an EPUB' : 'Reading the file',
      'Looking for its details and cover',
    ];
    return (
      <Sheet label="Add a book" title={`Adding ${name}`} onClose={onClose}>
        <ol role="status" className="flex flex-col gap-8">
          {steps.map((step, n) => {
            const at = add.isPending ? 0 : 1;
            return (
              <li key={step} className={cx('flex gap-8', n > at && 'text-mute')}>
                <span aria-hidden="true" className={cx('w-16', n < at && 'text-ok')}>
                  {n < at ? '✓' : n === at ? '●' : '○'}
                </span>
                {step}
              </li>
            );
          })}
        </ol>
      </Sheet>
    );
  }
  return (
    <Sheet label="Add a book" title="Add a book" onClose={onClose}>
      <span ref={opened} className="contents">
        <Wrong>{add.isError && `${name}: ${reason(add.error)}`}</Wrong>
      </span>
      <input
        ref={input}
        type="file"
        accept={FILES}
        aria-label="Book file"
        className="sr-only"
        tabIndex={-1}
        onChange={(e) => {
          const file = e.target.files?.[0];
          if (file) send(file);
        }}
      />
      <button
        type="button"
        onClick={() => input.current?.click()}
        onDragOver={(e) => {
          e.preventDefault();
        }}
        onDrop={(e) => {
          e.preventDefault();
          const file = e.dataTransfer.files[0];
          if (file) send(file);
        }}
        className="flex cursor-pointer flex-col items-center gap-8 rounded-8 border border-dashed border-dim p-24 text-center hover:border-accent"
      >
        <span className="font-semibold">Drop a file here, or choose one</span>
        <span className="text-mute">EPUB, MOBI or AZW3, up to 100 MB, without copy protection</span>
      </button>
      <p className="text-mute">
        Its title and author, or its ISBN, are sent to openlibrary.org to find a cover and a
        description.
      </p>
      <MailHere />
      <div>
        <Button size="md" onClick={onClose}>
          Cancel
        </Button>
      </div>
    </Sheet>
  );
}

function Stars({ book }: { book: BookDetail }) {
  const change = useChangeBook();
  const rating = change.isPending ? (change.variables.rating ?? book.rating) : book.rating;
  return (
    <div role="group" aria-label="Your rating" className="flex">
      {[1, 2, 3, 4, 5].map((n) => (
        <button
          key={n}
          type="button"
          aria-label={`${String(n)} of 5`}
          aria-pressed={rating === n}
          onClick={() => {
            // The star it has, pressed again, takes the rating away.
            change.mutate({ id: book.id, rating: rating === n ? 0 : n });
          }}
          className={cx(
            'size-28 cursor-pointer text-title',
            n <= rating ? 'text-accent' : 'text-dim',
          )}
        >
          {n <= rating ? '★' : '☆'}
        </button>
      ))}
    </div>
  );
}

export function BookDetails({
  id,
  title,
  onClose,
}: {
  id: number;
  title: string;
  onClose: () => void;
}) {
  const query = useBook(id);
  const change = useChangeBook();
  const refresh = useBookDetails();
  const remove = useRemoveBook();
  const [editing, setEditing] = useState(false);
  const book = query.data;
  if (!book) {
    return (
      <Sheet label="Book" title={title} wide onClose={onClose}>
        {query.isError ? (
          <ErrorState what="the book" onRetry={() => void query.refetch()} />
        ) : (
          <LoadingRows what="the book" />
        )}
      </Sheet>
    );
  }
  if (editing) {
    const done = () => {
      setEditing(false);
    };
    return (
      <Sheet label="Edit details" title="Edit details" onClose={onClose}>
        <BookFields
          book={book}
          action="Save details"
          onDone={done}
          cancel="Cancel"
          onCancel={done}
        />
      </Sheet>
    );
  }
  const facts = [
    ['Series', seriesOf(book)],
    ['Genres', book.genres.join(', ')],
    ['Translator', book.translator],
    ['Publisher', book.publisher],
    ['Language', languageOf(book.language)],
    ['ISBN', book.isbn],
    [
      'Length',
      `${pagesIn(book.letters).toLocaleString('en-US')} pages, about ${readingTime(book.letters)}`,
    ],
    ['File', `${book.format}, ${sizeOf(book.size)}. Added ${DAY.format(new Date(book.added_at))}`],
    ...(book.finished_at ? [['Finished', DAY.format(new Date(book.finished_at))]] : []),
  ].filter(([, value]) => value);
  return (
    <Sheet label="Book" title={book.title} wide onClose={onClose}>
      <div className="grid grid-cols-[172px_minmax(0,1fr)] gap-24">
        <Cover book={book} className="self-start" />
        <div className="flex flex-col gap-16">
          <p className="text-mute">{[book.author, book.year].filter(Boolean).join(', ')}</p>
          <Progress book={book} />
          <div className="flex gap-8">
            <Link to={bookPlace(book.id)} className={buttonClass({ variant: 'primary' })}>
              {book.at ? 'Continue reading' : 'Start reading'}
            </Link>
            <Button
              size="md"
              onClick={() => {
                setEditing(true);
              }}
            >
              Edit details
            </Button>
            <Button
              size="md"
              title="Reads the file and asks Open Library again. Your title and author stay."
              disabled={refresh.isPending}
              onClick={() => {
                refresh.mutate(
                  { id: book.id, again: true },
                  {
                    onSuccess: ({ found }) => {
                      say(
                        found
                          ? 'Details refreshed'
                          : 'Refreshed from the file. Open Library has no sure match.',
                      );
                    },
                  },
                );
              }}
            >
              {refresh.isPending ? 'Refreshing' : 'Refresh details'}
            </Button>
          </div>
          <div className="flex flex-col gap-8">
            <SectionLabel as="h3">Shelf</SectionLabel>
            <div className="flex gap-8">
              {Object.entries(SHELVES).map(([shelf, name]) => (
                <Chip
                  key={shelf}
                  on={book.shelf === shelf}
                  onClick={() => {
                    change.mutate({ id: book.id, shelf: shelf as Book['shelf'] });
                  }}
                >
                  {name}
                </Chip>
              ))}
            </div>
          </div>
          <div className="flex flex-col gap-4">
            <SectionLabel as="h3">Your rating</SectionLabel>
            <Stars book={book} />
          </div>
          <Wrong>{change.isError && reason(change.error)}</Wrong>
          <Wrong>
            {refresh.isError &&
              `Open Library could not be asked: ${reason(refresh.error)} What the file says was read again.`}
          </Wrong>
        </div>
      </div>
      {book.about && (
        <div className="flex max-w-[60ch] flex-col gap-4">
          <p className="text-prose leading-prose whitespace-pre-line">{book.about}</p>
          <p className="text-meta text-mute">
            Description from {book.about_in_file ? 'the file' : 'Open Library'}
          </p>
        </div>
      )}
      <dl className="grid grid-cols-[auto_minmax(0,1fr)] gap-x-16 gap-y-4">
        {facts.map(([name, value]) => (
          <div key={name} className="contents">
            <dt className="text-mute">{name}</dt>
            <dd>{value}</dd>
          </div>
        ))}
      </dl>
      <div className="flex gap-8">
        <a
          href={`/api/books/${String(book.id)}/file`}
          download
          className={buttonClass({ size: 'md' })}
        >
          Download the file
        </a>
        <Button size="md" onClick={onClose}>
          Close
        </Button>
        <Button
          size="md"
          danger
          className="ml-auto"
          onClick={() => {
            remove(book);
            onClose();
          }}
        >
          Remove book
        </Button>
      </div>
    </Sheet>
  );
}

/** How far the owner is in a book, as a line and in words. */
export function Progress({ book, bare = false }: { book: Book; bare?: boolean }) {
  const read = percent(book.at, book.letters);
  return (
    <div className="flex max-w-380 flex-col gap-8">
      <span aria-hidden="true" className="block h-4 overflow-hidden rounded-pill bg-line">
        <span className="block h-full bg-accent" style={{ width: read }} />
      </span>
      {!bare && (
        <span className="text-note text-mute">
          {read} · {readingTime(book.letters - book.at)} left
        </span>
      )}
    </div>
  );
}
