# Changelog

## 0.7.3 (162)

- Keep the original field hint for paste verification. A disappearing hint no longer blocks paste when the field was confirmed empty and the original focus and caret still match.
- Clear dictation captions immediately when paste falls back or cannot be confirmed. A short status disappears after two seconds. Check the original field before copying the saved final text from History.

## 0.7.3 (161)

- Increment the build number for the integrated mainline paste-capability and clipboard-ownership fixes so the next install candidate is higher than the active build 160.

## Unreleased

- History now loads the ten most recent metadata summaries on first open and fetches older cursor pages on demand. Full-record detail, audio, filters and search remain available across the complete local archive.
- Capture empty native text targets only from a definite empty value or `AXPlaceholderValue` with zero characters, cross-check `AXNumberOfCharacters` when available, never use `AXTitle` as a placeholder, and fall back if a later readable selection differs from the frozen anchor. Route every captured text control through one verified native paste.
- Re-read Accessibility security and editability capabilities immediately before the paste event; a target that becomes secure, read-only, disabled, or otherwise non-insertable during recording receives no key event and falls back to the clipboard.
- Check clipboard ownership both before returning the copied fallback and before sending the key event; a concurrent clipboard takeover keeps the user's new clipboard contents and surfaces `clipboardChanged` without a key event.
- Require explicit editable state or writable `AXValue` before accepting standard text controls. Keep native paste observation-only: never activate or raise the original app/window, never rewrite focus or selection, and fall back whenever the original target is not already active. The one-shot path now copies instead of sending an unobserved global Command-V when no target can be verified.

## 0.7.3 (160)

- Formally integrated the Text Replacement quick-add workflow from ChatType #34, including DockSwitch shortcut migration, independent shortcut registration, Wubi encoding, duplicate/collision checks, backup-first append and input-source refresh.
- Formally integrated the OpenAI API key and OpenAI Realtime live-preview routes from the installed 0.7.2 (159) feature set into the reproducible mainline. OpenAI keys now use their own Keychain entry; legacy environment-value mistakes migrate out of config and are redacted in History.
- Kept ChatGPT, Doubao and DeepSeek recognition routes and the existing text-polish selections unchanged. Realtime preview and final transcription remain separate requests and may be billed separately.
- Restored standard App, Edit and Window menus so native text fields support Select All, Cut, Copy and Paste across Settings, vocabulary, History search and Text Replacement prompts. The owner's Control-key editing shortcuts also route to the same native text actions.
- Hardened paste delivery with exact empty-composer placeholder receipts, a complete synthetic Command-V event sequence, and explicit delivered/unchanged/ambiguous outcomes. Focus loss or any other uncertainty remains ambiguous; ambiguous output is never resent or reported as pasted, while definitely unchanged output remains in the clipboard.
- Reused the verified paste path for one-shot injection by capturing the current Accessibility text target at output time.

## 0.6.0 (157)

- Rebuilt the Settings type scale for legibility: 34pt page titles, 22pt section titles, 18pt row titles, 16pt body text and 15pt supporting copy, with larger controls and row heights based on the current Apple HIG and the iOS/macOS 27 design refinements.
- Constrained the settings page to a 980pt readable column, widened the sidebar and enlarged History, Workflow and terminology content without changing their native structure.
- Moved save actions and save status into a fixed top action bar so critical controls remain visible and follow the macOS guidance to avoid critical bottom-of-window controls.

## 0.6.0 (155)

- Select the newly appended History attempt after “按当前流程重跑” or Retry, so a newer successful result cannot remain hidden behind an older failed attempt.
- Add a large “复制最终文本” action to the History text chain; it copies only the selected attempt’s accepted final text and stays disabled when that attempt has none.

## 0.6.0 (154)

- Corrected the credential action label so it reads “DeepSeek API Key” instead of repeating “API”.

## 0.6.0 (153)

- Renamed the user-facing DeepSeek route to DeepSeek API and removed third-party service naming from Settings, workflow explanations and error messages. The existing Keychain entry is retained, so the saved key does not need to be entered again.

## 0.6.0 (152)

- Restored the standard macOS Edit menu so text fields in the settings window support Undo, Redo, Cut, Copy, Paste, Delete and Select All with their normal keyboard shortcuts.
- Reworked the settings shell around `NavigationSplitView`, sidebar `List`, native `GroupBox` sections and semantic system typography. The Workflow stage map and History selection controls now use native segmented `Picker` and `List` selection.
- Replaced the transient key popover with a native credential sheet, made descriptive text selectable throughout Settings, and removed the text-column tap gesture that competed with selection.

## 0.6.0 (151)

- Added an explicit DeepSeek API workflow for complete-recording ASR and DeepSeek Flash text polish. Both stages use one independently stored DeepSeek API key, fixed destinations, no automatic provider switching, and no live-preview dependency.
- Added a one-click DeepSeek API workflow selection in Workflow while preserving independent recognition and polish choices. Missing DeepSeek API credentials block applying the route.
- Expanded the packaged credential identity and read-only compatibility report from four to five app-owned Keychain services.

## 0.6.0 (150)

- Added a read-only Models row to the menu-bar item that lists the live-preview source, final recognition and enabled text polish in processing order. It updates from saved workflow choices without changing providers.

## 0.6.0 (149)

- Reworked History into one fixed-screen detail: waveform first, two whole-flow actions, clickable stages with model labels, a word-level 校正 summary and three independently copyable text columns (ASR 原文, 对齐后, 润色输出). Removed the duplicate finalization artifact, stage-rerun row and processing-evidence block.
- Added an explicit live-preview source choice in the 录音 workflow stage: follow the recognizer, use Doubao streaming preview, or use Apple SpeechAnalyzer with ChatGPT recognition. The UI states when preview audio goes to Doubao.
- Fixed Doubao preview when final recognition remains ChatGPT: this combination now records mono 16 kHz PCM for the Doubao growing-WAV reader instead of silently failing on the configured 24 kHz file.
- Reworked the Listening HUD waveform from a center-mirrored glyph into a flat-bottom, nine-bar moving spectrum with independent bar heights and the existing ChatType palette.
- Aligned the HUD leading visual, title/description block, timer and inline controls to one shared bottom edge across recording, processing, success, error and retryable-error states.
- Made the Settings window open maximized to the built-in display’s visible frame, identified through `CGDisplayIsBuiltin`, with a first-screen fallback and minimum-size preservation.
- Clarified Account service capabilities as 实时预览, 识别 and 润色; removed duplicate permissions and the advanced compatible entry from Account; Apple availability now shows a green check; missing GLM/Qwen keys show red 需要填写.
- Clarified that ChatGPT Auth polish uses the ChatGPT account session at `chatgpt.com`, not an OpenAI Platform API key; displayed token values are local estimates, not billing.
- History now always archives aligned text, records the post-normalization correction input, and computes 校正 from that snapshot instead of counting ordinary formatting or terminology normalization as explicit corrections.

## 0.6.0 (148)

- Rebuilt Account, Workflow, Settings and History with a shared modern macOS layout: larger type, clearer section hierarchy, native status pills, grouped cards and a persistent, uncompressed save bar.
- Added a per-voice History workspace with lightweight metadata indexing, on-demand full-record loading, status filters, original-audio playback and four independently copyable text artifacts.
- Added stage-level re-transcription and re-polish attempts that preserve the primary full-flow result; retry now uses the selected attempt's original route.
- Reduced launch work by hydrating only interrupted recordings instead of every saved history snapshot.

## 0.6.0 (134)

- Combine Dictation and Terminology into Workflow, with custom phrases in Align and Replacement in Correct. Recognition, polish and output remain independently configurable.
- Show ChatGPT, Doubao IME installation, Apple local preview, GLM, Qwen and compatible recovery in Account, with status labels distinguishing installation, saved credentials and request availability.
- Keep Settings responsive by loading metadata/history off the UI thread, reading history only on demand and restoring only the displayed recordings’ snapshots. History refreshes preserve live updates and previous data on errors.

## Next

- Add isolated real-time preview/polish research and an explicit process-local, one-request timeout harness for real Retry acceptance; keep normal startup and production routing unchanged
- Require a writable, focused text control before auto-paste, recheck after restoring the original app, and retain the transcript in the clipboard when focus is unavailable
- Reject incomplete text-polish responses and keep the aligned transcript; refresh account credentials only for a 401, without retrying a 403 challenge
- Preserve known English words and recognized acronyms during fuzzy term alignment, including Provider and MCP server
- Add isolated text-polish evaluation with explicit completed-result timing, requested/reported models and real token usage; keep production model and prompt selection unchanged

- Added an installed-app, read-only Apple Contacts report with private local duplicate candidates, per-card source links, and an offline layered name catalog; live dictation and the existing vocabulary remain unchanged

- Cached derived ASR hint ordering and polish glossary keys without changing the selected model, prompt bytes, vocabulary, or whole-transcript rewrite flow; added per-stage and per-attempt latency observations
- Added optional Beijing Qwen Flash whole-transcript polish with an independent Keychain key, fixed non-thinking streaming request, and paired fidelity/latency acceptance before changing the selected provider
- Kept connection-test results bound to the current provider and request during provider changes

- Added bottom multiline live preview with full-text scrolling and stable manual placement; geometry refresh preserves terminal auto-hide deadlines
- Added the owner-approved optional GLM-4.7-Flash polish route with an independent Keychain API key, fixed destination, and the existing whole-transcript prompt and fallback

- Automatically retry AI Polish once when a successful response is suspiciously truncated, while preserving the normalized transcript if the retry is also incomplete
- Detect microphone-input dropouts during recording and reject long digital-silence tails before transcription, preserving the audio instead of pasting an incomplete result
- Replaced the stale provider-key fallback matrix with explicit polish selection and separate Keychain-backed GLM credentials
- Restored menu-bar-only startup, Settings access, and `Cmd+Q` lifecycle behavior without a Dock icon or an unsolicited launch window
- Moved ChatGPT sign-in to the official device-code flow and surfaced the code, copy action, and user guidance inside ChatType
- Added the OAuth account-context request contract required by the private ChatGPT transcription path and preserved recordings when Cloudflare returns a challenge
- Kept ChatGPT Managed Auth and user-selected OpenAI-Compatible recovery as the two transcription route IDs; managed live recognition on macOS 26+ uses the approved local SpeechAnalyzer path
- Added bounded incident diagnostics, billing/provider policy checks, and an installed-app acceptance matrix
- Restored the approved dynamic menu-bar icon after an unauthorized text-label regression and added visual-ownership regression gates

## 0.5.1

- Fixed AI Polish requests against the ChatGPT-backed Codex Responses endpoint by using the supported streaming, non-stored request shape
- Added visible AI Polish attempt, success, and failure accounting so Settings no longer hides backend failures as ordinary ASR runs
- Updated release metadata for `v0.5.1`

## 0.5.0

- Added a hybrid post-ASR text-polish pipeline for long dictation: ASR output is normalized, optionally rewritten by a configured text model, then normalized again before paste
- Added ChatGPT Auth-only text polish for long dictation, without separate provider API keys
- Reworked Settings into a workflow sidebar with Account, Dictation, AI Polish, Terminology, Paste, and Advanced sections
- Added token-estimate metadata for text polish in Settings and latency logs
- Increased terminology recall for accented Latin ASR drift while continuing to protect technical literals
- Updated release metadata for `v0.5.0`

- Added ChatType-owned ChatGPT sign-in and Keychain-backed local session storage so the default route no longer depends on Codex login state
- Added bounded recovery for private ChatGPT transcription failures: Cloudflare `403` now skips token refresh, tries the private endpoint up to three times, keeps the recorded audio on failure, and exposes a HUD Retry action
- Defaulted `Restore clipboard after paste` to off so the latest transcript stays available for manual `Cmd+V` recovery
- Tightened paste safety so ChatType only reports `Pasted transcript` when an editable focus signal exists; otherwise it leaves the transcript in the clipboard
- Added regression coverage for Codex placeholder artifacts and no-focus clipboard fallback behavior

## 0.1.2

- Added manual TypeWhisper terminology import in Settings and persisted the imported glossary into `~/Library/Application Support/ChatType/config.json`
- Added stronger deterministic post-STT terminology alignment without reintroducing a second AI cleanup pass
- Exposed exact and fuzzy terminology-alignment metrics in the dictation pipeline and test suite
- Updated public docs, release notes, landing page, and packaging metadata for the `v0.1.2` release surface

## 0.1.0

- Established `ChatType` as the launch product name across the app, packaging, and docs
- Made the local ChatGPT account route the default transcription path
- Simplified the main product to a single-stage STT flow instead of a second cleanup pass
- Added fixed transcription prompting plus hidden `transcription.hintTerms` for term preservation
- Added desktop-auth warm caching and per-dictation latency logging
- Added a packaged benchmark path via `scripts/benchmark_stt.sh`
- Added runtime setup states for missing host app, missing ChatGPT login, and missing desktop token
- Reworked Settings into a setup-first onboarding surface with microphone and Accessibility checks
- Moved `OpenAI-Compatible` transcription into an advanced recovery position
- Renamed packaged assets to `dist/ChatType.app`, `dist/ChatType-0.1.0-macos-arm64.zip`, and `dist/ChatType-0.1.0-macos-arm64.dmg`
- Added Homebrew Cask packaging metadata support under `packaging/homebrew/Casks/`

### Recording preservation (2026-10-07)

- Persist original audio from capture start with a private durable journal; refuse capture if storage cannot be prepared.
- Keep audio after cancellation, processing and history display limits; recover unfinished WAV recordings on relaunch.

## 0.5.1 (122) — Control panel

- Consolidate accounts, transcription and text-polish models; add an inspectable six-step processing flow.
- Combine Dictation and polish behavior, merge local preferences into Settings, and support the macOS login item.
- Search and filter a virtualized bilingual terminology library. Keep explicit final-text correction separate from macOS input shortcuts.
- Import WeChat names through the existing read tool, merging into the latest draft. Back up and migrate legacy shortcut rules without retaining shortcut aliases.

- Ship optimized release binaries; reset page scroll on navigation and keep save feedback in one place.
- Normalize imported Chinese name fragments fully in one pass so reloading does not split the library again.
