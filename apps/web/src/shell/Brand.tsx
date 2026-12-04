import icon from '../assets/icon.png';

/** The app's icon, the same one the iPhone app has (owner's request, 2026-12-04), and the wordmark. */
export function Brand() {
  return (
    <div className="flex items-center gap-8">
      <img src={icon} alt="" className="size-20 rounded-5" />
      <span className="text-brand font-semibold">Munim</span>
    </div>
  );
}
