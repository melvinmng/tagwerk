import XCTest

/// XCTest limits each request to about 15 seconds. On a timeout give each
/// text-resizing check its own request and keep all other checks together.
enum AuditRetry {
    static func passes(for types: XCUIAccessibilityAuditType) -> [XCUIAccessibilityAuditType] {
        var result: [XCUIAccessibilityAuditType] = []
        let other = types.subtracting([.textClipped, .dynamicType])
        if !other.isEmpty { result.append(other) }
        if types.contains(.textClipped) { result.append(.textClipped) }
        if types.contains(.dynamicType) { result.append(.dynamicType) }
        return result
    }
}
