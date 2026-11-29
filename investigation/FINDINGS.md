# Installed Eagle investigation

Examined 29 November 2026. Target: `/Applications/Eagle.app`, version **4.0.0**. This is the installed application, not the mounted installer copy.

## Artifact and evidence

The inspected ASAR is `/Applications/Eagle.app/Contents/Resources/app.asar`, SHA-256 `b04a2efdb8bc8d06910552f43f38c056e6964c8f74798e1b2849f1bffab8a1bd`.

| Record | Identity | Scope |
| --- | --- | --- |
| Shipped metadata/model analysis | `ev_55aef6f2a87e5f73cc405e3610a22fc7f7e49e9ed241b151d66c7e3f506f37b1` | `package.json` and four plugin model files: item, folder, tag, tag-group |
| Shipped automation analysis | `ev_29362680ffb15c00d428c479c36866952862789bdad48ebdfb10c27bccfda362` | `app/js/lib/api/ai-action.js`, `app/js/controllers/auto-tagging.js`, `app/js/lib/api/ai-search.js` |
| Shipped media thumbnail analysis | `ev_c058cd0b0f66ecd7e703ef7dae102a48f1dabc5fde3c686885001fd56b0f5466` | `app/js/thumbs/webp.js`, `app/js/thumbs/video.js` |
| AI summary projection | `ev_1a691d37166054f435d7ed58d6f5ca0b207b096aed24d6f7339a9983dd91a3cb` | Summary derived from the preceding automation record |

The raw CLI records are in `eagle-evidence.json.gz` and `eagle-ai-evidence.json.gz` (losslessly compressed; decompress before passing to REA). Compact projections are in `eagle-model-summary.json` and `eagle-ai-summary.json`. The raw records are large because the analysis retains artifact inventory and static graph observations.

## Finding ledger

| Question | Finding | Basis and status |
| --- | --- | --- |
| Are folder auto-tags an image-recognition feature? | The inspected controller reads a folder's preset tags. When those tags change, it appends them to items belonging to that folder or its descendants, deduplicates the tag list, and requests persistence. It does not run an image model in this controller. | **Answered within this controller.** Ordinary read-only extraction of `app/js/controllers/auto-tagging.js`, lines 8–18, 42–81, 94–125; static analysis record `ev_293626…fda362`. This supports rule-based tag inheritance; it does not prove every import-time application route. |
| How does the app invoke AI Action? | The shipped `AIAction` class checks for the plugin identifier `ai-action`. `open(items)` passes selected item IDs into that plugin; if it is not installed, the code requests an installation dialog. | **Answered for the broker.** `app/js/lib/api/ai-action.js`, lines 3, 11–26 and 96–102; `ev_293626…fda362`. Static observation, not an executed plugin invocation. |
| Are actions associated with an individual library? | The broker builds an `actions.config.json` path from the library root, reads a JSON action list, and watches the file to refresh menus. | **Answered statically.** `app/js/lib/api/ai-action.js`, lines 29–60; `ev_293626…fda362`. Validity and runtime contents of any particular user's action configuration were not examined. |
| Is the actual description/tag generation algorithm in the inspected AI Action broker? | The complete inspected broker delegates to the separate plugin and manages its configuration/window state. It does not establish the plugin's inference implementation, chosen model, prompt, confidence calibration, or network destination. | **Unresolved beyond the broker.** The plugin's own installed resources and live inference were outside the selected search boundary. Absence of inference code in this file is not absence from Eagle as a whole. |
| What metadata can a plugin update? | The item model exposes a string annotation plus tags and folder ID lists, and includes them in its save payload. Folder and tag-group models also expose descriptions. This supports separate descriptive text and multiple organizational memberships. | **Answered for the plugin API model.** `app/js/plugin/model/item.js`, lines 13–36, 154–197 and 290–313; folder model lines 45–59 and 94–97; tag-group model lines 86–92 and 157–170. Record `ev_55aef6…6f37b1`. Persistence through the receiving IPC handler was not traced. |
| Is AI Search part of the same broker? | The separate AI Search client names plugin `ai-search` and a loopback API base `http://localhost:38766`, with status, health, text/image/ID search, and sync paths. | **Answered for the client configuration.** `app/js/lib/api/ai-search.js`, lines 6–39, 105–110 and 304–325; `ev_293626…fda362`. This does not prove the service was running or identify its embedding model or any downstream external communication. |
| What was observed in the actual UI? | Eagle opened at its welcome/library setup screen. The Organize menu exposed Add Tags, Add Folder, ratings, and copy/paste/clear tags. | **Partially answered, runtime observation from the parent investigation.** No onboarding agreement was accepted and no library or plugin configuration was changed. AI Action execution was not observed. |
| How does Eagle implement color search? | A `color` filter rule `{gray, value, accuracy}` with accuracy 5–40 (default 20). Item palettes of up to 12 quantized colors with pixel-ratio cutoffs are extracted from the stored thumbnail by `my_modules/image-palette` and saved per item. The filter popover offers a flat HSV picker, 14 presets including grayscale, a hex field with the system picker, and the accuracy slider. | **Partially answered, statically.** `app/js/analyzer/color-analyzer.js`, `app/js/directives/filter-item-color.{js,html}`, `app/js/lib/api/filter.js`, `my_modules/image-palette/index.js`; record `ev_b15069f52a88f2555eb9ef3b1ecc42f8529e050e4d36696818d340621ec00e4c` (summary view `ev_12053071817470525d72e50f2006bb3ce753d5c15f0ce82fd6ffafec306581d8`). The distance predicate lives in compiled `app/js/core.jsc` (a 9 KB loader stub; no readable bundle) and was not recovered — Atelier's threshold is its own design: ΔE76 ≤ accuracy against any stored swatch. |
| How does Eagle produce WebP and video thumbnails? | Its shipped WebP path draws decoded images to a canvas, detects animation, and falls back to a native thumbnail helper. Its video path captures a frame near `min(10 seconds, duration/3)` with the browser video element and falls back to an mpv-backed player when that fails. | **Answered for the selected thumbnail modules, statically.** `app/js/thumbs/webp.js` and `app/js/thumbs/video.js`; `ev_c058cd…b0f5466`. Playback UI, full format coverage, and runtime success were not established by these modules. |

Full IDs in the artifact table identify the abbreviated references in this ledger.

## Public product description

Eagle's official [AI Action announcement](https://en.eagle.cool/blog/post/eagle-plugin-ai-action) describes configurable operations for renaming, writing descriptions, applying tags, and assigning images to existing folders, with custom instructions. This establishes the documented product workflow. It does not independently verify the behavior or model installed on this Mac.

For Atelier, this suggests two distinct capabilities: automatic generation of descriptive metadata, and explicit organization rules that apply consistent tags/categories. A separate description field preserves personal notes; multiple folder memberships preserve a user's existing organization. These are reconstruction choices, not claims about Eagle's private inference implementation.

## Coverage and limitations

- Both analyses use inert shipped source, not decompiled native code or executed bundle bootstrap code. JavaScript selected-file parsing reported no parse failures.
- The AI record selected three scripts, reading 33,204 source bytes. It explicitly leaves **5,336 relevant files outside the selected analysis scope**. Its application and semantic graphs remain partial; the summary reports 5,323 application unknowns and 54,193 semantic unknowns. These counts include unavailable relationships outside scope and must not be interpreted as runtime failures.
- The metadata/model record selected five files and leaves 5,334 relevant files outside scope. Neither analysis is a whole-application behavioral reconstruction.
- The media record selected two files and leaves 5,337 inventoried files outside scope. The installed ASAR SHA-256 matched the prior investigation. The CLI returned a `cleanup_incomplete` envelope with complete `partial_observation`; it was retained in `eagle-media-evidence.json.gz` and was not rerun. A subsequent read-only process check found no REA analysis worker.
- The CLI returned `cleanup_incomplete` error envelopes because its process-table check was denied by the workspace sandbox (`spawn EPERM`). The records above were recovered from `details.partial_observation`, and summary projection succeeded without rerunning target analysis. A subsequent escalated read-only `/bin/ps -p 26974,27383` returned no processes, so the two reported workers were no longer present. The original error envelope and limitations are preserved. Temporary analysis directories were not removed by this investigation.
- No REA/client configuration was changed, no software or model was installed, no Eagle library was modified, and no actual image was submitted to an Eagle AI provider.

## Source identity for focused ordinary inspection

These hashes identify the exact ASAR members read with a format-aware Python parser. They are ordinary static observations alongside, not substitutes for, REA Evidence.

| ASAR member | SHA-256 |
| --- | --- |
| `app/js/lib/api/ai-action.js` | `b1764c2dd6f2eda9022e0f29f890aa46b9703c67a2cfae3e1285e337fdbdd2b4` |
| `app/js/controllers/auto-tagging.js` | `0e592db8c531cd76be35095af6add32bba1ab0d59c9d6a093546fd5219543543` |
| `app/js/lib/api/ai-search.js` | `3fc5a4fd34a8378fa215e976cf65379e97c0ed724b1f6da42047b59acb9a689d` |
| `app/js/plugin/model/item.js` | `303f8f184f4b5978d0e21f3b3a53e87b31cc495b9981069a19f55d4a9f466547` |
| `app/js/plugin/model/folder.js` | `6e44bff3576068725c0a6dd5ef8c0d26544f29f7c17ed1e501839d71bacb37cd` |
| `app/js/plugin/model/tag-group.js` | `2b49f903e10170932eb85511b25b60d598db0f858a2f555f26910cc547382f14` |

