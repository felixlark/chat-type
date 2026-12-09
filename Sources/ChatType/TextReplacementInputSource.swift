import AppKit
import Carbon

enum TextReplacementInputSource {
    static let wubiID = "com.apple.inputmethod.SCIM.WBX"

    static func currentID() -> String? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else {
            return nil
        }
        return property(source, kTISPropertyInputSourceID)
    }

    static func refresh(
        original: String?,
        sourcePID: pid_t,
        completion: @escaping (String) -> Void
    ) {
        guard let original else {
            completion("未能读取输入法，请手动切换中英")
            return
        }
        let filter = [
            kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String,
            kTISPropertyInputSourceIsEnabled as String: true,
            kTISPropertyInputSourceIsSelectCapable as String: true,
        ] as [String: Any]
        let sources = TISCreateInputSourceList(filter as CFDictionary, false)
            .takeRetainedValue() as! [TISInputSource]
        let englishSources = sources.filter { source in
            let ascii: Bool = property(source, kTISPropertyInputSourceIsASCIICapable) ?? false
            let languages: [String] = property(source, kTISPropertyInputSourceLanguages) ?? []
            return ascii && languages.contains { $0 == "en" || $0.hasPrefix("en-") }
        }.compactMap { property($0, kTISPropertyInputSourceID) as String? }
        let alternate = original == wubiID
            ? englishSources.first
            : englishSources.contains(original) ? wubiID : nil
        let history = TextReplacementRefreshHistory()
        let sourceCenter = DistributedNotificationCenter.default()
        let appCenter = NSWorkspace.shared.notificationCenter
        let sourceObserver = TextReplacementSourceObserver(history: history)
        sourceCenter.addObserver(
            sourceObserver,
            selector: #selector(TextReplacementSourceObserver.changed(_:)),
            name: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil,
            suspensionBehavior: .deliverImmediately
        )
        let appObserver = appCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: nil
        ) { _ in history.applicationChanged() }
        TextReplacementInputRefresh.run(
            original: original,
            alternate: alternate.flatMap { candidate in
                sources.contains {
                    (property($0, kTISPropertyInputSourceID) as String?) == candidate
                } ? candidate : nil
            },
            sourcePID: Int32(sourcePID),
            current: currentID,
            foreground: {
                NSWorkspace.shared.frontmostApplication?.processIdentifier
            },
            select: { id in
                guard let source = sources.first(where: {
                    (property($0, kTISPropertyInputSourceID) as String?) == id
                }) else { return false }
                return TISSelectInputSource(source) == noErr
            },
            contextUnchanged: { history.unchanged },
            afterSwitch: { action in
                let box = TextReplacementActionBox(action)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    box.run()
                }
            },
            completion: { result in
                sourceCenter.removeObserver(sourceObserver)
                appCenter.removeObserver(appObserver)
                switch result {
                case .refreshed:
                    completion("已切换中英并恢复原输入法")
                case .contextChanged:
                    completion("输入状态已变化，未继续切换；可手动切换中英")
                case .unavailable:
                    completion("中英输入法未就绪，请手动切换")
                case .switchFailed:
                    completion("切换输入法失败，请手动切换中英")
                case .restoreFailed:
                    completion("未能恢复原输入法，请手动选择")
                }
            }
        )
    }

    private static func property<T>(_ source: TISInputSource, _ key: CFString) -> T? {
        guard let value = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<AnyObject>.fromOpaque(value).takeUnretainedValue() as? T
    }
}

private final class TextReplacementActionBox: @unchecked Sendable {
    private let action: () -> Void

    init(_ action: @escaping () -> Void) {
        self.action = action
    }

    func run() {
        action()
    }
}

private final class TextReplacementSourceObserver: NSObject {
    let history: TextReplacementRefreshHistory

    init(history: TextReplacementRefreshHistory) {
        self.history = history
    }

    @objc func changed(_ notification: Notification) {
        history.sourceChanged()
    }
}
