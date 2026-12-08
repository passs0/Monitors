import CoreGraphics
import SwiftUI

struct ArrangementCanvasView: View {
    let displays: [DisplayInfo]
    let onApplyOrigins: ([CGDirectDisplayID: CGPoint]) -> Void

    @State private var draftOrigins: [CGDirectDisplayID: CGPoint] = [:]
    @State private var activeDragID: CGDirectDisplayID?
    @State private var dragStartOrigin: CGPoint = .zero
    @State private var snapGuideLine: (start: CGPoint, end: CGPoint)?

    private let scale: CGFloat = 0.085

    var body: some View {
        VStack(spacing: 16) {
            if displays.count < 2 {
                ContentUnavailableView(
                    "Single Display Active",
                    systemImage: "display",
                    description: Text("Connect or create a second display to arrange screens.")
                )
            } else {
                GeometryReader { proxy in
                    let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
                    let boundingCenter = combinedCenter

                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(.quaternary.opacity(0.28))

                        if let guide = snapGuideLine {
                            Path { path in
                                path.move(to: CGPoint(
                                    x: center.x + (guide.start.x - boundingCenter.x) * scale,
                                    y: center.y + (guide.start.y - boundingCenter.y) * scale
                                ))
                                path.addLine(to: CGPoint(
                                    x: center.x + (guide.end.x - boundingCenter.x) * scale,
                                    y: center.y + (guide.end.y - boundingCenter.y) * scale
                                ))
                            }
                            .stroke(Color.accentColor.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        }

                        ForEach(displays) { display in
                            let origin = draftOrigins[display.id] ?? display.bounds.origin
                            let size = CGSize(
                                width: display.bounds.width * scale,
                                height: display.bounds.height * scale
                            )
                            let posX = center.x + (origin.x + display.bounds.width / 2 - boundingCenter.x) * scale
                            let posY = center.y + (origin.y + display.bounds.height / 2 - boundingCenter.y) * scale

                            displayTile(display, size: size, isDragging: activeDragID == display.id)
                                .position(x: posX, y: posY)
                                .gesture(
                                    DragGesture()
                                        .onChanged { value in
                                            if activeDragID != display.id {
                                                activeDragID = display.id
                                                dragStartOrigin = draftOrigins[display.id] ?? display.bounds.origin
                                            }
                                            let proposed = CGPoint(
                                                x: dragStartOrigin.x + value.translation.width / scale,
                                                y: dragStartOrigin.y + value.translation.height / scale
                                            )
                                            let result = snappedOrigin(for: display, proposed: proposed)
                                            draftOrigins[display.id] = result.origin
                                            snapGuideLine = result.guide
                                        }
                                        .onEnded { _ in
                                            activeDragID = nil
                                            snapGuideLine = nil
                                        }
                                )
                        }
                    }
                }
                .frame(minHeight: 340)

                HStack {
                    Text("Drag to reposition. Snaps to centered edges (iPad-style) or anywhere along an edge.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Reset") {
                        resetDraft()
                    }
                    .disabled(!hasChanges)

                    Button("Apply") {
                        onApplyOrigins(draftOrigins)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!hasChanges)
                }
            }
        }
        .onAppear { resetDraft() }
        .onChange(of: displays.map(\.bounds)) { _, _ in
            resetDraft()
        }
    }

    private func displayTile(_ display: DisplayInfo, size: CGSize, isDragging: Bool) -> some View {
        let tileWidth = max(68, size.width)
        let tileHeight = max(46, size.height)

        return ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color.accentColor.opacity(isDragging ? 0.52 : 0.34),
                            Color.indigo.opacity(isDragging ? 0.42 : 0.24)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            if display.isMain {
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(.white.opacity(0.9))
                    .frame(width: tileWidth - 8, height: 4)
                    .padding(.top, 3)
            }

            VStack(spacing: 2) {
                Spacer(minLength: 0)
                Text(display.name)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                Text("\(Int(display.bounds.width))×\(Int(display.bounds.height))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(6)
        }
        .frame(width: tileWidth, height: tileHeight)
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(isDragging ? Color.accentColor : Color.primary.opacity(0.32), lineWidth: isDragging ? 2.5 : 1.2)
        )
    }

    private var combinedCenter: CGPoint {
        guard !displays.isEmpty else { return .zero }
        var union = CGRect.null
        for display in displays {
            let origin = draftOrigins[display.id] ?? display.bounds.origin
            let rect = CGRect(origin: origin, size: display.bounds.size)
            union = union.union(rect)
        }
        return CGPoint(x: union.midX, y: union.midY)
    }

    private var hasChanges: Bool {
        displays.contains { display in
            guard let draft = draftOrigins[display.id] else { return false }
            return abs(draft.x - display.bounds.origin.x) > 1 || abs(draft.y - display.bounds.origin.y) > 1
        }
    }

    private func resetDraft() {
        draftOrigins = Dictionary(uniqueKeysWithValues: displays.map { ($0.id, $0.bounds.origin) })
    }

    private func snappedOrigin(
        for target: DisplayInfo,
        proposed: CGPoint
    ) -> (origin: CGPoint, guide: (start: CGPoint, end: CGPoint)?) {
        let edgeThreshold: CGFloat = 70
        let centerThreshold: CGFloat = 110
        var snapped = proposed
        var guide: (start: CGPoint, end: CGPoint)?

        let w = target.bounds.width
        let h = target.bounds.height

        for other in displays where other.id != target.id {
            let oOrigin = draftOrigins[other.id] ?? other.bounds.origin
            let oRect = CGRect(origin: oOrigin, size: other.bounds.size)

            // Snap touching edges (left/right/top/bottom)
            if abs(proposed.x - oRect.maxX) < edgeThreshold { snapped.x = oRect.maxX }
            if abs((proposed.x + w) - oRect.minX) < edgeThreshold { snapped.x = oRect.minX - w }
            if abs(proposed.y - oRect.maxY) < edgeThreshold { snapped.y = oRect.maxY }
            if abs((proposed.y + h) - oRect.minY) < edgeThreshold { snapped.y = oRect.minY - h }

            // iPad-style centered 4-edge snapping (horizontal & vertical midpoints)
            let proposedMidX = snapped.x + w / 2
            let proposedMidY = snapped.y + h / 2

            if abs(proposedMidX - oRect.midX) < centerThreshold {
                snapped.x = oRect.midX - w / 2
                guide = (
                    start: CGPoint(x: oRect.midX, y: min(snapped.y, oRect.minY) - 120),
                    end: CGPoint(x: oRect.midX, y: max(snapped.y + h, oRect.maxY) + 120)
                )
            } else {
                if abs(proposed.x - oRect.minX) < edgeThreshold { snapped.x = oRect.minX }
                if abs((proposed.x + w) - oRect.maxX) < edgeThreshold { snapped.x = oRect.maxX - w }
            }

            if abs(proposedMidY - oRect.midY) < centerThreshold {
                snapped.y = oRect.midY - h / 2
                guide = (
                    start: CGPoint(x: min(snapped.x, oRect.minX) - 120, y: oRect.midY),
                    end: CGPoint(x: max(snapped.x + w, oRect.maxX) + 120, y: oRect.midY)
                )
            } else {
                if abs(proposed.y - oRect.minY) < edgeThreshold { snapped.y = oRect.minY }
                if abs((proposed.y + h) - oRect.maxY) < edgeThreshold { snapped.y = oRect.maxY - h }
            }
        }
        return (snapped, guide)
    }
}
