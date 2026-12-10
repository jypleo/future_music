// Build checked-in Flutter/native PNGs from the supplied SVG; requires Node.js + sharp.
const fs = require('node:fs/promises');
const path = require('node:path');
const sharp = require('sharp');
const root = path.resolve(__dirname, '..');
const brand = path.join(root, 'assets/branding');
const ios = path.join(root, 'ios/Runner/Assets.xcassets');
const android = path.join(root, 'android/app/src/main/res');
async function png(svg, width, height, target, opaque = false) {
  await fs.mkdir(path.dirname(target), { recursive: true });
  let image = sharp(Buffer.from(svg), { density: 192 }).resize(Math.round(width), Math.round(height));
  if (opaque) image = image.flatten({ background: '#06070c' });
  await image.png().toFile(target);
}
(async () => {
  const logo = await fs.readFile(path.join(brand, 'logo.svg'), 'utf8');
  const mark = await fs.readFile(path.join(brand, 'mark.svg'), 'utf8');
  const word = await fs.readFile(path.join(brand, 'wordmark.svg'), 'utf8');
  // Android's circular splash/adaptive mask needs padding around the original mark.
  const padded = mark.replace('viewBox="0 0 512 512"', 'viewBox="-86 -86 684 684"');
  for (const scale of [1, 2, 3]) {
    const prefix = scale === 1 ? '' : `${scale}.0x/`;
    await png(mark, 220 * scale, 220 * scale, path.join(brand, prefix, 'mark.png'));
    await png(word, 200 * scale, 31 * scale, path.join(brand, prefix, 'wordmark.png'));
    const suffix = scale === 1 ? '' : `@${scale}x`;
    await png(mark, 220 * scale, 220 * scale, path.join(ios, `LaunchImage.imageset/LaunchImage${suffix}.png`));
    await png(word, 200 * scale, 31 * scale, path.join(ios, `LaunchWordmark.imageset/wordmark${suffix}.png`));
  }
  const icons = JSON.parse(await fs.readFile(path.join(ios, 'AppIcon.appiconset/Contents.json'), 'utf8'));
  const used = new Set();
  for (const icon of icons.images) {
    if (used.has(icon.filename)) continue;
    used.add(icon.filename);
    const size = Math.round(parseFloat(icon.size) * parseFloat(icon.scale));
    await png(logo, size, size, path.join(ios, 'AppIcon.appiconset', icon.filename), true);
  }
  for (const [density, scale] of Object.entries({ mdpi: 1, hdpi: 1.5, xhdpi: 2, xxhdpi: 3, xxxhdpi: 4 })) {
    await png(logo, 48 * scale, 48 * scale, path.join(android, `mipmap-${density}/ic_launcher.png`), true);
    await png(mark, 220 * scale, 220 * scale, path.join(android, `drawable-${density}/launch_mark.png`));
    await png(word, 200 * scale, 31 * scale, path.join(android, `drawable-${density}/launch_wordmark.png`));
    await png(padded, 288 * scale, 288 * scale, path.join(android, `drawable-${density}/splash_icon.png`));
    await png(padded, 108 * scale, 108 * scale, path.join(android, `drawable-${density}/launcher_foreground.png`));
  }
  console.log('Generated Flutter, iOS and Android brand assets.');
})();
