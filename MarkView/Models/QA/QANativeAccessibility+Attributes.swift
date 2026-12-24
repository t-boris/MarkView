import ApplicationServices
import CoreGraphics
import Foundation

// End-to-End QA (feature end-to-end-qa, DEC-008, DEC-012, DEC-023): reading single attributes of a live Accessibility element.

extension QANativeAccessibility {
    // MARK: Reading attributes

    func copy(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }

    /// Several attributes in one call to the application; a missing one is nil. Nil as a whole when the application did not answer.
    func values(_ element: AXUIElement, _ attributes: [String]) -> [CFTypeRef?]? {
        var result: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, attributes as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &result) == .success,
              let array = result else { return nil }
        return (0..<CFArrayGetCount(array)).map { index -> CFTypeRef? in
            guard let pointer = CFArrayGetValueAtIndex(array, index) else { return nil }
            let item = Unmanaged<AnyObject>.fromOpaque(pointer).takeUnretainedValue()
            if CFGetTypeID(item) == AXValueGetTypeID(), AXValueGetType(unsafeBitCast(item, to: AXValue.self)) == .axError { return nil }
            return item
        }
    }

    func actionNames(of element: AXUIElement) -> [String] {
        var names: CFArray?
        return AXUIElementCopyActionNames(element, &names) == .success ? (names as? [String]) ?? [] : []
    }

    func children(of element: AXUIElement) -> [AXUIElement] {
        copy(element, "AXChildren") as? [AXUIElement] ?? []
    }

    func string(_ value: CFTypeRef?) -> String {
        value as? String ?? ""
    }

    func string(_ element: AXUIElement, _ attribute: String) -> String {
        string(copy(element, attribute))
    }

    func bool(_ value: CFTypeRef?) -> Bool? {
        guard let value, CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
        return CFBooleanGetValue(unsafeBitCast(value, to: CFBoolean.self))
    }

    func bool(_ element: AXUIElement, _ attribute: String) -> Bool? {
        bool(copy(element, attribute))
    }

    func number(_ value: CFTypeRef?) -> Double? {
        guard let value, CFGetTypeID(value) == CFNumberGetTypeID() else { return nil }
        return (value as? NSNumber)?.doubleValue
    }

    func size(_ value: CFTypeRef?) -> CGSize? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(unsafeBitCast(value, to: AXValue.self), .cgSize, &size) ? size : nil
    }

    func frame(position: CFTypeRef?, size: CFTypeRef?) -> CGRect? {
        guard let position, CFGetTypeID(position) == AXValueGetTypeID(), let size = self.size(size) else { return nil }
        var origin = CGPoint.zero
        guard AXValueGetValue(unsafeBitCast(position, to: AXValue.self), .cgPoint, &origin) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    func frame(of element: AXUIElement) -> CGRect? {
        frame(position: copy(element, "AXPosition"), size: copy(element, "AXSize"))
    }
}
