import SwiftUI
import TagwerkCore

/// The overlay receives the fitted image size, excluding any surrounding row padding.
struct LearningMaskedImage: View {
    let image: UIImage
    let masks: [RecallOcclusion.Mask]
    let target: UUID?
    let hideAll: Bool
    let revealed: Bool
    var select: ((UUID) -> Void)?
    var draw: ((RecallOcclusion.Mask) -> Void)?
    @GestureState private var draft: CGRect?

    var body: some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .overlay {
                GeometryReader { proxy in
                    let size = proxy.size
                    ZStack(alignment: .topLeading) {
                        if let draw {
                            Color.clear.contentShape(Rectangle())
                                .highPriorityGesture(drag(in: size, draw: draw))
                        }
                        ForEach(Array(masks.enumerated()), id: \.element.id) { index, mask in
                            let box = mask.frame(in: size)
                            let current = mask.id == target
                            if mask.isCovered(target: target, hideAll: hideAll, revealed: revealed) {
                                Rectangle()
                                    .fill(current ? Color.blue : Color.gray)
                                    .overlay {
                                        Text(verbatim: current ? "?" : String(index + 1))
                                            .font(.headline.bold())
                                            .foregroundStyle(.white)
                                            .minimumScaleFactor(0.5)
                                            .lineLimit(1)
                                    }
                                    .overlay { if current { Rectangle().strokeBorder(.white, lineWidth: 2) } }
                                    .frame(width: box.width, height: box.height)
                                    .position(x: box.midX, y: box.midY)
                                    .onTapGesture { select?(mask.id) }
                            } else if current || select != nil {
                                Rectangle()
                                    .strokeBorder(current ? Color.blue : Color.secondary, lineWidth: 2)
                                    .frame(width: box.width, height: box.height)
                                    .contentShape(Rectangle())
                                    .position(x: box.midX, y: box.midY)
                                    .onTapGesture { select?(mask.id) }
                            }
                        }
                        if let draft {
                            Rectangle()
                                .fill(.blue.opacity(0.4))
                                .frame(width: draft.width, height: draft.height)
                                .position(x: draft.midX, y: draft.midY)
                                .allowsHitTesting(false)
                        }
                    }
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
                }
            }
            .clipped()
            .accessibilityHidden(true)
            .allowsHitTesting(draw != nil)
    }

    private func drag(in size: CGSize, draw: @escaping (RecallOcclusion.Mask) -> Void) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .updating($draft) { value, state, _ in
                state = value.rectangle(in: size)
            }
            .onEnded { value in
                if let mask = RecallOcclusion.Mask(drawing: value.rectangle(in: size), in: size) {
                    draw(mask)
                }
            }
    }
}

private extension DragGesture.Value {
    func rectangle(in size: CGSize) -> CGRect {
        CGRect(x: startLocation.x, y: startLocation.y,
               width: location.x - startLocation.x, height: location.y - startLocation.y)
            .standardized.intersection(CGRect(origin: .zero, size: size))
    }
}

extension RecallOcclusion.Mask {
    init?(drawing: CGRect, in size: CGSize) {
        let box = drawing.standardized.intersection(CGRect(origin: .zero, size: size))
        guard box.width >= 4, box.height >= 4, size.width.isFinite, size.height.isFinite else { return nil }
        let scale = CGFloat(Self.scale)
        self.init(left: Int((box.minX / size.width * scale).rounded(.down)),
                  top: Int((box.minY / size.height * scale).rounded(.down)),
                  right: Int((box.maxX / size.width * scale).rounded(.up)),
                  bottom: Int((box.maxY / size.height * scale).rounded(.up)))
        guard valid else { return nil }
    }

    func frame(in size: CGSize) -> CGRect {
        let x = size.width / CGFloat(Self.scale)
        let y = size.height / CGFloat(Self.scale)
        return CGRect(x: CGFloat(left) * x, y: CGFloat(top) * y,
                      width: CGFloat(right - left) * x, height: CGFloat(bottom - top) * y)
    }
}
