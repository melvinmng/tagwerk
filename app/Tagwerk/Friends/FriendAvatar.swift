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
                    Text(FriendText.initials(of: name))
                        .font(.system(size: size * 0.4, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                        .minimumScaleFactor(0.5)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}
