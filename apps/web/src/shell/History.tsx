import { useLocation, useNavigate } from 'react-router';
import { Button } from '../ui/Button';

const ARROW = 'block h-lh w-14';

/**
 * Back and forward through the screens and items visited in this tab (owner's request,
 * 2026-12-04), as the browser's own buttons go, for a window that shows none. Where the
 * browser says whether there is anywhere to go, a button with nowhere to go is disabled, and
 * neither ever leaves Munim; where it does not say, both stay enabled.
 */
export function History() {
  const navigate = useNavigate();
  // Drawn again whenever the place changes, which is when what is possible changes.
  useLocation();
  const known = 'navigation' in window ? window.navigation : undefined;
  const arrow = (name: string, by: number, can: boolean | undefined, d: string) => (
    <Button
      aria-label={name}
      title={name}
      disabled={can === false}
      onClick={() => {
        void navigate(by);
      }}
    >
      <svg
        viewBox="0 0 24 24"
        fill="none"
        stroke="currentColor"
        strokeWidth="2"
        strokeLinecap="round"
        strokeLinejoin="round"
        aria-hidden="true"
        className={ARROW}
      >
        <path d={d} />
      </svg>
    </Button>
  );
  return (
    <div role="group" aria-label="History" className="ml-auto flex gap-8 pl-16">
      {arrow('Back', -1, known?.canGoBack, 'M15 5l-7 7 7 7')}
      {arrow('Forward', 1, known?.canGoForward, 'M9 5l7 7-7 7')}
    </div>
  );
}
