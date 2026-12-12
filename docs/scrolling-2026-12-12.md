# Scrolling and thumbnail loading — 0.4.2 (13)

## Evidence

A five-second `sample` of the installed 0.4.1 process captured native scroll handling, layout, drawing, and hit testing against the real 2,497-active-asset library. No automation accessibility traversal was running during this capture. The main thread had 3,329 samples; the card moodboard menu appeared in 278 of them. Each realized card eagerly called `moodboardImageIDs`, filtering and copying the full asset collection twice. This made a small card operation scale with the entire library.

The thumbnail loader created an unbounded detached task per cell and used `NSImage(contentsOf:)`. Reading its representations did not guarantee eager pixel decoding. A disk existence probe also ran on the main actor. The profile additionally captured original GIF/player construction during hover as cards passed beneath the pointer.

## Changes

- Card menus resolve stack-expanded moodboard image IDs when an action is chosen. A revision-aware eligibility set provides cheap menu enablement and preserves image/stack/Trash semantics.
- Grid cards explicitly use their existing Equatable implementation.
- A shared thumbnail loader probes disk and eagerly decodes immutable pixels through the existing ImageIO raster loader, with a 640-pixel limit, four workers, and a 256 MiB memory cache.
- Identical requests share one decode. Cancelled queued cells are removed; already-running decodes finish into the cache. Revisiting a cached card paints on its first frame. Cache keys include the library root, asset ID, and revision.
- GIF/video hover activation waits 450 ms. Scroll-phase tracking suspends previews while scrolling and restarts the delay once idle.

## Validation

`swift test -c release --disable-sandbox`: 103 tests passed. New tests cover real thumbnail downsampling and immediate cache reuse, revision/library separation, bounded workers, coalescing, queued cancellation, and moodboard stack eligibility after edits. Existing hosted grid, drag, scroll target, watched folder, and color checks also passed. These tests establish behavior; they do not measure screen frame rate or guarantee the absence of every possible stall.

Installed the signed 0.4.2 (13) bundle at `/Applications/Atelier.app`; the installed executable checksum matches `dist/Atelier.app`. Verified repeated scrolling through the existing library, populated thumbnails in newly revealed rows, selecting a card and its matching inspector, and the card's moodboard submenu. The library still shows 2,497 active assets and 47 in Trash.

A subsequent 15-second profile during repeated automated scrolling contained no `moodboardImageIDs` calls, only three direct `cardMoodboardMenu` samples, and ImageIO thumbnail decoding on worker stacks. Unlike the baseline, this profile includes accessibility observation, so its total CPU/sample count is not a comparable frame-rate benchmark. It confirms the diagnosed eager full-library menu filtering path is absent during scrolling.
