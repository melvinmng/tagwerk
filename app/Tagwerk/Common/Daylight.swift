import SwiftUI

enum Daylight {
    static let gold = Color(red: 1, green: 0.81, blue: 0.56)
    static let ink = Color(red: 0.07, green: 0.10, blue: 0.23)
    static let nightStops = [ink, Color(red: 0.16, green: 0.21, blue: 0.4), Color(red: 0.16, green: 0.27, blue: 0.37)]
    static let night = LinearGradient(colors: nightStops, startPoint: .topLeading, endPoint: .bottomTrailing)
    /// Opaque controls keep the same contrast wherever they sit on the night gradient.
    static let nightControl = Color(red: 0.09, green: 0.14, blue: 0.27)
    static let nightHint = Color(red: 0.84, green: 0.89, blue: 0.98)
    static let answerSurface = Color(red: 0.82, green: 0.89, blue: 1)
    static let emergency = Color(red: 1, green: 0.75, blue: 0.71)
    static let sunrise = LinearGradient(colors: [gold, Color(red: 1, green: 0.94, blue: 0.82)],
                                        startPoint: .topLeading, endPoint: .bottomTrailing)
}

struct DaylightHeader: View {
    @Environment(\.dynamicTypeSize) private var textSize
    var evening = false
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                WrappingTextLabel(text: title, style: .title2, color: evening ? .white : UIColor(Daylight.ink), bold: true)
                WrappingTextLabel(text: detail, style: .subheadline, color: evening ? .white : UIColor(Daylight.ink))
            }
            if !textSize.isAccessibilitySize {
                DaylightScene(evening: evening)
                    .frame(width: 86, height: 66).accessibilityHidden(true)
            }
        }
        .padding()
        .foregroundStyle(evening ? Color.white : Daylight.ink)
        .background(evening ? Daylight.night : Daylight.sunrise, in: RoundedRectangle(cornerRadius: 22))
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }
}

private struct DaylightScene: View {
    let evening: Bool

    var body: some View {
        ZStack(alignment: .bottom) {
            if evening {
                Image(systemName: "moon.stars.fill").font(.system(size: 41))
                    .foregroundStyle(Daylight.gold).offset(y: -20)
            } else {
                Circle().fill(Color(red: 1, green: 0.99, blue: 0.83))
                    .frame(width: 44).offset(x: 10, y: -16)
            }
            Canvas { context, size in
                for layer in 0..<3 {
                    let y = size.height * (0.50 + Double(layer) * 0.16)
                    let bend: CGFloat = layer == 1 ? 24 : -24
                    var hill = Path()
                    hill.move(to: CGPoint(x: 0, y: y))
                    hill.addCurve(to: CGPoint(x: size.width, y: y),
                                  control1: CGPoint(x: size.width * 0.36, y: y + bend),
                                  control2: CGPoint(x: size.width * 0.62, y: y - bend))
                    hill.addLine(to: CGPoint(x: size.width, y: size.height))
                    hill.addLine(to: CGPoint(x: 0, y: size.height))
                    hill.closeSubpath()
                    let colors: [Color] = evening
                        ? [Color(red: 0.45, green: 0.55, blue: 0.82), Color(red: 0.25, green: 0.38, blue: 0.66), Daylight.ink]
                        : [.orange, Color(red: 0.78, green: 0.37, blue: 0.16), Daylight.ink]
                    context.fill(hill, with: .color(colors[layer].opacity(0.75)))
                }
            }
        }.clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
