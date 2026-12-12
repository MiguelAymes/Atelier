# Library performance investigation — 10 December 2026

Initially inspected Atelier 0.3.2 (8), current local source, and a read-only snapshot of library metadata. The investigation below describes the original behavior. Performance fixes were subsequently applied for 0.3.3 (9), as recorded at the end.

## Findings

- The database contains 2,532 assets, including 15 in Trash. The current All assets view shows 2,517 entries and uses Newest first.
- Active assets produce 3,105 case-insensitive tag labels and 17,525 tag memberships. `sidebarTags` in `LibraryView.swift` asks for `model.tags` twice. `LibraryModel.tags` scans the library, folds tag casing, and sorts the results on every access.
- The sidebar uses ordinary `VStack` containers. `FoldingSection` keeps its children instantiated when collapsed. Every tag row has interactive controls, drop handling, and geometry registration. This creates thousands of interactive rows despite only a few fitting onscreen.
- Grid cards report viewport-relative frames into `LibraryView.cardFrames`. Scrolling changes those frames and writes parent state. Parent refresh paths include tag-list computation, asset filtering/sorting, and `browserAssets` grouping. This couples scrolling to work across the library.
- Custom sort additionally retains and measures every asset card. It is a separate scaling concern, but does not explain the currently observed Newest first view.

## Release-mode model measurements

A temporary diagnostic test decoded the metadata snapshot and populated a model backed by a disposable empty repository. Three runs:

| Operation | Run 1 | Run 2 | Run 3 |
| --- | ---: | ---: | ---: |
| Tag list, 3,105 labels | 30.40 ms | 28.23 ms | 28.15 ms |
| Browser assets, 2,517 entries | 5.53 ms | 5.01 ms | 4.72 ms |
| Counts for every tag | 23.63 ms | 2.98 ms | 3.01 ms |

Two tag-list reads therefore cost about 56–60 ms before layout/rendering. The existing sidebar count cache works after its initial fill; repeated count computation is less significant than rebuilding the tag list and retaining the rows. The diagnostic test passed and was removed after use. These are model-operation timings, not measured click-to-frame or scrolling latency.

## Profiling limitation

Accessibility inspection timed out. A five-second CPU sample during that inspection showed the main thread occupied by accessibility hierarchy/focus processing. That profile is inspection-induced and cannot establish the cause of normal mouse/scroll latency. A later screenshot succeeded, and the process returned to idle. No assets were clicked, edited, or removed during inspection.

## Recommended implementation order

1. Cache the tag list and other derived browser data, invalidating only when their actual inputs change.
2. Make the sidebar realize only visible rows; avoid retaining thousands of hidden tag controls when collapsed. Preserve fold behavior and drag filing with focused regression checks.
3. Keep card geometry tracking separate from parent library rendering so normal scrolling does not trigger expensive unrelated recomputation.
4. Profile actual selection and scrolling after these changes; address retained Custom-sort layout separately while preserving reorder correctness.

## Applied fixes — 0.3.3 (9)

- Cached the case-insensitive sorted tag list by asset revision.
- Cached filtered/sorted assets, file-type counts, and stack-collapsed browser results. Keys include every filter and ordering input; Recent results expire when an asset ages out. Selection and scrolling do not invalidate these caches. Cache writes themselves do not publish UI updates.
- Changed the sidebar to a lazy stack with tag rows directly in it. Collapsed tags are removed from the view tree. Reappearing rows re-register their drag filing targets even when their geometry has not changed.
- Moved card-frame bookkeeping into a non-observable store while retaining on-demand access for marquee selection, keyboard navigation, layout switching, and drag gestures.
- Preserved the retained Custom-sort layout and its existing reorder behavior.

Validation: the release-mode 79-test suite passed (four opt-in integration checks skipped). New regressions cover cached results after edits, filter changes, Trash/restore, imports, custom-order changes, and stack changes; Recent expiration; geometry update isolation; and lazy sidebar collapse/reopen behavior. Existing reorder, edge-scrolling, and selection tests also passed.

In the final synthetic 3,000-asset run, the initial derived-data calculation took 12.16 ms, and 100 subsequent selection refresh calculations together took 0.15 ms. The hosted sidebar realized 6 of 3,001 tag rows initially and 6 after reopening, with no tag drop targets left while collapsed. These timings cover model calculations, not end-to-end click-to-frame latency.

The previous installed bundle was copied to `dist/Atelier-before-performance-20261210.app` before installation. Asset originals and metadata were not changed by the implementation or tests.

Installed the signed 0.3.3 bundle into `/Applications/Atelier.app` and verified its executable checksum matches the packaged build. Opened it against the existing library (2,517 active assets; 2,532 including Trash), selected a card, scrolled the main grid, and selected a newly revealed card. Accessibility state confirmed each selection and its matching inspector. This verifies the live flow, not precise input latency.
