# Atelier

[Download Atelier v0.5.3](https://github.com/MiguelAymes/Atelier/releases/tag/v0.5.3) — Apple silicon, macOS 15 or later. Open the redesigned Settings with ⌘, and drag to select the same cards again after scrolling away and back.

[Open the plain-language user guide](docs/Atelier-User-Guide.html) — four step-by-step workflows, practical examples, expandable feature explanations, search, shortcuts, troubleshooting, and a print layout in one offline HTML file.

A native macOS reference library inspired by Eagle's collect, organize, and browse workflow. Built with SwiftUI and AppKit, with SQLite metadata and a managed local file library. No third-party Swift dependencies. Local recognition needs no account; optional cloud providers require your own connection.

## Studio workflows

Open **Studio** in the selection bar for side-by-side comparison with linked zoom/pan, culling with P (keep), X (reject), U (unreviewed), 0–5 ratings and optional auto-advance, moodboards, and similar-image review. Keep/reject decisions are metadata; rejected images remain in the library. Studio → Review decisions filters the library by those decisions.

Select at least two assets and choose **Studio → Stack selected assets**. The first is the cover. The card context menu expands/collapses the stack, changes its cover, or dissolves it. Filters select matching members before choosing a visible cover; stacks never hide all matches.

Right-click a library card, stack, or sidebar folder and choose **Add to moodboard → board name**, or **New moodboard…**. Multi-selection is supported; a stack contributes all active image members, and a folder contributes its active image contents. Non-image assets are skipped. Existing board images are not added twice. The confirmation offers **Open board**.

Moodboards initially arrange imported images into rows that preserve their true aspect ratios, without white tiles, padding, cropping or stretching. Images can then be dragged freely; select any item for a top-left move handle and bottom-right resize handle. Notes resize independently in width/height; images keep their proportions. Edits save and remain when switching boards. **Arrange** (grid icon) explicitly resets the full layout; adding another batch of images also arranges the board. Adding a note or removing an item leaves existing placement alone. Use **Background** for a saved board color included in exports. **Add note** creates an empty, focused text field directly on the board; existing notes and image captions remain editable. Layouts/colors save in `Moodboards.json`; PNG/PDF exports use a 1600 × 1000 canvas, originals when available and thumbnail fallback.

The inspector's **Source & usage** section is collapsed by default and stores webpage, original image URL, creator and usage notes. Browser drops capture URL metadata and HTML image/source information from the drag pasteboard before the native image transfer finishes, so pixel-based imports can also retain supplied URLs. Direct image-URL imports record that image URL. A missing page URL stays empty: unrelated tabs are never inspected and missing credits/permissions are never guessed. Internal card drags suppress the external collect overlay.

Similarity review uses a local luminance difference hash to suggest related compositions, with adjustable tolerance and explicit comparison, stacking, and Move to Trash actions. It can miss crops or edits and can flag simple layouts incorrectly. Exact byte duplicates are already prevented by the importer's digest check.

Asset search treats a space as completion of a word: `car` can match `cargo`, while `car ` matches the complete word car. Each completed term is required; the final unfinished term remains a partial search. Sidebar tag clicks select one tag, while Shift-click adds/removes tags from a combination. Escape dismisses the ⌘K command palette.

Choose **Sort by → Custom** to reorder library cards by dragging onto a card (insertion before that card). Grid/list support selected groups, and a collapsed stack moves its members together. Positions save globally in `CustomOrder.json`; other sort modes preserve their existing behavior.

Thumbnails remain bounded to 640 pixels and one preferred cache file per asset. New opaque thumbnails use JPEG at quality 0.76 only when at least 10% smaller than PNG. Transparency stays PNG. **Settings → Import & storage → Thumbnail storage → Optimize existing thumbnail cache** compacts older previews and reports savings. Originals remain unchanged. The cache grows with the asset count and has no disk quota or automatic eviction.

## Open the app

Open `dist/Atelier.app`. The current build targets Apple Silicon, macOS 15 or newer.

## Included in v0.3.0

- Import files or entire folders through the import panel or Finder drag and drop. Hidden files, symlinks, and package descendants are skipped on directory scans. Directory structure is flattened on import.
- Image thumbnails and dimensions, including WebP, GIF, SVG, and PDF-compatible Illustrator (`.ai`) files. SVG and Illustrator previews also work in the image viewer, moodboards, color extraction, and visual AI analysis. Illustrator uses its first PDF artboard; files without a readable PDF preview must be saved with **Create PDF Compatible File** enabled. Original vector files remain unchanged, and existing entries receive missing thumbnails on startup. PDF cards show the first page as a thumbnail, including older entries after startup repair. GIFs animate within a fixed aspect-fit thumbnail while hovered, even as the pointer moves; GIF and WebP also open in an in-app preview. Video imports generate a still poster. Resting over a playable video thumbnail starts muted, looping playback after a short delay; movement returns to the poster until the pointer rests again. MP4, MOV, and M4V use an AppKit player, while WebM uses WebKit; other video containers open in an installed external player. All previews float over the still-visible library and zoom out of the card they came from: image previews dim the library with 80% black. Click anywhere outside to close, drag the content down (a flick commits, a short drag springs back), and use ←/↑ or →/↓ to step backward or forward through visible images (or videos in a video preview). Still images show their place in the current collection and offer Fit and Actual Size controls, plus pinch-zoom, pan, and double-click reset. Audio, fonts, and other documents retain type cards and use macOS Quick Look.
- Rubber-band marquee selection by dragging empty grid space (⌘-drag adds), cards drag onto sidebar folders and tags to file (a selected card drags its whole selection), and active filters show as dismissible chips under the header with a Clear all action. Switch between an adjustable grid with three densities (compact, regular, large) and a detailed list; both share selection, sorting, previews, drag actions, and the inspector. Sort by name, date or size, use the ⌘K command palette over navigation, actions, categories, folders and tags, and search across names, labels, descriptions, categories, recognized text, and notes. Search matches highlight in the accent color on card titles. File-type filters show matching counts for the current collection, search, and color filter.
- Folders can be renamed and deleted from their sidebar context menu (deleting removes memberships; files stay). Multiple folder memberships, token-field tags (type and press Return, comma commits mid-word, ✕ removes, click filters), notes, and favorites. Edits save automatically. The stored rating field is kept for library compatibility but no longer has UI.
- Recent, untagged and favorite collections. Recoverable Trash; originals remain in managed storage until restored. This version has no permanent delete action.
- Visible **Select all**, **Select all images**, **Deselect**, and **Move selected to Trash** controls. Selection applies to the current collection, search, and type filters. Trash offers the same bulk selection with **Restore selected**.
- Command-click and Shift-click selection, batch folder assignment and trash/restore.
- Exact-content SHA-256 duplicate detection. Importing an existing item from Trash restores it to the library; active duplicates are skipped.
- Original-file export and Finder reveal. Exports preserve the original bytes and original filename. Choose a new export filename if the destination already exists; existing files are never overwritten.

## Settings

- Click **Settings** below Trash in the sidebar or press **⌘,**. Use the five pages to manage **Import & storage**, **Watched folders**, **AI & organization**, **Categories**, and **Appearance**.
- The category list in settings is fully editable: rename inline, drag to reorder, delete with the ✕ button, and add new entries. Empty and duplicate names (case-insensitive) are rejected. The saved order drives the sidebar and the inspector's category picker.
- Deleting a category that assets still use asks first; saving then moves those assets to Uncategorized. Renaming a category carries its assets to the new name. **Restore default categories** adds any missing defaults back without removing your custom categories.
- **Color theme**: System, Light, or Dark. System reads the macOS appearance setting directly—not the app's own override—and tracks it live, so switching Light → System lands on your current macOS theme immediately and follows later system changes while the app runs. Theme changes preview live across the whole window—including the settings sheet—while you pick; **Save settings** persists them, and **Cancel** (or closing the sheet) reverts the preview. Appearance is stored per library in `Automation.json` alongside the other organization settings.
- Custom **background**, **accent**, and **text** colors. Each row shows a live swatch, says what it controls (background: the main window; accent: buttons, links, favorites, ratings, selection; text: primary text), and offers the system color picker, an editable hex field, and a reset to the default. Picker and hex edits preview live. With a custom background, the sidebar and inspector derive a matching shade and the selection tint derives from the background toward its ink; a text color that would be unreadable against the actual background falls back to the theme's ink color. Built-in themes keep their tuned constants.
- **Dominant-color swatches and color search**: each image gets up to 12 extracted colors (six shown in the inspector). Extraction quantizes the stored thumbnail into color buckets, averages them, and greedily picks colors that are frequent *and* at least ΔE 25 apart in CIELAB, so the swatches cover the palette instead of many shades of the same tone. Colors are extracted at import and backfilled from existing thumbnails in the background on first launch; metadata decodes without migration.
- **Color filter**: the Color chip in the filter bar opens a picker with a saturation/value square and hue slider, 14 presets (including a grayscale mode and a clear button), a hex field with the system color picker, and an accuracy slider (5–40, default 20). An image matches when any of its swatches lies within `accuracy` ΔE76 of the chosen color; the grayscale preset matches images whose whole palette is achromatic. Clicking a swatch in the inspector starts a color search from that exact color. The color filter is session state and composes with search, type filters, and collections. Eagle's shipped color filter was inspected statically; its distance predicate lives in compiled code, so Atelier's ΔE threshold mapping is its own design (see the evidence ledger).
- **Clickable tags**: the inspector shows an asset's tags as chips — click one to filter the grid to assets with that tag (the sidebar's tag list does the same). The active tag appears as a chip next to the title with an ✕ to clear the filter.
- All surfaces follow the theme, including the inspector's description/tags/notes fields, the asset thumbnail wells, and system-styled text fields and menus. (Earlier builds left several of these fixed to a light appearance.)

## Watched folders

Open **Settings → Watched folders** or **File → Watched Folders…**, then choose **Connect folders…**. Select one or more directories, choose whether to include subfolders and existing files, and start watching. New files appear automatically while Atelier is open. It catches up after reopening. Originals remain in place, duplicates share an entry, and missing sources retain their tags and notes. Each source can be paused, scanned, reconnected, configured, or disconnected independently. Select **Show assets** to browse one source. Automatic labels are optional and use the existing provider permissions.

The setup and management UI adapts the SwiftPieces Step Tray, Choice Group, Status Morph, Commit Button, and Confirm Sheet patterns for macOS. See [behavior and validation](docs/watched-folders.md).

## Automatic organization

Use **Settings → Import & storage** to turn automatic organization on or off. **Organize → Organization Settings** opens **AI & organization** for the engine and instructions. Edit the category list on the **Categories** page. To organize existing assets, choose **Organize Unprocessed Assets** or **Organize Selected Assets** (⇧⌘O).

The default engine is **Qwen2.5-VL 3B through Ollama**, an image-capable local model installed with the user's approval. Ollama must be running. The text-only Gemma2 model cannot read images and is rejected by the model check. The Ollama connection only uses `127.0.0.1:11434`; cloud-backed Ollama models are rejected. It submits a resized image or representative video frame to the local server, never to a remote AI API. No API key is required.

**Built-in recognition** is an alternative that uses Apple Vision for subject labels and OCR, with conservative categories and a factual visual summary. It does not require Ollama. Custom instructions apply to the vision-language model, not Apple's classifier. Audio, font, and document files receive format-based labels, categories, and a file-properties description; audio is not transcribed and PDF contents are not summarized.

Generated descriptions are separate from personal notes. Results and categories are editable. Reanalysis merges labels and refreshes descriptions/categories only if they are blank or still match the prior generated values. Hand-written descriptions and categories are preserved. Categories are constrained to the configured list, with **Uncategorized** as the fallback. Recognition can be wrong; review the results in the inspector.

A serial background queue shows progress and supports stopping. Each asset also shows when it is queued or being analyzed, then briefly confirms success or shows a failure that needs attention. Completed metadata is saved; cancellation does not delete assets. If a model connection is missing, unavailable, incompatible, unauthorized, or rate-limited, the batch stops with an actionable error instead of silently switching engines. Remaining assets can be retried. Organization is paused when quitting and pending work can be restarted using **Organize Unprocessed Assets**.

Automation settings are saved per library in `Automation.json`. Existing v0.1 metadata decodes without a conversion or destructive migration. Quit an older running copy before opening this version.

## Connect another AI provider

Open **Settings → AI & organization → AI provider**. Existing libraries keep their current local engine. Selecting a cloud provider does not grant image-upload permission automatically.

### ChatGPT browser sign-in

1. Choose **ChatGPT account** and click **Continue with ChatGPT**.
2. Sign in and review Atelier’s identity and ChatGPT plan permissions in your system browser. The official flow registers Atelier with OpenAI; no API key or client secret is needed for eligible locally hosted app registrations.
3. Return to Atelier. It verifies the signed identity token, loads the account’s model catalog, and lets you choose a model.
4. Enable **Allow image previews and organization instructions to be sent to OpenAI**, then save settings.

ChatGPT plan usage is subject to account eligibility, workspace policy, app limits, and provider availability. Signing in without plan permission does not enable inference. Account registration and an actual cloud inference request have **not** been completed by the agent on your behalf; you must complete the browser sign-in and consent yourself.

The implementation follows OpenAI’s [locally hosted app guide](https://developers.openai.com/siwc/token-sharing-open-source), [registration contract](https://developers.openai.com/siwc/token-sharing-open-source/sign-in), and [models/inference contract](https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference). It uses dynamic registration, a stable opaque host ID, PKCE S256, fresh state and nonce, an ephemeral IPv4 loopback callback bound only to `127.0.0.1`, and RS256 ID-token signature verification with OpenAI’s published keys. Issuer, client audience, expiration, nonce, and returning account identity are validated before credentials are saved.

Each account/workspace registration retains its own issued client ID and credentials in Keychain. Add account creates a separate registration; reconnect reuses the existing one. Refreshes are serialized and rotated credentials are saved together. Sign out attempts token revocation, clears local tokens, and retains registration identity for reconnecting. When remote revocation cannot be confirmed, the app says so and you can disconnect Atelier in ChatGPT settings.

Plan inference uses the public `https://api.openai.com/v1/responses` endpoint with `store:false` and `stream:true`. It avoids unsupported plan-route fields and requires a completed terminal stream event before saving any analysis result. The app does not read Codex/ChatGPT auth caches, browser cookies, passwords, chat history, or memories.

### API keys

Choose **OpenAI API**, **Claude API**, or **Compatible API**. Enter a developer API key and image-capable model ID. Keys are saved to macOS Keychain when you save settings; **Remove key** removes that provider/endpoint’s stored key. **Check connection** lists models without uploading an image or running paid inference; a successful listing alone does not verify image or structured-output support.

For a compatible provider, enter its API base URL, including any `/v1` prefix. The service must support image input and JSON-schema Chat Completions. HTTPS is required except for loopback HTTP servers. Credentials are scoped to the selected provider and normalized base URL. Official OpenAI and Claude connections are pinned to their official API origins, HTTP redirects are refused, and API keys are excluded from URLs, analysis request bodies, library JSON, status text, and diagnostics.

Enable the provider-specific image-processing toggle before organizing. Changing a custom endpoint requires consent for the new destination. Requests send resized JPEG previews (or a representative video frame), custom instructions, and the category list; API usage may incur charges on the key owner’s account. Nonvisual file-property summaries remain local. No cloud provider is selected automatically as a fallback.

Claude API access uses a Claude Console API key, optional workspace ID, and the Messages API. It does not offer Claude.ai subscription login in this third-party app, following Anthropic’s [authentication policy](https://code.claude.com/docs/en/legal-and-compliance#authentication-and-credential-use). OpenAI API billing and ChatGPT plan usage are separate connection methods.

## Interaction controls

- Tag suggestions come from the library. Use ↑/↓ then Return to choose one, Return to add the typed tag, or Backspace in an empty field to edit the last tag. Pasted comma-, semicolon-, and newline-separated tags are accepted.
- Sort, Category, and Board use compact searchable pickers with keyboard navigation and immediate selection.
- The Undo pill appears after category, tag, folder, rating, Trash, reorder, and moodboard Arrange changes. It remains available for eight seconds. **Assets → Undo Library Action** (⌥⌘Z) also accesses the bounded session history; text fields keep their normal text undo.
- Import, analysis, and export controls share working/completed/failed feedback. Failed operations expose Retry; partial import retries process only the unsuccessful files.
- Color swatches grow slightly on hover and reveal the hex value. Their outer selection ring stays fixed. Stars use the same local hover feedback and keep their filled rating state.
- Categories, Folders, and Tags fold independently with a 240 ms height reveal and remember their state. Motion respects the system Reduce Motion setting.
- Switching grid/list keeps a selected asset in view, or preserves the first visible item when nothing is selected.
- Drag across the inspector's stars to preview a rating and release to commit. Clicking the current rating clears it; number-key shortcuts still work.

## Shortcuts

| Action | Shortcut |
| --- | --- |
| Import | ⌘I |
| Organize selected assets | ⇧⌘O |
| New folder | ⇧⌘N |
| Search | ⌘F |
| Quick command palette | ⌘K |
| Settings | ⌘, |
| Preview | Space while grid is focused, or ⌘Y |
| Previous / next asset | Left / right arrow while grid is focused |
| Previous / next preview | Left/up or right/down arrow while preview is open |
| Select all assets in the focused grid | ⌘A |
| Select all assets in the current view (menu command) | ⇧⌘A |
| Export original | ⇧⌘E |
| Move selection to Trash | ⌘Delete |
| Toggle inspector | ⌥⌘I |

## Library and backups

The default library is `~/Library/Application Support/Atelier/Library/`:

```
Library.sqlite         Metadata, tags, folders, and ratings
Library.sqlite-wal     SQLite journal, when present
Library.sqlite-shm     SQLite shared memory, when present
Originals/             Managed copies of imported files
Thumbnails/            Generated image previews
Automation.json        Per-library automatic organization settings
```

Source files are copied, never moved or modified. Library filenames use UUIDs; original names are retained in metadata. Moving an item to Trash hides it without deleting the managed copy. Quit Atelier before backing up the **entire Library directory**. Do not copy only the SQLite file while the app is running. There is no cloud library synchronization or encryption of managed asset files. API keys and OAuth tokens are stored separately in macOS Keychain.

For an isolated test library, launch the executable with `ATELIER_LIBRARY_PATH` set to an absolute directory.

## Build and test

Requires Apple's Command Line Tools with Swift 6.1+ and a macOS SDK. Full Xcode is optional.

```sh
cd /Users/Aymes/Atelier
swift test --disable-sandbox
bash scripts/build.sh
open dist/Atelier.app
```

The build script creates a locally ad-hoc-signed `.app`. Distribution to other Macs requires Developer ID signing and notarization. `--disable-sandbox` avoids a nested SwiftPM manifest sandbox that is unavailable in this managed workspace; it does not change the host's filesystem restrictions.

## Scope

This is a working first version, not feature parity with Eagle. Screenshots, clipboard image import, nested manual collections, semantic search, and cloud sync are future work. Watched filesystem sources can include subfolders. Browser image drops, saved smart folders, and a basic local similarity review are implemented. A 3,000-asset fixture covers derived-data caching and lazy sidebar realization; end-to-end input latency has not yet been benchmarked. Metadata is loaded into memory, with cached filtering, sorting, tag lists, and browser results; file hashing, copying and thumbnail generation run on a serial repository actor. Video posters use AVFoundation first and can fall back to an installed FFmpeg for containers macOS cannot decode. Formats outside the native player require an installed external player for playback.

The design is based on Eagle's public [interface documentation](https://en.eagle.cool/support/article/eagles-user-interface), [library model](https://en.eagle.cool/support/article/what-is-the-library), and [feature documentation](https://en.eagle.cool/support/desktop). The installed Eagle 4.0.0 ASAR and organization UI were also inspected. The reconstruction uses fresh Swift code; see [the evidence ledger](investigation/FINDINGS.md) for observations and limits.

## Validation

Verified on macOS 15.7.4, Apple Silicon, using Swift 6.1:

- Thirteen passing unit tests cover backward-compatible metadata, preservation of personal edits, generated descriptions/categories, model response validation, per-library settings, and the original file operations: managed copies, library reopening, exact-content duplicates including Trash, metadata and folder persistence, trash restore, bounded image thumbnails, search, byte-exact export, refusal to overwrite an export destination, and rejection of symlinks/directories/blank folder names.
- Two additional live inference tests passed: Apple Vision recognition and real Qwen2.5-VL image captioning/classification with persistence. Local-model first-load test took about 15 seconds.
- The production app bundle compiles and is locally signed.
- Native UI checks verified the initial three-pane window, file-panel import of a PNG, thumbnail and dimensions, editing a name and tags, and a real Quick Look preview. Import and metadata checks used a separate temporary library so test assets stay out of the main library.
- The v0.2 interface was tested with a separate temporary library: a fresh import automatically generated labels and a description through Qwen2.5-VL, appeared in its generated category, and the category sidebar filtered the grid correctly.
- Large libraries, Finder drag and drop, multi-selection, and individual Quick Look media codecs have not been exhaustively tested. AI results can be imperfect; a circular shape in the generated test icon was described as a moon, illustrating why descriptions and labels remain editable.

### v0.2.1 batch selection verification

Native UI checks used an isolated three-file library (two PNG images and one text document). Select all images selected exactly the two images; Move selected to Trash removed both together and left the document active. Select all plus Restore selected recovered the two images. With the grid focused, Command-A selected all three assets. The production library was cleared through the normal recoverable Trash workflow at the user’s request and verified to have zero active assets. No original files were permanently deleted. The rebuilt v0.2.1 app was opened with the new controls visible.

### v0.3.0 connection verification

All 25 tests passed in the native macOS test run, including Keychain storage/removal with synthetic credentials, a real loopback listener that rejects invalid state and accepts a valid callback, RSA-signed ID-token validation and rejection tests, PKCE, provider request formats, upload permission/endpoint isolation, incomplete-stream rejection, and the existing local inference and file-library tests. Native Security/Keychain/Network tests need access to macOS services; they can be blocked by a managed shell sandbox. Tests used generated images and synthetic credentials. No live cloud API key or ChatGPT account was used.

### WebP and video verification

An isolated media-import test passed with a generated WebP, GIF, MP4, and WebM. Each imported with the correct media kind and a generated thumbnail. The installed Eagle 4.0.0 WebP and video thumbnail modules were inspected statically; see the evidence ledger for the exact scope. FFmpeg is used for poster extraction when AVFoundation cannot decode a video and the executable is installed locally.

After a macOS crash report traced video double-click to the SwiftUI AVKit bridge, the player was replaced with an AppKit `AVPlayerView`. A real MP4 in the library opened and played in the rebuilt app without crashing. The library contained three WebP and 22 GIF items, all in recoverable Trash; importing an identical trashed file now restores it to All assets instead of reporting it as a skipped duplicate. WebM playback uses macOS WebKit for supported codecs; other containers still need an installed external player.

If an older library record points to a missing managed original or thumbnail, importing the same source now restores the missing file and regenerates its preview without creating a second asset. GIF previews are also included in launch and Trash-restore thumbnail repair. Three existing active records (WebP, GIF, and JPG) were recovered from byte-identical Desktop sources and their thumbnails were confirmed in the running app.

The rebuilt settings interface was checked in an isolated preview app and library. Choosing ChatGPT account displayed Continue with ChatGPT, the account model controls, and an image-upload checkbox that was off by default. The preview was closed without saving changes or initiating account sign-in.

### v0.4.0 theme rework

Theme colors are now derived from one observable appearance setting and injected into the view tree, replacing the saved-settings-only palette that left system-styled controls and custom backgrounds disagreeing until Save. The full rebuild passes and all 25 tests pass. Live preview, save/cancel semantics, and complete light/dark coverage (including the inspector fields and thumbnail wells that were previously fixed to light backgrounds) still need a visual confirmation in the running app.
