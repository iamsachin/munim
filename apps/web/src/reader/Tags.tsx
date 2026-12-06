import { useId, useState } from 'react';
import { Link } from 'react-router';
import { focusOnMount } from '../ui/Input';
import { useTags } from './queries';

/** Where a tag's own screen is. */
export const tagPlace = (name: string) => `/tags/${encodeURIComponent(name)}`;

// A tag, and the two things that stand where a tag would: all one shape. Small (owner's
// request, 2026-12-07); what takes the click is still 28 px tall.
const PILL = 'inline-flex min-h-22 items-center rounded-pill border text-meta';
const TALL = "relative after:absolute after:inset-x-0 after:-inset-y-3 after:content-['']";

/**
 * A tag's colour: one of four, always the same for the same name, so that tags are told apart
 * at a glance (owner's choice, 2026-12-07). The rule is the iPhone's too (`tagTone` there):
 * the name's UTF-16 units added up, and the remainder by four.
 */
const TONES = ['a2', 'a4', 'ok', 'accent'] as const;
export const tagTone = (name: string) => {
  let sum = 0;
  for (let at = 0; at < name.length; at++) sum += name.charCodeAt(at);
  return TONES[sum % TONES.length] ?? 'a2';
};
const LOOK = {
  a2: 'border-a2/40 bg-a2/12 text-a2',
  a4: 'border-a4/40 bg-a4/12 text-a4',
  ok: 'border-ok/40 bg-ok/12 text-ok',
  accent: 'border-accent/40 bg-accent/12 text-accent',
};

/**
 * The tags of an item or of a highlight, and the way to add one (owner's request, 2026-12-07;
 * not in the handoff). A tag leads to everything under it, and the mark beside it takes it
 * off. After them is a pill with a plus: pressed, it is an empty tag to type in, which Enter
 * makes a tag and leaves empty for the next (owner's request the same day, in place of a
 * labelled field with buttons: its shape says what it is). It offers the tags already in
 * use. A tag is kept in lower case, so the server's answer is what is shown.
 */
export function Tags({
  tags,
  of,
  onChange,
}: {
  tags: readonly string[];
  /** What is being tagged, where a screen has several of these, to tell one from another
   * when read aloud. An open item has one, and says nothing more. */
  of?: string;
  onChange: (tags: string[]) => void;
}) {
  const known = useTags();
  const list = useId();
  const [adding, setAdding] = useState(false);
  const [typed, setTyped] = useState('');

  const add = () => {
    if (typed.trim()) onChange([...tags, typed]);
    setTyped('');
  };

  return (
    <div className="flex flex-wrap items-center gap-8">
      {tags.map((tag) => (
        <span key={tag} className={`${PILL} ${LOOK[tagTone(tag)]}`}>
          <Link to={tagPlace(tag)} className={`${TALL} pr-4 pl-8 text-inherit hover:underline`}>
            {tag}
          </Link>
          <button
            type="button"
            aria-label={`Remove tag ${tag}`}
            className={`${TALL} cursor-pointer self-stretch rounded-r-pill pr-8 pl-4 opacity-70 hover:opacity-100`}
            onClick={() => {
              onChange(tags.filter((one) => one !== tag));
            }}
          >
            <span aria-hidden="true">×</span>
          </button>
        </span>
      ))}
      {adding ? (
        <form
          className="inline-flex"
          onSubmit={(e) => {
            e.preventDefault();
            add();
          }}
        >
          <input
            ref={focusOnMount}
            list={list}
            maxLength={40}
            // As wide as what is typed, as a tag is as wide as its name.
            size={Math.max(typed.length + 1, 8)}
            aria-label={of ? `New tag for ${of}` : 'New tag'}
            className={`${PILL} border-accent bg-transparent px-8 text-ink outline-none`}
            value={typed}
            onChange={(e) => {
              setTyped(e.target.value);
            }}
            onKeyDown={(e) => {
              if (e.key === 'Escape') {
                setTyped('');
                setAdding(false);
              }
            }}
            // Left with a name in it, it is a tag; left empty, it is the plus again.
            onBlur={() => {
              add();
              setAdding(false);
            }}
          />
          {/* The tags already in use, which the pill offers as it is typed in. */}
          <datalist id={list}>
            {known.data
              ?.filter((tag) => !tags.includes(tag.name))
              .map((tag) => (
                <option key={tag.name} value={tag.name} />
              ))}
          </datalist>
        </form>
      ) : (
        <button
          type="button"
          aria-label={of ? `Add tag to ${of}` : 'Add tag'}
          title="Add tag"
          className={`${PILL} ${TALL} min-w-22 cursor-pointer justify-center border-dim px-4 text-mute hover:border-ink hover:text-ink`}
          onClick={() => {
            setAdding(true);
          }}
        >
          <span aria-hidden="true">+</span>
        </button>
      )}
    </div>
  );
}
