import Testing
import UIKit
@testable import Tagwerk

@MainActor
struct WrappingTextLabelTests {
    @Test func tabularNumbersGrowWithTheSelectedTextStyle() {
        let regular = UITraitCollection(preferredContentSizeCategory: .large)
        let maximum = UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge)
        for style in [UIFont.TextStyle.caption1, .subheadline, .body, .title2] {
            let label = WrappingTextLabel(text: "09:30", style: style, digitWeight: .semibold)
            let standard = label.font(compatibleWith: regular)
            let enlarged = label.font(compatibleWith: maximum)
            #expect(standard.pointSize == UIFont.preferredFont(forTextStyle: style, compatibleWith: regular).pointSize)
            #expect(enlarged.pointSize > standard.pointSize * 2)
            let narrow = ("11:11" as NSString).size(withAttributes: [.font: enlarged]).width
            let wide = ("88:88" as NSString).size(withAttributes: [.font: enlarged]).width
            #expect(abs(narrow - wide) < 0.1)
        }
    }
}
