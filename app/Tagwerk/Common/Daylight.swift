import SwiftUI

enum Daylight {
    static let gold = Color(red: 1, green: 0.81, blue: 0.56)
    static let ink = Color(red: 0.07, green: 0.10, blue: 0.23)
    static let night = LinearGradient(colors: [ink, Color(red: 0.16, green: 0.21, blue: 0.4),
                                                Color(red: 0.34, green: 0.20, blue: 0.34)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing)
    static let sunrise = LinearGradient(colors: [gold, Color(red: 1, green: 0.94, blue: 0.82)],
                                        startPoint: .topLeading, endPoint: .bottomTrailing)
}

struct DaylightHeader: View {
    var evening = false
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.title2.bold())
                Text(detail).font(.subheadline)
            }
            Spacer(minLength: 0)
            Image(systemName: evening ? "moon.stars.fill" : "sunrise.fill")
                .font(.system(size: 44)).symbolRenderingMode(.hierarchical)
                .accessibilityHidden(true)
        }
        .padding()
        .foregroundStyle(evening ? Color.white : Daylight.ink)
        .background(evening ? Daylight.night : Daylight.sunrise, in: RoundedRectangle(cornerRadius: 22))
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }
}
