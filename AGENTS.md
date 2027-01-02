# ChatType Runbook

按[团队接单规则](https://github.com/felixlark/smart-shadow/blob/main/TEAM.md#直接交办准入与执行身份绑定)核原案、授权和暂停。独立新目标一案一名新专员，补证退修沿原案。秘书直连专员，决定与成果按原案 C1–C5 读回。跨线程按[角色矩阵](https://github.com/felixlark/smart-shadow/blob/main/TEAM.md#a2a-角色矩阵)优先原生 Queue，忙碌或未知必须排队，仅确认空闲可直接启动。

按事项查[九部门入口速查](https://github.com/felixlark/smart-shadow/blob/main/TEAM.md#项目组采用部门-skill)。工程从 Development 进入，实施前读 professional-engineering-baseline，再按需加载 GSE。各功能独立使用 Codex Worktree 和 PR，仅互斥实际冲突写入。保留在途改动，未知先对账，按授权交付并实测。

涉及 iPhone／iPad 真机时，先读[真机测试与证据](https://github.com/felixlark/smart-shadow/blob/main/TEAM.md#ios-真机测试入口)。真机操作只用 Ghosthand。发生故障时暂停受影响的操作，保留真机验收缺口。iOS UI 自动化仅限模拟器，模拟器结果单列，真机验收以真机实测为准。

本项目是 macOS 应用。

合并前处理实质评审意见，完成项目必需检查和风险审查。指定云评审渠道仅在项目要求时作为合并条件。

**交付与验收**　用可复现输入核结果与耗时，检查中断恢复、重复输入和内容完整性。

## Repo Scope

同一工作树、设置栈集成及安装现场各由一名已登记的写入人操作。接手前在原案记录候选、未提交改动归属与交接状态；保留暂停事项，先对账结果未知的操作。从干净的集成基线提交 PR，评审通过后按依赖集成。

秘书分别核对候选、评审、合并、安装和受影响的真实用户旅程。

- Owner/escalation: the user for product behavior, installed app state, and release copy.
- This repo owns the native macOS dictation app `ChatType`, packaged output under `dist/`, and the installed app path `/Applications/ChatType.app`.
- The live app path is authoritative for permission and interaction verification; `dist/ChatType.app` is packaging output only.

## Canonical Commands

- Local harness: `script/build_and_run.sh`
- Test/check harness: `scripts/check.sh`
- Package app: `scripts/package_app.sh`
- Install packaged app: `scripts/install_app.sh`
- Visual acceptance: `./scripts/visual_acceptance.sh --install`
- Installed app smoke: `scripts/check_packaged_app.sh`
- Read-only incident doctor: `scripts/doctor.sh`
- Incident and acceptance rules: `docs/operations.md`

## Routine Operations

| Trigger | Command | Expected Result | Failure Recovery |
| --- | --- | --- | --- |
| Implement app behavior fix | `scripts/check.sh` | Unit/integration checks pass | Fix the first failing test; keep paste/permission regressions covered |
| Ship usable local build | `scripts/package_app.sh` then `scripts/install_app.sh` | Fresh `dist/ChatType.app` is installed to `/Applications/ChatType.app` | Rebuild and reinstall; never launch directly from `dist` for live verification |
| Run visual acceptance | `./scripts/visual_acceptance.sh --install` | Installed app launches through LaunchServices in overlay demo mode and captures recording/processing/result/error/retryable-error evidence | Inspect generated artifact directory, fix the HUD/state mismatch, and rerun |
| Verify first-run permissions | Reset TCC for installed app path, then launch `/Applications/ChatType.app` | System permission prompt fires from `not determined` state | Do not let setup preflights request permissions before the first-run path is observed |

## Troubleshooting

| Trigger | Command | Expected Result | Failure Recovery |
| --- | --- | --- | --- |
| Output pastes into the wrong place | Inspect focused editable target and run the installed app path | Text pastes only when a focused editable target exists; otherwise it stays in clipboard | Keep paste behavior conservative and debug AX/direct insertion path before changing STT cleanup |
| HUD or hotkey interaction changed | Follow [Verification](#verification) on the installed app | `F5` starts/stops, `ESC` cancels, inline close cancels, retry/re-entry works | Fix source, rebuild, reinstall, and rerun the full interaction branch |
| Permission flow regresses | Clean TCC state and installed app launch | Accessibility/Microphone prompts appear in the expected order | Add or update automated ordering tests, then repeat installed-app proof |

## Incident Response Gates

- Before changing code, run `scripts/doctor.sh` and classify the failure as installation, lifecycle/UI, ChatType login, browser callback, transcription transport, or TCC permission. Record one current hypothesis; do not modify multiple layers to chase one symptom.
- A browser callback error does not prove ChatType login failed, and a `Ready` login state does not prove transcription works. Verify login and the business request separately.
- Classify the first `403` with HTML/Cloudflare evidence as a challenge. Do not refresh the token or call it ordinary network fluctuation; never exceed the product's bounded policy of three automatic attempts and one attempt for an explicit manual Retry.
- Never use `security find-generic-password -w` for diagnosis. Inspect Keychain entry metadata or use the signed installed app without logging secrets.
- TCC and privacy flows must launch `/Applications/ChatType.app` through LaunchServices. Never validate permissions by directly executing `Contents/MacOS/ChatType`.
- Unit tests must inject Keychain, browser, microphone, Accessibility, and network boundaries; tests may not open real system prompts.
- Keep diagnostic output bounded: safe config fields only, 15 minutes of targeted logs, at most 20 status lines, and no full Cloudflare body or terminology dictionary.

## Provider And Billing Gates

- Without explicit authorization in the current request, do not call or add any metered/pay-per-use endpoint, including `api.openai.com/v1/audio/transcriptions`. A ChatGPT OAuth token is not evidence that an OpenAI Platform request is free.
- ChatGPT OAuth tokens may go only to fixed, audited official OpenAI/ChatGPT account hosts. Never send them to a user-defined compatible endpoint.
- Adding a provider, network domain, Cookie dependency, system permission, or data destination is a product/privacy decision. Explain billing, credentials, data movement, quality, and failure behavior and obtain the user's approval before implementation.
- Do not add proxy settings, extract browser Cookies, or automate around Cloudflare challenges.

## Verification

- 优先使用平台官方专用接口。需要操作 Mac 界面时优先使用 Skydive（`@oai/sky`）。OCU 仅用于 ChatGPT App 等已确认 Skydive 受限且操作已获授权的环境。遇到超时、连接失败或多个窗口时，先在原入口排查连接与目标窗口，切换 OCU 须另有 Skydive 能力受限的明确证据。
- 核对安装路径、任务归属与操作目标，按需核对 PID、`window_id`。日常选用干扰最小的窗口，内屏和外接屏均可使用。仅在用户接手或专项位置验收时按全局设备细则 §3.4 核验位置。保留用户草稿和无关窗口，接管人工窗口须获授权。目标不明时另开任务窗口或改用可准确定位的入口。
- 优先后台定向操作并读回，同一现场保持唯一写入者。成功即止，结果未知时先按原操作查账。后台不支持或确认未生效后，可在原授权内转前台，按实际原因修复并复验。
- 设置窗口未枚举、已最小化或位于其他 Space 时，验收者通过已核实的 ChatType 进程自身菜单恢复窗口，重新核对窗口身份。首次查询失败由验收者自行排查。仅在确需本人认证或无法安全完成时请求用户介入。
- ChatType 表单已复现 AXSetValue 改变显示文字而 SwiftUI 绑定仍保留旧值。工具 `ok`、输入框文字和“已应用”提示仅作辅助证据。验收时必须核对焦点、实际编辑事件和按钮启用状态。Add Term 后核列表计数和搜索结果，应用后核持久配置，录音后核该次词库快照。添加结果未知时先读回，确认原操作未生效且已结束后才可补加。

- Verification ladder: unit tests, integration tests, then real installed-app user-flow testing. The first two are prechecks only.
- For installed-app interaction checks, focus an authorized, editable test target, start with `F5`, stop with `F5`, cancel with `ESC`, cancel with inline close, retry after cancel/error, and observe paste-versus-clipboard result.
- For closeouts, report the installed-app user flow exercised, the live verification path, the exact outcome observed, and the live ChatType state left for review.
- After build, install, scripted visual acceptance, or interaction acceptance, relaunch `/Applications/ChatType.app` as the normal installed app and leave it running. General ship closeouts should leave the menu bar app running; Settings or Terminologies work should leave that window visible when practical.
- Report `implemented`, `checked`, `packaged`, `installed`, `live accepted`, and `left running` as separate gates. A permission prompt, browser callback, upstream challenge, or unverified fallback makes the result partial, not complete.
- For auth/transcription changes, use the fixed matrix in `docs/operations.md`: cold menu-bar launch, no Dock icon/window, Settings access, `Cmd+Q`, device-code UX, login persistence, real `F5` audio, truthful error classification, Retry preservation, injection/clipboard behavior, and final normal runtime.

## Release/Deploy

- "Ship it" means run the canonical harness, build, install to `/Applications/ChatType.app`, validate installed behavior, and keep release-facing docs current.
- After any fix reaches test/acceptance green, reinstall the freshly built app, launch `/Applications/ChatType.app`, verify ChatType is still running, and leave it running before reporting completion.
- Launch copy should describe the real public path: local Codex desktop login, `F5` to record, transcription, and paste-versus-clipboard fallback.

## Guardrails

- Preserve the single-trigger workflow: `F5` starts recording and `F5` stops recording.
- the user pinned the local keyboard arrangement on 2026-11-14: Doubao IME uses physical `Fn`; ChatType uses physical `F5`. On this Mac Karabiner translates F5 to F18 and ChatType's `hotkeyKeyCode` is **79**, not the portable default 96. Preserve `~/Library/Application Support/ChatType/keyboard-binding.json`, the selected Karabiner profile's F5→F18 mapping, and Doubao's Fn selection across upgrades/reinstalls. Never reset this Mac to keycode 96 or reintroduce the old Fn+F5 Codex Plus launcher alias. The installer reapplies this explicitly enrolled local policy; other users keep their choices.
- Treat the existing app icon, menu-bar icon renderer, product name, colors, and other brand visuals as owner-controlled invariants. Lifecycle, authentication, transcription, and reliability fixes may not alter them without the user's explicit approval in the current request.
- A visual change requires a before/after installed-app comparison and explicit approval. Checking that a menu-bar item merely exists does not prove that its approved appearance was preserved.
- Do not run `ChatType.app` directly from `dist`.
- Do not end a ChatType closeout with `pkill -x ChatType`, quit, or close. `scripts/install_app.sh` may stop the old app before replacing `/Applications/ChatType.app`, and visual demo scripts may stop transient overlay-demo processes, but final closeout must restore the normal installed runtime.
- Keep `.notDetermined` permission paths as their own regression surface.
- Keep the private ChatGPT backend dependency explicit in docs and UX; do not describe it as a stable public API.
- Keep `OpenAI-Compatible` positioned as advanced recovery, not the default public story.
- the user approved the Doubao implementation and default on 2026-11-14. Transcription has four explicit routes: `doubaoIME`, preserved `chatGPTManagedAuth`, `deepSeek`, and advanced `openAICompatible`. Fresh configurations default to Doubao ASR and Doubao text organization; existing saved selections are preserved. ASR and polish can be selected independently in Dictation. The `deepSeek` route sends the complete recording to the fixed DeepSeek API ASR endpoint; DeepSeek Flash polish uses the same app-owned DeepSeek API key and fixed Chat Completions endpoint. DeepSeek ASR accepts no prompt or hint fields. Never switch providers automatically after failure.
- Doubao uses fixed settings, frontier-audio WebSocket and IME text-organization hosts, app-owned configuration credentials in Keychain, and bundled signed Opus. No browser Cookies or existing Doubao IME credentials are exported. These are private, version-sensitive endpoints; successful probes establish neither a billing guarantee nor public API stability.
- Keep raw audio and each attempt's route snapshot, ASR/partial ASR, polish inputs/outputs, final text and errors in private local history. Seal successful stages before injection; processing failure must not paste partial text. Cancel closes the independent live cloud task while preserving the recording. Retry reuses the attempt's original routes; interrupted audio requires an explicit partial replay decision.
- the user approved Stage A quality restoration on 2026-11-10: on macOS 26+, Apple SpeechAnalyzer provides live preview; the complete recording is uploaded to the original ChatGPT account for final transcription, followed by the existing terminology alignment and whole-transcript ChatGPT polish. This supersedes B0 local final ASR. Earlier macOS versions and explicitly selected compatible recovery retain their existing paths. Keep `fastResults` with `volatileResults` for live text. Model capability must be checked by actual preparation; an AssetInventory status alone must not block an available engine. Further cloud polish providers require their own credentials/data destination decision.

## Known State

- `dist/ChatType.app` is build output only.
- `/Applications/ChatType.app` is the app path for launch, permission, LaunchAgent, and user-flow proof.

## Browser Automation Constraint
- Follow the global `~/.codex/AGENTS.md` browser/GUI routing. Keep only this project's URL, account, extension, fixture, viewport, and acceptance details here; do not promote Chrome or `chrome-use` to a project-wide default.
- Keep only repo-specific verification surfaces here; do not copy the full global policy block into this runbook.

## 限制类改动规则

1. 新增或调小任何上限、槽位、名额、闸门、门槛、退避（包括并发数、负载准入、超时退避等）时，PR 正文须单列「新增限制」一节，写明位置、默认值和依据。此类改动只能通过 PR 合入 main。
2. 资源类参数默认仅观测，无上限。确需限制时，必须通过显式配置启用。最大值仅从配置读取。外部接口限流、部署锁等硬限制须在注释中注明来源。

在原案授权范围内，核输入、润色保真和安装版交互。

SmartShadow 自然触发本组织巡检时，当轮主管按[主管巡检与上报条件](https://github.com/felixlark/smart-shadow/blob/main/TEAM.md#a40-巡检与秘书逐案接办)履职，逐项核对本根[主管巡检点](#主管巡检点)。

## 主管巡检点

### chat-type 巡检点

SmartShadow 错峰巡检时，本组织主管按[主管巡检与上报条件](https://github.com/felixlark/smart-shadow/blob/main/TEAM.md#a40-巡检与秘书逐案接办)核对以下专项，在组织内办理、复验并回原案。

#### 专项核查

抽核转写样本的输入完整性、耗时与重复插入记录。中断后的续写须能追溯到同一份输入，记录缺失段，勿复制原音频或私密正文。
