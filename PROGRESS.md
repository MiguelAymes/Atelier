# Atelier — Progress & Handoff

Last updated: 2026-11-30 (evening session). Working state: `main @ fa1512c`, 39/39 tests green, `dist/Atelier.app` deployed from this commit.

## What this app is

Native macOS Eagle.cool-style asset library. SwiftPM, SwiftUI, no third-party deps. App target `Sources/Atelier`, core in `Sources/AtelierCore`. Build with `bash scripts/build.sh` (ad-hoc signed `dist/Atelier.app`), test with `swift test --disable-sandbox`. Library data: `~/Library/Application Support/Atelier/Library/`. README.md is the long-form spec/validation log. The user also works on this repo in **Codex** — check `git status` and newest files in `~/.codex/sessions/` before acting.

## Session log (2026-11-30)

### Fixed this session

1. **Marquee wiped selection on mouse-up** (`3d26306`) — `onEnded` cleared `marqueeStart` *before* reading `marqueeSelection`, which is `[]` by definition once the start is gone. Now applies selection first, using the final drag location. User-confirmed fixed with a real mouse.
2. **Marquee drag performance** (`fa1512c`, refined in `571f09b`) — three causes addressed: (a) `model.selectedIDs = marqueeSelection` published a *fresh Set on every mouse-move*, re-rendering the whole window per tick even when the selection was unchanged; (b) the live rect lived in `@State` on `LibraryView`, so every tick re-evaluated sidebar/toolbar/cards/inspector; (c) a fast sweep paid one full window rebuild per card *crossing*. Now: publishes only when the set differs, throttled to ~12 Hz during the drag (final selection always exact on release), and the rect lives in `MarqueeGestureState` (own `ObservableObject`) observed only by `MarqueeOverlayRect`. User feedback after throttle: "better but not ideal". **Next lever if still unhappy:** keep the rubber band live but drive card highlights from the local marquee set only during the drag and publish to `model.selectedIDs` once on mouse-up (the pre-documented fallback — guarantees zero window rebuilds mid-drag at the cost of instant highlights).
3. **Marquee auto-scroll past the visible grid** (`f185ab8`) — dragging into the top/bottom 56pt band scrolls the grid under the marquee (speed ramps with edge penetration) and extends the selection through newly revealed cards. Under the hood the marquee moved from viewport to **scroll-content coordinates** (rect pinned to content, not screen), card frames now report in the `gridContent` space (keyboard vertical-nav is now scroll-stable too), scroll tracking via `onScrollGeometryChange`, scrolling via `ScrollPosition` — which **replaced the `ScrollViewReader`** the index scrubber used (don't mix both on one ScrollView). Needs user drag-verify (synthetic drags don't drive SwiftUI). Follow-up `8e9329e`: the overlay is now `.clipped()` to the scroll viewport — the content-pinned rect's top edge legitimately rises above the viewport during downward auto-scroll, and unclipped it rendered across the toolbar (reported as "the rectangle grows up"). Expected look while holding at the bottom edge: a band from the grid's top edge down to the cursor (Finder-style). A mostly-vertical drag makes a narrow rect — that is the true horizontal span.
4. **Ghost heart disc** (`f185ab8`) — the "dark circle in every card's top-right corner" was the favorite badge: the heart's `opacity(0)` sat *before* its `.background(canvas, in: Circle())` in the modifier chain, so the empty disc rendered on every unfavorited card. Whole badge now fades with `isFavorite`. Verified clean in screenshots.
5. **Click outside cards now dismisses selection** (`fa1512c`) — `.onTapGesture` on the grid `ScrollView`; deepest-gesture-wins keeps card taps/slider/scrubber untouched. **Verified via synthetic driver.**
6. **Up/down arrows walk the visual grid** (`fa1512c`) — new `moveSelectionVertical(down:)` using `GridGeometry.verticalNeighbor(of:frames:down:)` over cached `cardFrames`; falls back to list order at grid edges. Left/right remain linear. **Verified via synthetic driver** (top-row col-1 → bottom-row col-1).
7. **"Generate labels & description" ignored multi-selection** (`fa1512c`) — both card context menus passed `ids: [asset.id]`; dragging already had the right pattern (`selectedIDs.contains(asset.id) ? selection : [asset.id]`). Menus now match. This was almost certainly the "thinks but ends up in nothing" report: only one card of the selection ever organized. Note: if Ollama/the analyzer is down, failures surface via `errorMessage` alert + per-asset `analysisError` — worth re-testing with Ollama running.
8. **Dropping cards on a sidebar CATEGORY row now assigns the category** (`fa1512c`) — category rows were the only sidebar rows without an `onDrop`; folders (`fileAssets`) and tags (`tagAssets`) already worked. New `LibraryModel.assignCategory(_:to:)` sets `asset.category` (so the card shows under that category row and in the inspector). **User interpretation note:** the report said "adopting the category in its tags" — implemented as *setting the category field* (that's what the CATEGORIES sidebar counts). If the intent was literally adding it to `asset.tags`, change the `mutate` call to `$0.tags.append(category)` (one line in `assignCategory`). **Needs user drag-verify.**

### Still open / worth doing next

- **Marquee perf**: throttled and isolated but user says "better, not ideal". If the remaining hitch matters, apply the pre-scoped fallback above (local-highlight-during-drag, publish on release). Profiling first would confirm where the remaining cost is (suspects: per-crossing `selected` spring transitions on cards, inspector swap on 0↔1 selection).
- **Search focus mystery**: clicking the search field or ⌘F never produced a typable/focused field during synthetic testing (plain keys like space/arrows/esc all work; sidebar/card clicks work). Could be a real app bug (field not focusable?) or a synthetic-input artifact. Try with a real mouse: click field → type. If it works for a human, fine; if not, the TextField/`@FocusState` wiring needs a look.
- **Verify with a real drag**: auto-scroll at grid edges (should scroll + extend selection through revealed cards), overall marquee feel, category-row drop (toast "Filed N assets under X"), multi-select "Generate labels & description" (with Ollama running).
- Marquee synthetic testing limitation: SwiftUI's `DragGesture` does not recognize the interpolated `CGEventMouseDragged` stream from the driver (clicks/keys do register). Drag-path behaviors (marquee, card-to-row filing) must be human-verified.
- Trash view shows 2,141 items with placeholder thumbnails (imported then trashed en masse, apparently). Fine functionally, but a stress case worth eyeballing for scroll perf.
- Theme propagation bugs from 2026-11-29 were resolved in the pm session (7 commits, baseline `bc08b3a` → `5626294`).

## UI-automation tooling available (macOS permissions already granted)

`~/bin/uidriver` — tiny Swift CGEvent driver (source beside it as `~/bin/uidriver.swift`; original in `/tmp/uidriver/`). Has **Accessibility** granted in System Settings (that grant is per-binary and survives reboots at this stable path — do not rebuild in place without re-checking the grant, and never rely on the `/tmp` copy).

Commands: `window` (prints `<id> <x> <y> <w> <h>` of the Atelier window), `focus`, `click x,y`, `dblclick x,y`, `drag x1,y1 x2,y2`, `key esc|space|left|right|up|down|return|delete`, `cmdkey <keycode> [cmd|shift]`, `type <text>` (unicode — often ignored by SwiftUI, prefer `cmdkey` with ANSI keycodes: a=0 … z=25 etc.).

Workflow that works:
1. `open -a ~/Atelier/dist/Atelier.app` **before every burst** — synthetic events go to the frontmost app; if System Settings/Warp is front, events are lost.
2. `uidriver window` → capture with `/usr/sbin/screencapture -l <id> /tmp/x.png`, downscale `sips -Z 1200`, then read coordinates off the image (vision model, ±5px) and convert: screen = window origin + (image px ÷ (image width ÷ window width)).
3. Re-measure targets immediately before each click — toolbar height changes with selection state, so grid rows shift; stale coordinates click the wrong thing.
4. Verify results from screenshots after each step. `cmp` on two PNGs is only a weak signal (animated WEBP/MP4 cards diff on their own).

Known-broken synthetic paths: `type` (unicode keystrokes), drags (see above), ⌘F. Known-working: clicks, plain keys, esc/space/arrows, window queries.

## Architecture notes for the areas touched

- `LibraryView.swift` (~1,100 lines): `marqueeGesture` / `MarqueeGestureState` / `MarqueeOverlayRect` (marquee), `gridScroll` (grid + key handling + drop destinations), `sidebarCategories` (category rows + their new `onDrop`), `moveSelection` / `moveSelectionVertical`, `AssetCard` at the bottom.
- `GridGeometry` (`AtelierCore`): pure, unit-tested — `startsOnEmptySpace` (frames +2pt tolerance), `selection(in:frames:)` (intersection; degenerate rect → empty), `verticalNeighbor` (same-column preference, horizontal tie-break).
- `AssetDragging.swift`: `UTType.atelierAssets` (`com.aymes.atelier.assets`, JSON `[UUID]`, `.ownProcess` visibility) + `AssetDropDelegate` (internal ids first, then fileURL import fallback). Cards drag via `provider(ids:fileURL:)`.
- `LibraryModel`: `organize(ids:)` queues per-asset analysis; `assignCategory`/`tagAssets`/`fileAssets` are the drop verbs; failures land in `errorMessage` (alert) or per-asset `analysisError`.
