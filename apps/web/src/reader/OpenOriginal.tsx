import { useKeys } from '../shell/keys';
import { useTheme } from '../settings';
import { Kbd } from '../ui/atoms';
import { buttonClass } from '../ui/Button';

/** The way to the open item's own page, which opens at once: beside Read later, and by o. */
export function OpenOriginal({ url }: { url: string }) {
  const { theme } = useTheme();
  useKeys(
    {
      o: () => {
        window.open(url, '_blank', 'noreferrer');
      },
    },
    theme.shortcuts === 'On',
  );
  return (
    <a
      href={url}
      target="_blank"
      rel="noreferrer"
      data-direct
      aria-keyshortcuts="o"
      className={buttonClass()}
    >
      Open original
      <Kbd aria-hidden="true">O</Kbd>
    </a>
  );
}
