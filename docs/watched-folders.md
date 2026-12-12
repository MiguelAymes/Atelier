# Watched folders — Atelier 0.4.0

Open **Watched Folders** from the sidebar’s folder/gear button, **Connect folders…**, or the File menu. The management screen opens the connected three-step setup: select one or several directories, set options, then start watching. Drag-and-drop imports and manual Atelier collections remain available.

## Behavior

- Each source has independent recursive scanning, automatic-label options, Pause/Resume, Scan now, Reveal in Finder, Reconnect, and Disconnect actions.
- Files remain at their original locations. Atelier writes thumbnails and its own metadata, not files in the watched directories. Removing a library entry never deletes a watched original.
- Idle discovery runs approximately every five seconds while the app is open. Ready batches run consecutively in one continuous indexing job; only files still settling wait for a one-second recheck. Startup reconciles persisted sources so additions made while the app was closed are discovered. This is folder watching, not cloud sync or a background daemon that runs after quitting.
- Imports wait for two equal file observations and a quiet modification interval. Partial download extensions, hidden files, packages, and symbolic links are skipped. Supported image, video, audio, font, and common document extensions are indexed.
- Initial existing files can be indexed or ignored. A persisted baseline makes the latter choice work across app restarts, including an initially empty directory.
- Multiple sources use a shared, bounded queue with per-folder quotas and rotating priority. Unchanged files are checked by metadata rather than re-hashed. UI asset updates are batched. Stable scans do not rewrite the entire manifest just to advance a timestamp.
- Overlapping recursive sources and Atelier’s own library are rejected. A non-recursive parent and a separately watched child can coexist.
- Identical content uses one asset in All assets with multiple source locations. Source-scoped browsing is available in the sidebar and source paths are shown in the inspector.
- Renames, moves within a source, and changed content retain a unique referenced asset’s identity and annotations. If one shared copy changes, it splits into a new entry with copied annotations and leaves the other source associated with the original content. When changed content matches a different existing asset, locations attach to that existing match; annotations on the previous entry are retained with a missing-source warning rather than showing the wrong bytes.
- Deletion marks the source missing and keeps annotations and cached thumbnails. An unavailable or incompletely readable root is not treated as an empty folder. Reconnect restores the same watched-folder identity.
- Disconnect keeps entries by default. Its optional Trash action applies only to entries created by watching that folder and not shared with another watched folder. Manual imports remain. This is recoverable Atelier Trash, never deletion of source files.
- User-selected directories are persisted as read-only security-scoped bookmarks. Leases remain available for previews, including when a source’s scanning is paused.
- Automatic labels default off in setup. Enabling them uses the existing provider and upload-permission checks.

## UI components and wiring

The implementation adapts the SwiftPieces [Step Tray](https://swiftpieces.com/docs/components/sheets/step-tray), [Choice Group](https://swiftpieces.com/docs/components/inputs/choice-group), [Status Morph](https://swiftpieces.com/docs/components/feedback/status-morph), [Commit Button](https://swiftpieces.com/docs/components/controls/commit-button), and [Confirm Sheet](https://swiftpieces.com/docs/components/sheets/confirm-sheet) patterns to Atelier’s macOS palette and desktop controls. It does not import their iOS/UIKit implementations. Existing `StatusIndicator` and `OperationButtonLabel` provide shared operation feedback instead of competing legacy controls.

`LibraryView` presents `WatchedFoldersView` using `LibraryModel.presentWatchedFolders`. The sidebar and File menu both set that property. `WatchedFoldersView` presents `WatchedFolderSetupView`; its final action calls `LibraryModel.addWatchedFolders`. Startup calls `startWatchingFolders`, and graceful quit cancels and awaits scans. The UI is connected to persistent repository operations; it is not an unused preview or standalone demo.

## Validation

The release-mode suite passed with 94 tests (four opt-in integrations skipped). New cases cover multiple roots, duplicate memberships, bounded and fair scheduling, stable-copy detection, ignored files and links, renames, content updates, stale inspector saves, shared-copy changes, missing/unavailable sources, reconnect, pause/resume, independent scans, recursive options, initial-baseline behavior across restart, overlap rejection, bookmarks, previews, disconnection, purge safety, idle-manifest writes, and the actual automatic model loop. Existing selection, layout, scrolling, provider-permission, and large-library regression checks also passed.

Native verification passed against an isolated library: the real sidebar opened management, the three-step setup accepted two separate source folders, both reached Up to date, and four initial source files became three assets with one shared image. A fifth source file was then written directly to the second folder; it appeared automatically in the main grid as the fourth asset, without using drag-and-drop or Scan now. The second folder count advanced from two to three.

Installed the signed 0.4.0 (10) bundle into `/Applications/Atelier.app`, verified its checksum against the packaged executable, and opened its real Watched Folders panel from the sidebar. No test sources were connected to the user's real library. The library retained 2,532 total entries and 2,485 active entries across installation. The previous installed app is backed up at `dist/Atelier-before-watched-folders-20261212.app`.

During native testing, the column-view file chooser's accessibility tree reported an ancestor disk selection. Automatic review blocked confirmation. Switching to list view exposed the explicitly selected temporary source directory and allowed safe confirmation. No whole-disk folder was selected or registered.


## Progress and color fixes — 0.4.1

- One continuous job drains ready batches without the old two-second pause. `isScanningFolders` stays active until ready and settling work finishes, so the footer no longer flashes Scan now between batches. Files still changing retain the quiet-interval safeguard. Failed files remain retryable without spinning indefinitely.
- Per-folder progress reports actual supported source files checked against the current total, with added, already-in-Atelier, updated, skipped, and error counts. These are file counts, not unique asset counts. Session outcomes survive across batches and pause/resume, and a completed summary remains available during subsequent idle checks. Progress is runtime-only; existing manifests do not require migration.
- Pause is available on each row while indexing. Requests apply at a safe batch boundary and Resume continues the remaining work.
- The setup, management, options, and disconnect sheets use explicit palette-based button fills and text colors. Primary labels choose black or white by relative luminance, including custom accents. Disabled labels remain readable. Each sheet also declares the app's selected color scheme so native checkboxes and controls match its canvas.
- The 100-test release suite passed, including progress accounting, ready-versus-settling work, a single multi-batch job, pause/resume, and light/dark/custom-accent contrast. The 100-file text fixture completed in about 1.24 seconds, including its initial settling interval; this is not a benchmark for large media files.
- Native hosted renders of all three setup steps in light and dark themes, disabled actions, and progress bars were inspected. Native hosting was used because SwiftUI ImageRenderer omits AppKit-backed checkbox and progress controls.

The final theme check also caught a nested-sheet environment fallback: setup and folder options now derive their palette directly from the library model and explicitly provide it to child controls. A native bitmap regression presents setup from an intentionally unthemed parent and verifies that the custom dark canvas is retained. The final 100-test run passed, including this regression.

Installed 0.4.1 (build 12), verified its signature and packaged executable checksum, and reopened the real library. The existing Inspiration connection remained healthy at 2,506 of 2,506 source files checked. The live setup sheet was opened to verify the user's custom dark background and tan accent were retained with readable controls; setup was canceled without adding sources. The progress panel was left open. Previous bundle backup: `dist/Atelier-before-progress-colors-20261212.app`.
