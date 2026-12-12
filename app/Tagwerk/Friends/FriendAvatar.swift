import SwiftUI
import UIKit

/// The round picture of a person: the photo of the contact, else the initials. Decoration only; the name next to it carries the
/// meaning.
struct FriendAvatar: View {
    let thumbnail: Data?
    let name: String
    var size: CGFloat = 40

    var body: some View {
        Group {
            if let thumbnail, let image = UIImage(data: thumbnail) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    Color(.secondarySystemFill)
                    // A text style, so the letters follow the text size; the circle keeps its size and the letters shrink to fit.
                    Text(FriendText.initials(of: name))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.4)
                        .padding(2)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}
