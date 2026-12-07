import ApplicationServices
import Foundation

struct AXTextInputCapabilities: Equatable {
    private static let textRoles: Set<String> = [
        kAXTextFieldRole as String,
        kAXTextAreaRole as String,
        kAXComboBoxRole as String,
    ]

    let role: String?
    let enabled: Bool
    let secure: Bool
    let isEditable: Bool?
    let valueIsSettable: Bool
    let selectionIsSettable: Bool
    let selectionIsReadable: Bool

    var acceptsTextInsertion: Bool {
        guard enabled, !secure, isEditable != false else { return false }
        if let role, Self.textRoles.contains(role) { return true }
        if selectionIsSettable { return true }
        return isEditable == true && (valueIsSettable || selectionIsReadable)
    }
}

enum FocusedElementInspector {
    static func hasEditableTextFocus() -> Bool {
        guard AXIsProcessTrusted() else {
            return false
        }

        guard let element = focusedElement() else {
            return false
        }

        return isEditableTextFocus(element)
    }

    static func hasEditableTextFocus(in launchAppContext: LaunchAppContext?) -> Bool {
        guard
            AXIsProcessTrusted(),
            let launchAppContext,
            launchAppContext.processIdentifier > 0,
            let element = focusedElement(in: launchAppContext)
        else {
            return false
        }

        return isEditableTextFocus(element)
    }

    private static func isEditableTextFocus(_ element: AXUIElement) -> Bool {
        var roleValue: CFTypeRef?
        _ = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleValue)
        var subroleValue: CFTypeRef?
        _ = AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subroleValue)
        var enabledValue: CFTypeRef?
        _ = AXUIElementCopyAttributeValue(element, kAXEnabledAttribute as CFString, &enabledValue)
        var editableValue: CFTypeRef?
        _ = AXUIElementCopyAttributeValue(element, "AXIsEditable" as CFString, &editableValue)
        return AXTextInputCapabilities(
            role: roleValue as? String,
            enabled: (enabledValue as? Bool) ?? true,
            secure: (subroleValue as? String) == kAXSecureTextFieldSubrole as String,
            isEditable: editableValue as? Bool,
            valueIsSettable: isAttributeSettable(kAXValueAttribute, on: element),
            selectionIsSettable: isAttributeSettable(kAXSelectedTextRangeAttribute, on: element),
            selectionIsReadable: hasAttribute(kAXSelectedTextRangeAttribute, on: element)
        ).acceptsTextInsertion
    }

    static func isEditableTextFocus(
        role: String?,
        valueIsSettable: Bool,
        enabled: Bool = true,
        secure: Bool = false,
        isEditable: Bool? = nil,
        selectionIsSettable: Bool = false,
        selectionIsReadable: Bool = false
    ) -> Bool {
        AXTextInputCapabilities(
            role: role,
            enabled: enabled,
            secure: secure,
            isEditable: isEditable,
            valueIsSettable: valueIsSettable,
            selectionIsSettable: selectionIsSettable,
            selectionIsReadable: selectionIsReadable
        ).acceptsTextInsertion
    }

    private static func focusedElement(in launchAppContext: LaunchAppContext) -> AXUIElement? {
        let appElement = AXUIElementCreateApplication(launchAppContext.processIdentifier)
        var focusedElement: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(
            appElement,
            kAXFocusedUIElementAttribute as CFString,
            &focusedElement
        )
        guard status == .success, let focusedElement else {
            return nil
        }

        let element = focusedElement as! AXUIElement
        return element
    }

    private static func focusedElement() -> AXUIElement? {
        let systemWideElement = AXUIElementCreateSystemWide()
        var focusedElement: CFTypeRef?
        let focusedStatus = AXUIElementCopyAttributeValue(
            systemWideElement,
            kAXFocusedUIElementAttribute as CFString,
            &focusedElement
        )
        guard
            focusedStatus == .success,
            let focusedElement
        else {
            return nil
        }

        let element: AXUIElement = focusedElement as! AXUIElement
        return element
    }

    private static func isAttributeSettable(
        _ attribute: String,
        on element: AXUIElement
    ) -> Bool {
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(
            element,
            attribute as CFString,
            &settable
        ) == .success && settable.boolValue
    }

    private static func hasAttribute(_ attribute: String, on element: AXUIElement) -> Bool {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success
    }
}
