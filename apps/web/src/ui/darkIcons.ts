/**
 * Whether an icon would be lost on the dark theme: what is drawn in it is dark, and enough of
 * it is see-through that the page shows round it (the New York Times' black letter). A dark
 * square with a light letter in it can be seen as it is. The pixels are red, green, blue and
 * opacity in turn, as a canvas gives them. The iPhone has the same rule (`lostInTheDark`).
 */
export function lostInTheDark(pixels: ArrayLike<number>): boolean {
  let drawn = 0;
  let light = 0;
  for (let i = 0; i + 3 < pixels.length; i += 4) {
    const alpha = (pixels[i + 3] ?? 0) / 255;
    drawn += alpha;
    // Its strongest colour: a plain red can be seen well enough, though it is not light.
    light += alpha * Math.max(pixels[i] ?? 0, pixels[i + 1] ?? 0, pixels[i + 2] ?? 0);
  }
  return drawn > 0 && drawn / (pixels.length / 4) < 0.9 && light / drawn < 90;
}

const SIDE = 16;

/** Marks every site's icon that needs a light square behind it, as it loads, wherever it is
 * shown (owner's request, 2026-12-26). The square itself is in styles.css. */
export function watchIcons() {
  document.addEventListener(
    'load',
    ({ target: img }) => {
      if (!(img instanceof HTMLImageElement) || !/^\/api\/.*icon$/.test(new URL(img.src).pathname))
        return;
      const canvas = document.createElement('canvas');
      canvas.width = canvas.height = SIDE;
      const context = canvas.getContext('2d');
      if (!context) return;
      context.drawImage(img, 0, 0, SIDE, SIDE);
      img.toggleAttribute(
        'data-dark-icon',
        lostInTheDark(context.getImageData(0, 0, SIDE, SIDE).data),
      );
    },
    // An image's load does not bubble, but it is seen on the way down.
    true,
  );
}
