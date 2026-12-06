import { useId, useState } from 'react';
import { Link } from 'react-router';
import { Button } from '../ui/Button';
import { Field } from '../ui/Field';
import { focusOnMount, Input } from '../ui/Input';
import { useTags } from './queries';

/** Where a tag's own screen is. */
export const tagPlace = (name: string) => `/tags/${encodeURIComponent(name)}`;

/**
 * The tags of an item or of a highlight, and the way to add one (owner's request, 2026-12-07;
 * not in the handoff). A tag leads to everything under it, and the mark beside it takes it
 * off. Adding is a button until it is pressed, then a field that offers the tags already in
 * use; a tag is kept in lower case, so the server's answer is what is shown.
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
  const [missing, setMissing] = useState(false);

  return (
    <div className="flex flex-wrap items-end gap-8">
      {tags.map((tag) => (
        <span
          key={tag}
          className="inline-flex min-h-28 items-center rounded-pill border border-dim text-sm"
        >
          <Link to={tagPlace(tag)} className="py-4 pr-4 pl-8 text-ink hover:underline">
            {tag}
          </Link>
          <button
            type="button"
            aria-label={`Remove tag ${tag}`}
            className="cursor-pointer self-stretch rounded-r-pill pr-8 pl-4 text-mute hover:text-ink"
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
          noValidate
          className="flex items-end gap-8"
          onSubmit={(e) => {
            e.preventDefault();
            // The button is always live: pressed with nothing typed, it says what is missing.
            if (!typed.trim()) {
              setMissing(true);
              return;
            }
            onChange([...tags, typed]);
            setTyped('');
            setMissing(false);
          }}
        >
          <Field label="Tag" error={missing ? 'Type a tag first.' : ''}>
            <Input
              ref={focusOnMount}
              size="md"
              list={list}
              maxLength={40}
              aria-label={of && `Tag for ${of}`}
              className="w-160"
              value={typed}
              onChange={(e) => {
                setTyped(e.target.value);
                setMissing(false);
              }}
              onKeyDown={(e) => {
                if (e.key === 'Escape') setAdding(false);
              }}
            />
          </Field>
          {/* The tags already in use, which the field offers as it is typed in. */}
          <datalist id={list}>
            {known.data
              ?.filter((tag) => !tags.includes(tag.name))
              .map((tag) => (
                <option key={tag.name} value={tag.name} />
              ))}
          </datalist>
          <Button type="submit" size="md">
            Add tag
          </Button>
          <Button
            size="md"
            onClick={() => {
              setAdding(false);
              setMissing(false);
            }}
          >
            Done
          </Button>
        </form>
      ) : (
        <Button
          aria-label={of && `Add tag to ${of}`}
          onClick={() => {
            setAdding(true);
          }}
        >
          Add tag
        </Button>
      )}
    </div>
  );
}
