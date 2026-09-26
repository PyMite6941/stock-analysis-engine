// Empty dist/ before a build, in a way that actually works on OneDrive.
//
// Vite empties the output directory itself, so this should be redundant — and
// it is, everywhere except here. This repo lives inside a OneDrive folder,
// where Node's recursive remove (fs.rmSync / fs.rm) fails silently against
// files the sync client has open or has virtualised. Vite swallows that, the
// build writes its new hashed bundles alongside the old ones, and nothing
// looks wrong: index.html only ever references the current pair.
//
// The cost is invisible until you package. Every build left its bundle behind,
// so `cap sync` copied 30 dead JS bundles and 10 dead stylesheets into the
// Android assets, and electron-builder did the same into the desktop app —
// 14.4 MB of an APK's 15 MB of web assets was previous builds. Shipping a
// month of build history to phones is the kind of bug that never announces
// itself.
//
// unlinkSync per file does work on OneDrive, hence the manual walk. Then we
// verify, because a delete that fails quietly is exactly what got us here.

import { existsSync, readdirSync, rmdirSync, statSync, unlinkSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const dist = fileURLToPath(new URL("../dist", import.meta.url));

/** Remove a tree depth-first. Returns [filesRemoved, failures]. */
function purge(dir) {
  let removed = 0;
  const failed = [];
  for (const entry of readdirSync(dir)) {
    const path = join(dir, entry);
    let info;
    try {
      info = statSync(path);
    } catch {
      continue;                       // vanished under us; nothing to do
    }
    if (info.isDirectory()) {
      const [n, f] = purge(path);
      removed += n;
      failed.push(...f);
      try {
        rmdirSync(path);
      } catch (e) {
        failed.push(`${path} (${e.code})`);
      }
    } else {
      try {
        unlinkSync(path);
        removed += 1;
      } catch (e) {
        failed.push(`${path} (${e.code})`);
      }
    }
  }
  return [removed, failed];
}

if (!existsSync(dist)) {
  process.exit(0);                    // nothing built yet
}

const [removed, failed] = purge(dist);

if (failed.length) {
  // Not fatal: a stale bundle bloats the package, it does not break it. But it
  // has to be visible, or it goes back to accumulating unnoticed.
  console.warn(`clean-dist: could not remove ${failed.length} path(s):`);
  failed.slice(0, 5).forEach((f) => console.warn(`  ${f}`));
  if (failed.length > 5) console.warn(`  …and ${failed.length - 5} more`);
  console.warn("  Close anything holding them open and rebuild, or the "
             + "packaged apps will carry them.");
} else if (removed) {
  console.log(`clean-dist: removed ${removed} file(s) from a previous build`);
}
