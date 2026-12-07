# Atelier review — 2026-12-03

Atelier has several correctable interaction inconsistencies and a measured scaling problem in sidebar counts.

Ready to ship: yes, with fixes for the reviewed flows. This is a scoped review, not certification of the entire app; no blocking issue was confirmed in the exercised flows.

## Review record

- Reviewer: Codex, single reviewer. Source: current uncommitted workspace and existing `dist/Atelier.app`; no implementation changes made during this review.
- Assumed purposes: Library finds and organizes references; Inspector edits one asset; image viewer inspects an original; Studio compares, culls, and assembles boards.
- Fresh native CUA screenshots and accessibility observations: dark theme, 1720 × 950 capture, Library grid/Inspector, empty search, list preview. Images are in the conversation tool results; they were not archived beside this report. Prior 980/1360 light/dark previews in `dist/InteractionPreviews/` are historical evidence, not fresh coverage.
- Native checks: search typing and empty state, clear search, selection, grid/list switching, Space preview, Escape and Done. Restored grid view and initial selected asset. No metadata, files, AI requests, or library settings were changed for the review.
- Criteria: `/Users/Aymes/.agents/skills/ui-review/references/criteria.md`, especially 7 feedback, 8 recovery, 10 consistency, 11 content, 13 responsiveness. Code and performance findings below are explicitly distinguished from rendered UI findings.
- No lint or accessibility scanner configuration found. `git diff --check` exited 0. `swift build --disable-sandbox -c release` exited 0; compilation warnings remain, including deprecated synchronous AVFoundation APIs.
- Focused suite command: `swift test --disable-sandbox --filter 'AtelierInteractionTests|correctionsCustomOrder|emptySpaceDetection|marqueeSelection|verticalNeighbor|marqueeGestureContract'`, exit 0, 16 passing tests. This was not a full-suite run.
- Temporary isolated audit probe confirmed smart-folder count inconsistency and measured sidebar count evaluation in debug and release. It was removed from the test target after use; source retained as `AuditProbe.swift` here for reproduction. Logs beside this report. It deliberately asserts the observed defect; do not adopt it as a permanent desired-behavior test.

## Should fix

1. **Undo depends on where the action was invoked.** Code-confirmed, criterion 8/10. `Sources/Atelier/LibraryView.swift:1568` adds folders via `mutate`, and `:1575` moves an asset to Trash via `mutate`; these skip `changeAssets` and `registerLibraryUndo`. Toolbar/Inspector Trash uses `trashSelected`, which registers undo. Recovery through Trash remains available, so this is not blocking. Route equivalent actions through the same command methods. Check: folder filing and Trash from context menu each add exactly one undo entry and restore the touched field. No destructive live action was performed to demonstrate this.

2. **List Escape leaves the preview open.** Live-confirmed at 1720 × 950 dark theme, criterion 8/10. Steps: click List view, click the first image, Space, Escape. AX changed from 1 selected to 0 selected while preview title, Fit, Actual Size, and Done remained; screenshot still showed the image overlay. Done closed it. `Sources/Atelier/LibraryView.swift:1021` clears selection unconditionally; grid at `:913` first closes previews. Share the keyboard handling. Check: first Escape closes preview and keeps selection in both modes; a subsequent Escape clears selection.

3. **List rating shortcuts are missing.** Code-confirmed, criterion 10. Grid registers keys 0–5 at `Sources/Atelier/LibraryView.swift:926`; list key handling at `:1019`–`:1025` lacks them despite the shared rating filter tooltip advertising the shortcuts. Reuse shared handling. Check: a selected list asset gets the same 0–5 rating behavior as a grid asset. Live metadata was not changed to test this.

4. **Smart-folder badge disagrees with its contents for tag case variants.** Isolated executable repro, criterion 7/10. `Sources/Atelier/LibraryModel.swift:311` uses case-sensitive `contains`, whereas actual filtering uses case-insensitive `hasTag`. One asset tagged `Render` plus a smart folder filtering `render` produced badge=0, visible=1 in both debug and release. Use one shared predicate for badges and content. Check: badge and visible count both equal 1 for this fixture, including All/Any tag modes.

5. **Sidebar counts scale poorly with library and tag count.** Measured model cost, criterion 13 follow-up; this is not a measured live input latency. `Sources/Atelier/LibraryModel.swift:275` filters the full library separately for every row, recreating `activeAssets` first. Every `TagFilterRow` reads it at `Sources/Atelier/LibraryView.swift:1807`; collapsed folds retain children. A synthetic 10,000-asset/201-tag fixture took **1522, 1532, 1535 ms** in release to compute all tag counts once on the main actor. This benchmark excludes UI layout, and does not mean the user's current 27-asset library takes that long. Build reusable counts in one pass on asset changes; avoid rebuilding them during unrelated UI work. Check: benchmark the same fixture after the change, then measure actual input-to-frame latency with Instruments. Cache invalidation must cover imports, edits, Trash, restore, and analysis results.

## Performance and robustness notes to investigate

6. **Cold thumbnails still do encoding work on the main actor.** Code-confirmed cost path, duration unmeasured. At `Sources/Atelier/LibraryView.swift:2369`, cache insertion evaluates `loaded.tiffRepresentation?.count`. This can force image decoding/encoding and allocate a full TIFF solely to estimate memory cost, after the detached load has returned. Return pixel dimensions/estimated decoded bytes from the image loader; avoid serializing TIFF for accounting. Check cold-cache scroll and import traces before/after. Preserve cache-before-cancellation behavior that fixed disappearing thumbnails.

7. **Full-resolution viewing and board exports can block the UI.** Code-confirmed synchronous paths, no hang duration measured. `Sources/Atelier/ImageViewerView.swift:52` opens the original in a SwiftUI task; `Sources/AtelierCore/BoardExporter.swift:4` is MainActor and reads/draws originals synchronously. `Task.yield()` in `LibraryInteractions.swift:140` does not move export work off that actor. Prepare/decode appropriately sized CGImages away from UI work and keep AppKit-only drawing requirements explicit. Check a large-image board export while selecting, typing, and cancelling. Avoid blindly moving NSImage/AppKit state across isolation boundaries.

8. **Custom sort deliberately retains every card/row.** `AssetGrid.swift` uses a full Layout/VStack and each card installs its own local mouse monitor via `ImmediateClick.swift`. This is a justified correctness tradeoff for drag stability, not a bug by itself. Together they warrant a hosted 1k/10k-asset memory/layout/click benchmark. Retained Layout also measures all children independently for sizing and placement with no layout cache. Optimize only against that profile; do not restore the old lazy reorder path that caused gaps.

9. **Missing images in a board export are silently omitted.** `BoardExporter.draw` skips an item when neither original nor thumbnail loads, while `exportMoodboard` reports success if the file was written. Code-confirmed, failure fixture not run. Preflight missing inputs and show a useful warning or identifiable placeholders. Check a missing original plus missing thumbnail and verify the user cannot mistake the result for a complete export.

## Suggested product and UX work

1. **Search/merge tags.** The current library already exposes many near synonyms (`3D render`, `3D rendering`, `3D Renders`) in a long sidebar. Add tag search, usage counts, and a merge preview with Undo. This solves an observed navigation problem better than more sidebar decoration.
2. **Library health and relinking.** A compact view for missing referenced originals, unavailable volumes, missing thumbnails, and failed analysis, with Locate/Relink/Retry actions. This complements reference imports and silent-export preflight.
3. **Activity drawer.** Consolidate imports, analysis queues, retries, and exports into one inspectable queue with completed/failed totals and per-item causes. Keep the existing inline feedback for immediate actions.
4. **Adjustable sidebar and inspector widths.** At the reviewed wide window, category labels and the inspector's asset name truncate despite substantial center space. Allow resizing, and let the full asset name wrap during inspection. These are product proposals, not a measured minimum-width failure.
5. **Clear filter summary.** A compact active-filter strip, removable chips, result count and one clear action would make combined color/tag/rating searches easier to understand. Preserve the existing empty-state Clear filters action.
6. **Broader Undo/Redo.** Extend the field-specific undo design to renaming, favorite changes, stack operations, and board moves/deletes. First make current promised Undo consistent at every entry point.

## Edge cases not shown

- Fresh minimum-width and light-theme capture; native window resize was not exposed in the available control API.
- VoiceOver traversal, keyboard focus rings throughout the app, modal focus containment, and system Full Keyboard Access variations.
- Failed saves, unavailable/read-only storage, offline providers, cancellation during a large import/export, and a slow volume.
- Fresh Reduce Motion checks and repeated/interrupted real-mouse drags; prior focused fold and scrolling regressions passed.
- Full Studio and Settings walkthrough, first-use tour, all media formats, and source URL browser capture.
- Event Timing is a browser API and does not measure this native app. No claim of sub-100 ms native press latency is made.

## Dismissed and left out

- The old search-focus mystery did not reproduce for a direct click followed by typing; current search returned the expected empty state and cleared successfully. Command-F/complete Tab traversal was not established by this check.
- No broad restyling recommendation: the current dark palette, hierarchy and inline feedback form a coherent base in the reviewed capture. Contrast ratios were not measured.
- No blanket rewrite of the shared drag system or replacement of retained layouts without profiling: the existing 16 regressions pass and its retention solves a documented visual defect.

Coverage: live Library grid/list, Inspector, search empty state and image preview at 1720 × 950 dark; 16 focused regressions; isolated smart-folder repro and release sidebar-count benchmark. Minimum width, light theme, full accessibility, native latency, sustained drag feel, provider calls, failure storage paths, and full Studio/Settings remain unmeasured.
