import Foundation

enum TextReplacementInputRefresh {
    enum Result: Equatable {
        case refreshed
        case contextChanged
        case unavailable
        case switchFailed
        case restoreFailed
    }

    static func run(
        original: String,
        alternate: String?,
        sourcePID: Int32,
        current: @escaping () -> String?,
        foreground: @escaping () -> Int32?,
        select: @escaping (String) -> Bool,
        contextUnchanged: @escaping () -> Bool = { true },
        afterSwitch: (@escaping () -> Void) -> Void,
        completion: @escaping (Result) -> Void
    ) {
        guard contextUnchanged(), foreground() == sourcePID, current() == original else {
            completion(.contextChanged)
            return
        }
        guard let alternate, alternate != original else {
            completion(.unavailable)
            return
        }
        guard select(alternate), current() == alternate else {
            completion(.switchFailed)
            return
        }
        afterSwitch {
            guard contextUnchanged(), foreground() == sourcePID, current() == alternate else {
                completion(.contextChanged)
                return
            }
            guard select(original), current() == original else {
                completion(.restoreFailed)
                return
            }
            completion(.refreshed)
        }
    }
}

final class TextReplacementRefreshHistory: @unchecked Sendable {
    private let lock = NSLock()
    private var sourceChanges = 0
    private var invalidated = false

    func sourceChanged() {
        lock.lock()
        defer { lock.unlock() }
        sourceChanges += 1
        if sourceChanges > 1 { invalidated = true }
    }

    func applicationChanged() {
        lock.lock()
        invalidated = true
        lock.unlock()
    }

    var unchanged: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !invalidated
    }
}
