import AppKit
import AVFoundation
import ApplicationServices
import Combine
import SwiftUI

extension PreferencesView {
    var accountOverviewCard: some View {
        settingsCard(
            title: "服务",
            subtitle: "每项服务标明实时预览、识别和润色能力；绿色表示当前可用或凭据已保存，红色表示仍需配置。权限统一在 Settings 管理。"
        ) {
            providerRow(
                "ChatGPT Account",
                status: chatGPTAccountStatus.title,
                ready: providers.value.checked ? chatGPTAccountStatus.isReady : nil,
                capabilities: [.recognition, .polish],
                detail: "识别完整录音 · 润色使用账户会话 · \(authSnapshot.userEmail ?? authSnapshot.detail)",
                accessory: {
                    if authSnapshot.state == .ready || authSnapshot.state == .expired {
                        chatGPTAccountMenu
                    }
                }
            )
            if !chatGPTAccountStatus.isReady {
                chatGPTSetupActions
            }
            Divider()
            providerRow(
                "OpenAI API",
                status: providers.value.checked ? (openAIKeySaved ? "已保存" : "需要填写") : "检查中…",
                ready: providers.value.checked ? openAIKeySaved : nil,
                capabilities: [.livePreview, .recognition],
                detail: "实时预览 \(OpenAIRealtimeProtocol.model) · 最终识别 \(config.transcription.openAIModel) · \(URL(string: config.transcription.openAITranscriptionURL)?.host ?? "配置端点") · 独立 Keychain；官方端点按量计费。",
                accessory: {
                    ServiceKeyButton(
                        title: "OpenAI",
                        text: $openAIKeyInput,
                        saved: openAIKeySaved,
                        save: saveOpenAIKey
                    )
                }
            )
            Divider()
            providerRow(
                "Doubao IME",
                status: !providers.value.checked ? "检查中…" : providers.value.doubaoInstalled ? "已安装" : "未安装",
                ready: providers.value.checked ? providers.value.doubaoInstalled : nil,
                capabilities: [.livePreview, .recognition, .polish],
                detail: "实时预览/完整识别/文字整理由服务端选模型；安装状态不代表云端已验证。"
            )
            Divider()
            providerRow(
                "Apple SpeechAnalyzer",
                status: LocalSpeechPreviewAvailability.isAvailable ? "可用" : "不可用",
                ready: LocalSpeechPreviewAvailability.isAvailable,
                capabilities: [.livePreview],
                detail: "本机预览，仅配合 ChatGPT 识别；不生成最终转写。"
            )
            Divider()
            providerRow(
                "GLM",
                status: providers.value.checked ? (glmKeySaved ? "已保存" : "需要填写") : "检查中…",
                ready: providers.value.checked ? glmKeySaved : nil,
                capabilities: [.polish],
                detail: "GLM-4.7-Flash · 智谱额度与计费；保存密钥不等于请求已验证。",
                accessory: {
                    ServiceKeyButton(
                        title: "GLM",
                        text: $glmKeyInput,
                        saved: glmKeySaved,
                        save: saveGLMKey
                    )
                }
            )
            Divider()
            providerRow(
                "Qwen",
                status: providers.value.checked ? (qwenKeySaved ? "已保存" : "需要填写") : "检查中…",
                ready: providers.value.checked ? qwenKeySaved : nil,
                capabilities: [.polish],
                detail: "Qwen Flash · 北京地域；免费额度后按量计费。保存密钥不等于请求已验证。",
                accessory: {
                    ServiceKeyButton(
                        title: "Qwen",
                        text: $qwenKeyInput,
                        saved: qwenKeySaved,
                        save: saveQwenKey
                    )
                }
            )
            Divider()
            providerRow(
                "DeepSeek API",
                status: providers.value.checked ? (markpipeKeySaved ? "已保存" : "需要填写") : "检查中…",
                ready: providers.value.checked ? markpipeKeySaved : nil,
                capabilities: [.recognition, .polish],
                detail: "DeepSeek API ASR + DeepSeek Flash；识别与润色共用这一把 DeepSeek API key。保存密钥不等于请求已验证。",
                accessory: {
                    ServiceKeyButton(
                        title: "DeepSeek",
                        text: $markpipeKeyInput,
                        saved: markpipeKeySaved,
                        save: saveMarkpipeKey
                    )
                }
            )
            if let terminologyImportMessage {
                Text(terminologyImportMessage).font(SettingsTypography.detail).foregroundStyle(terminologyImportIsError ? .red : .secondary)
            }
            if let textPolishMessage {
                Text(textPolishMessage).font(SettingsTypography.detail).foregroundStyle(textPolishMessageIsError ? .red : .secondary)
            }
            Button("刷新服务状态") { providers.refresh() }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(providers.isLoading)
        }
    }

    var chatGPTAccountMenu: some View {
        Menu {
            Button("刷新会话") {
                Task {
                    _ = try? await authManager.refreshAccessToken()
                    await MainActor.run {
                        authSnapshot = authManager.authSnapshot()
                    }
                }
            }
            Divider()
            Button("退出登录", role: .destructive) {
                do {
                    try authManager.signOut()
                    authSnapshot = authManager.authSnapshot()
                } catch {
                    terminologyImportMessage = error.localizedDescription
                    terminologyImportIsError = true
                }
            }
        } label: {
            Label("账户操作", systemImage: "ellipsis.circle")
                .font(SettingsTypography.bodyEmphasis)
                .padding(.horizontal, 10)
                .frame(minHeight: 32)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("刷新 ChatGPT 会话或退出登录")
    }

    func providerRow<Accessory: View>(
        _ title: String,
        status: String,
        ready: Bool?,
        capabilities: [ServiceCapability],
        detail: String,
        @ViewBuilder accessory: () -> Accessory = { EmptyView() }
    ) -> some View {
        let tone: SettingsStatusTone = ready == true ? .ready : ready == false ? .error : .neutral
        return HStack(alignment: .top, spacing: 16) {
            SettingsIconBadge(symbol: providerSymbol(title), tone: tone, size: 40)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 10) {
                    Text(title)
                        .font(SettingsTypography.rowTitle)
                    Text(capabilities.map(\.rawValue).joined(separator: " · "))
                        .font(SettingsTypography.detail)
                        .foregroundStyle(.secondary)
                    Spacer()
                    accessory()
                    SettingsStatusPill(text: localizedProviderStatus(status), tone: tone)
                }
                Text(detail)
                    .font(SettingsTypography.detail)
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .padding(.vertical, 10)
        .accessibilityIdentifier("provider-" + title)
    }

    private func providerSymbol(_ title: String) -> String {
        if title.hasPrefix("ChatGPT") { return "bubble.left.and.bubble.right" }
        if title.hasPrefix("Doubao") { return "waveform" }
        if title.hasPrefix("Apple") { return "waveform.badge.mic" }
        if title.hasPrefix("GLM") || title.hasPrefix("Qwen") || title.hasPrefix("DeepSeek") { return "key" }
        return "terminal"
    }

    private func localizedProviderStatus(_ status: String) -> String {
        switch status {
        case "Ready": return "已连接"
        case "Needs attention": return "需要处理"
        case "Not connected": return "未连接"
        case "Checking…": return "检查中…"
        case "检查中…": return "检查中…"
        case "Installed": return "已安装"
        case "Not installed": return "未安装"
        case "Key saved": return "密钥已保存"
        case "Key not saved": return "需要填写"
        case "Available on this macOS": return "此 macOS 可用"
        case "Requires macOS 26": return "需要 macOS 26"
        case "Advanced recovery": return "高级恢复"
        default: return status
        }
    }

    func routeRow(title: String, value: String, detail: String) -> some View {
        LabeledContent(title) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(value)
                    .font(SettingsTypography.value)
                    .textSelection(.enabled)
                Text(detail)
                    .font(SettingsTypography.detail)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    .textSelection(.enabled)
            }
        }
    }

    var polishRouteDetail: String {
        switch config.transcription.textPolish.provider {
        case .doubaoIME: return "豆包文字整理 · ime.doubao.com（私有接口）"
        case .chatGPTAuth: return "\(config.transcription.textPolish.chatGPTResponseModel) via \(config.transcription.textPolish.chatGPTResponseURL)"
        case .glmFlash: return "glm-4.7-flash via open.bigmodel.cn"
        case .qwenFlash: return "qwen-flash via dashscope.aliyuncs.com (Beijing)"
        case .deepSeekFlash: return "deepseek-flash via DeepSeek API"
        }
    }

    func saveQwenKey() {
        do {
            try qwenKeyStore.save(qwenKeyInput)
            qwenKeyInput = ""
            qwenKeySaved = true
            providers.refresh()
            textPolishMessage = "Qwen Key 已保存；F5 新录音或按当前流程重跑时应用所选服务。"
            textPolishMessageIsError = false
        } catch {
            textPolishMessage = error.localizedDescription
            textPolishMessageIsError = true
        }
    }

    func saveOpenAIKey() {
        do {
            try openAIKeyStore.save(openAIKeyInput)
            openAIKeyInput = ""
            openAIKeySaved = true
            providers.refresh()
            saveMessage = "OpenAI API Key 已保存到 Keychain；下一次 F5 或按当前流程重跑会使用所选识别服务。"
            saveIsError = false
        } catch {
            saveMessage = error.localizedDescription
            saveIsError = true
        }
    }

    func saveGLMKey() {
        do {
            try glmKeyStore.save(glmKeyInput)
            glmKeyInput = ""
            glmKeySaved = true
            providers.refresh()
            textPolishMessage = "GLM Key 已保存；F5 新录音或按当前流程重跑时应用所选服务。"
            textPolishMessageIsError = false
        } catch {
            textPolishMessage = error.localizedDescription
            textPolishMessageIsError = true
        }
    }

    func saveMarkpipeKey() {
        do {
            try markpipeKeyStore.save(markpipeKeyInput)
            markpipeKeyInput = ""
            markpipeKeySaved = true
            providers.refresh()
            textPolishMessage = "DeepSeek API Key 已保存；识别与润色会在 F5 新录音或重跑时使用它。"
            textPolishMessageIsError = false
        } catch {
            textPolishMessage = error.localizedDescription
            textPolishMessageIsError = true
        }
    }

    func connectViaBrowser() {
        guard browserLoginIsInProgress == false else {
            return
        }

        isConnectingBrowserLogin = true
        browserBridgeSnapshot = authManager.browserBridgeSnapshot()

        Task { @MainActor in
            do {
                _ = try await authManager.connectViaDefaultBrowser()
                authSnapshot = authManager.authSnapshot()
                browserBridgeSnapshot = authManager.browserBridgeSnapshot()
                isConnectingBrowserLogin = false
                terminologyImportMessage = "ChatGPT connected. ChatType saved the session locally."
                terminologyImportIsError = false
            } catch {
                authSnapshot = authManager.authSnapshot()
                browserBridgeSnapshot = authManager.browserBridgeSnapshot()
                isConnectingBrowserLogin = false
                terminologyImportMessage = error.localizedDescription
                terminologyImportIsError = true
            }
        }
    }

    var browserLoginIsInProgress: Bool {
        if case .waiting = browserBridgeSnapshot.state {
            return true
        }
        return isConnectingBrowserLogin
    }

    var chatGPTSetupActions: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if authSnapshot.state == .ready {
                    Button(browserLoginIsInProgress ? "等待授权" : "连接 ChatGPT") {
                        connectViaBrowser()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(browserLoginIsInProgress)
                } else {
                    Button(browserLoginIsInProgress ? "等待授权" : "连接 ChatGPT") {
                        connectViaBrowser()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(browserLoginIsInProgress)
                }

                Button("刷新") {
                    Task {
                        _ = try? await authManager.refreshAccessToken()
                        await MainActor.run {
                            authSnapshot = authManager.authSnapshot()
                        }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                if authSnapshot.state == .ready || authSnapshot.state == .expired {
                    Button("退出登录") {
                        do {
                            try authManager.signOut()
                            authSnapshot = authManager.authSnapshot()
                        } catch {
                            terminologyImportMessage = error.localizedDescription
                            terminologyImportIsError = true
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
            }

            if let userCode = browserBridgeSnapshot.userCode {
                deviceAuthorizationCard(userCode: userCode)
            }
        }
        .padding(.top, 6)
    }

    func deviceAuthorizationCard(userCode: String) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Label("在 OpenAI 页面完成登录", systemImage: "rectangle.and.hand.point.up.left")
                    .font(SettingsTypography.rowTitle)

                Text("1. 复制一次性验证码。")
                    .font(SettingsTypography.body)

                HStack(spacing: 12) {
                    Text(userCode)
                        .font(SettingsTypography.monoValue)
                        .textSelection(.enabled)

                    Button(copiedDeviceCode == userCode ? "已复制" : "复制验证码") {
                        copyDeviceCode(userCode)
                    }
                    .buttonStyle(.borderedProminent)

                    Button(chromeApplicationURL == nil ? "打开登录页" : "在 Chrome 中打开") {
                        openDeviceAuthorizationPage()
                    }
                    .buttonStyle(.bordered)
                }

                Text("2. 将 9 个字符粘贴到浏览器。3. 点击继续。4. 回到这里，ChatType 会自动完成。")
                    .font(SettingsTypography.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)

                Text("验证码 15 分钟后过期。失败时再次点击“连接 ChatGPT”生成新验证码。")
                    .font(SettingsTypography.detail)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        }
    }

    func copyDeviceCode(_ userCode: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(userCode, forType: .string)
        copiedDeviceCode = userCode

        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            if copiedDeviceCode == userCode {
                copiedDeviceCode = nil
            }
        }
    }

    var chromeApplicationURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome")
    }

    func openDeviceAuthorizationPage() {
        guard let chromeApplicationURL else {
            NSWorkspace.shared.open(BrowserAuthBridge.deviceVerificationURL)
            return
        }

        NSWorkspace.shared.open(
            [BrowserAuthBridge.deviceVerificationURL],
            withApplicationAt: chromeApplicationURL,
            configuration: NSWorkspace.OpenConfiguration(),
            completionHandler: nil
        )
    }

}

struct ServiceKeyButton: View {
    let title: String
    @Binding var text: String
    let saved: Bool
    let save: () -> Void
    @State private var showing = false

    var body: some View {
        Button {
            showing.toggle()
        } label: {
            Image(systemName: saved ? "key.fill" : "key")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(saved ? Color.secondary : Color.red)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(saved ? "更换 \(title) API Key" : "填写 \(title) API Key")
        .accessibilityLabel(saved ? "更换 \(title) API Key" : "填写 \(title) API Key")
        .accessibilityIdentifier("manage-\(title.lowercased())-key")
        .sheet(isPresented: $showing) {
            CredentialEntrySheet(
                title: title,
                text: $text,
                onCancel: { showing = false },
                onSave: {
                    save()
                    showing = false
                }
            )
        }
    }
}

private struct CredentialEntrySheet: View {
    let title: String
    @Binding var text: String
    let onCancel: () -> Void
    let onSave: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    SecureField("粘贴 \(title) API Key", text: $text)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.large)
                        .labelsHidden()
                        .accessibilityLabel("\(title) API Key")
                    Text("只保存到 macOS Keychain。")
                        .font(SettingsTypography.detail)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                } header: {
                    Text("\(title) API Key")
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Spacer()
                Button("取消", action: onCancel)
                    .controlSize(.large)
                    .keyboardShortcut(.cancelAction)
                Button("保存", action: onSave)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(20)
        }
        .font(SettingsTypography.body)
        .controlSize(.large)
        .frame(width: 520, height: 280)
    }
}
