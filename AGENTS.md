# ChatType Runbook

每个可独立验收的新目标各开一条短 Issue，绑定一名新专员。不得向旧案追加新目标。原验收范围内的补证、退修与收尾沿原案办理。保留既有授权、暂停和唯一写入权，不经主管中转。

## 岗位分工

- **专员** 在原案授权范围办理具体任务，核实交付结果，记录证据、未验项和阻塞。共享现场由一人写入。

**交付与验收**　用可复现输入核结果与耗时，检查中断恢复、重复输入和内容完整性。

## 团队项目职责

- 目标和重要取舍由用户决定，秘书记录并核对；本项目正式任务与跨组织公文通过 GitHub Issue／PR 流转，项目组内部在已授权范围使用 A2A。
- 共用制度以 [Cabinet/TEAM.md](https://github.com/smart-shadow/Cabinet/blob/main/TEAM.md) 为正本，版本校验见[六、制度与跨端同步](https://github.com/smart-shadow/Cabinet/blob/main/TEAM.md#六制度与跨端同步)和[12.4 制度与跨端同步](https://github.com/smart-shadow/Cabinet/blob/main/TEAM.md#124-制度与跨端同步)。本仓 `AGENTS.md` 保留当前项目专业边界和执行方法。
研究、内容和其他专业事项按实际需要选用相应 Skill。
- 三个入口的准入、Issue／专员绑定、标题和闭环沿 [TEAM.md 直接交办准入与执行身份绑定](https://github.com/smart-shadow/Cabinet/blob/main/TEAM.md#直接交办准入与执行身份绑定) 办理：GitHub Issue 入口、Codex 找承办专员入口、用户直接创建任务入口。本仓不另立重复政策；真实任务在原 Issue 或 PR 记录实际加载的 Skill、落实的检查和可复核结果。

## 项目决策与事件办理

- 秘书按团队现行正本办理接单、澄清、查重、分派、协调与验收；除实际交办、Codex Queue 来件、原 Issue／PR 进展和专员回件外，既有正式定时触发仍照常办理，保持既有授权、暂停、待答、`unknown` 和唯一 writer；本仓规则不新增调度，也不改变既有调度。
- A2A 按接收方角色路由。Issue 读回、对应角色投递回执、实际消费和实际开工分别举证。
先在唯一 Issue 写清目标、来源、授权、交付物、验收条件、责任人、唯一 writer、暂停／待答和下一动作并读回；随后向已绑定专员官方直投。A2A 必须带原 Issue 链接并复述同版目标、交付物、验收条件、授权边界和返回要求；Issue 或 A2A 任一侧缺失、读回失败或内容冲突，不称正式派工。
- 专员完成回程采用双写闭环。回件地址由已核秘书登记解析，不手填收件线程号；发送前可省略 `--send` 先核对。发送回执只证明已提交回件，不证明已消费、验收或结案；不得以 GitHub 自动提醒或“秘书知道我在看”替代完成回件。Issue／PR 是事实层，A2A 是通知层，秘书消费和验收是验收层。
- 每项投递读回后继续本次其余目标，全部取得回执或登记阻塞后统一回报。回执齐备后不得继续巡办、轮询、催办、原地等待或处理无关待办；本轮未处理的检查项保留给下一正式触发或原案事件，下一回合从上一成功水位重扫。回复写清原 Issue、实际承办入口、当前证明层级和用户是否仍需动作；不在同一回合等待 ACK、Queue 消费、实际开工、构建、安装、发布、设备验收或最终完成，也不为“看它跑完”重复轮询、人工催办或另建任务。实际消费、开工和后续成果由原 Issue／PR、专员回件或既有正式触发在后续回合核验。已有暂停、共享现场唯一 writer 和安全止损保持原状；用户明确要求本轮持续盯办时按该明确要求办理。本项目不因此启用或恢复任何调度。
- 用户可见回复按当次任务直接说明结果、当前状态、证据、未验项和下一动作，不套跨线程消息格式。跨线程 A2A 才使用现行消息模板的五节、固定句和机读尾；用户可见回复不是 A2A，不带来源行、A2A 固定句或机读尾。确需用户决定业务、范围、授权、验收、返工、继续或暂停时，只给原 Issue 链接并按现行 `## 建议与选项` 办理；不以本仓规则改变调度或恢复任何已暂停自动化。
- 正式事项有 Project 时，仍以原 Issue 和 TEAM §12.1 的阶段为进度与审批正本。交办返回只证明 Issue 读回和对应角色投递结果，不得写成已消费、已开工或已验收。
- 团队任务需要用户决定业务、授权、范围、验收、返工、继续或暂停时，唯一常规入口是唯一原 Issue 正文的 `## 建议与选项`。专员不得在 Codex 任务线程使用原生 Ask、`request_user_input*` 或自由文本选项呈请这类决定；仅用户本人认证挑战或平台强制且无法在 Issue 完成的操作可使用宿主即时交互。
- 原 Issue 中应写明一个问题、推荐做法、A/B/C 实际方案、各方案影响和答复后的动作，并提供可点击复选框与「确认以上选择」，单选和多选均须明确确认当前选集；保留 `decision_key`、`fact_revision`、`return_to`。用户可直接评论明确选择或在勾选后确认。
- 同一 `decision_key`／`fact_revision` 已呈请后不重复发卡或催选；答复回写原 Issue 一次后由原承办继续。存量未答卡只在唯一原 Issue 迁移一次，保留原决定键和事实版本；已答决定按真实答复继续，归属或答复无法核实的保留 `unknown`，不得视为默认。已有原 Issue 时，补充办理依据、事实或凭证也沿该 Issue；尚无 Issue 的纯问答、事实核实可保留原对话，出现上述选择时先按独立目标建新案，同一在途请求沿原案。

## iOS 真机测试

- 本项目当前是 macOS 应用，没有独立 iOS Skill 或 iOS 实现；若本项目今后承担真实 iPhone／iPad 调试或验收，实际入口仍是本根规则。真机操作只使用 Ghosthand Skill／CLI 的截图、设备端 OCR、点击、滑动、输入和日志能力，禁止 XCUITest、XCUIAutomation、Appium／WDA 或其他 UI Automation。
- Simulator 上的 Swift Testing、单元／集成测试和必要的语义 UI 测试可以使用，但不能替代真机证据。Ghosthand 不可用、设备未连接或签名／配对失败时，按工具故障记录阻点、影响和恢复条件，禁止回退 UI Automation。
- 真机证据至少记录 Ghosthand 版本、实际设备与 OS、构建号、目标旅程、关键截图／OCR、操作结果和未验项。首个适用真机任务必须记录实际采用；只收到通知、只安装 Ghosthand 或只修改文档都不算 `adopted`。

## Repo Scope

专员在既有主 Issue 核对授权、原专员、暂停、待答和结果未知的操作。每项实施只绑定一个原案和一名专员，仅在原验收范围内沿原线程办理；在 Issue 记录线程 ID，在该线程记录原案 URL，并读回标题 `专员 #<编号>｜<具体事项>`。普通讨论无需立项。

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

- 优先使用平台官方专用接口。需要操作 Mac 界面时优先使用 Skydive（`@oai/sky`）。OCU 仅用于 ChatGPT App 等已确认 Skydive 受限且操作已获授权的环境。超时、连接失败或多窗口不能作为切换理由。
- 先核对安装路径、任务归属、PID、`window_id` 和显示器 UUID。测试窗口使用内屏（`CGDisplayIsBuiltin=1`）。同一现场只有一名写入者，保留用户草稿，未经授权不接管人工窗口。无法安全定位时停止该动作。
- 优先后台定向操作，通过同一入口读回。成功即止。结果未知先查账，禁止盲目重放。只有确认后台失败且未生效，才在原授权内对同一目标、同一动作前台重试一次并读回，无需因转前台重复请示。
- 设置窗口未枚举、最小化或不在当前 Space 时，由验收者通过已核实的 ChatType 进程自己的菜单恢复，并重新核对窗口身份。首次查询失败不能要求用户代开。确需本人认证或无法安全完成时才请求介入。
- 本次 ChatType 表单已复现：AXSetValue 可改变文本框显示但不触发 SwiftUI 绑定。输入验收必须核焦点、实际编辑事件和按钮启用状态；Add Term 后核列表计数/搜索，应用后核持久配置，录音后核该次词库快照。工具 `ok`、输入框文字或“已应用”提示不能单独证明词条生效。未知动作先读回，不盲目重复添加。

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

1. 新增或调小任何上限、槽位、名额、闸门、门槛、退避（包括并发数、负载准入、超时退避等）时，PR 正文须单列「新增限制」一节，写明位置、默认值和依据，经仓库负责人定稿后才可合并。此类改动不得绕过 PR 直接进入 main。
2. 资源类参数默认不限、只观测；确需限制时须通过显式配置开启，不得在代码中写死最大值。外部硬限制（如外部接口限流、部署锁）须在注释中写明来源。

### Limit-change rules (English translation)

1. When adding or lowering any limit, slot count, quota, gate, threshold, or backoff (including concurrency, load admission, and timeout backoff), the PR body must include a separate “新增限制” (New limits) section stating the location, default value, and rationale. The repository owner must finalize the change before it can be merged. Such changes must not bypass a PR to enter main directly.
2. Resource parameters default to unlimited operation with observation only. Any necessary limit must be enabled through explicit configuration; do not hard-code maximum values. Comments must cite the source of external hard limits, such as external API rate limits or deployment locks.

## 合并前评审

合并前须等待 Codex 自动评审完成，且评审意见已全部处理清零（无未解决的阻塞性评论）之后，方可合并。不得在评审结果出来之前合并。

### Pre-merge review (English translation)

Before merging, wait for Codex automatic review to finish and address all review feedback, leaving no unresolved blocking comments. Do not merge before the review results are available.

在原案授权范围内，核输入、润色保真和安装版交互。

仅在 SmartShadow 自然巡检时，先读 [TEAM.md 现行巡检条款](https://github.com/smart-shadow/Cabinet/blob/main/TEAM.md#a40-巡检与秘书逐案接办)及本根 AGENTS.md，再读本根[主管巡检点.md](主管巡检点.md)最新版，逐项执行并记录版本、结果和缺口。
