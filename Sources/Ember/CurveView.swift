import EmberCore
import SwiftUI

/// Interactive 6:00 PM – 6:00 AM curve editor with 3 draggable control points,
/// glowing amber gradient, pulsing current-time dot, and live Time-Travel scrubber.
struct CurveView: View {
    let curve: ScheduleCurve
    let currentNightHour: Double?
    let previewHour: Double?
    let isEnabled: Bool
    let onUpdatePoint: (ControlPointRole, Double, Double) -> Void
    let onPreviewChanged: (Double) -> Void
    let onPreviewEnded: () -> Void

    @State private var activeDragRole: ControlPointRole?
    @State private var isScrubbing: Bool = false
    @State private var pulseExpanded: Bool = false

    private let graphHeight: CGFloat = 136
    private let plotInsets = EdgeInsets(top: 16, leading: 12, bottom: 22, trailing: 12)
    private let timeTicks: [(Double, String)] = [
        (0.0, "6P"),
        (3.0, "9P"),
        (6.0, "12A"),
        (9.0, "3A"),
        (12.0, "6A")
    ]

    var body: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .topLeading) {
                GeometryReader { proxy in
                    let size = proxy.size
                    let plotRect = CGRect(
                        x: plotInsets.leading,
                        y: plotInsets.top,
                        width: max(1, size.width - plotInsets.leading - plotInsets.trailing),
                        height: max(1, size.height - plotInsets.top - plotInsets.bottom)
                    )

                    ZStack {
                        Canvas { context, _ in
                            drawGrid(in: plotRect, context: &context)
                            drawCurve(in: plotRect, context: &context)
                            if let previewHour {
                                drawPreviewMarker(hour: previewHour, in: plotRect, context: &context)
                            }
                            drawControlPoints(in: plotRect, context: &context)
                        }

                        if let liveHour = currentNightHour, previewHour == nil {
                            let target = curve.evaluate(nightHour: liveHour)
                            let pos = canvasPoint(nightHour: liveHour, kelvin: target.kelvin, in: plotRect)
                            pulsingNowIndicator
                                .position(pos)
                                .allowsHitTesting(false)
                        }

                        if let role = activeDragRole {
                            let point = curve.point(for: role)
                            let pos = canvasPoint(nightHour: point.nightHour, kelvin: point.kelvin, in: plotRect)
                            floatingReadout(
                                text: "\(point.role.label) • \(ScheduleCurve.formatNightHour(point.nightHour)) • \(Int(point.kelvin.rounded()))K"
                            )
                            .position(clampedReadoutPosition(for: pos, in: size))
                            .allowsHitTesting(false)
                        }
                    }
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                if activeDragRole == nil {
                                    activeDragRole = nearestControlPoint(to: value.startLocation, in: plotRect, maxDistance: 26)
                                }
                                guard let role = activeDragRole else { return }
                                let (hour, kelvin) = modelValue(for: value.location, in: plotRect)
                                onUpdatePoint(role, hour, kelvin)
                            }
                            .onEnded { _ in
                                activeDragRole = nil
                            }
                    )
                }
                .frame(height: graphHeight)

                if currentNightHour == nil && previewHour == nil && activeDragRole == nil {
                    daytimeBadge
                        .padding(.top, 6)
                        .padding(.leading, 10)
                        .allowsHitTesting(false)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.black.opacity(0.28))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(EmberTheme.hairline, lineWidth: 1)
            )
            .opacity(isEnabled ? 1.0 : 0.45)

            timeTravelScrubber
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
                pulseExpanded = true
            }
        }
    }

    private var pulsingNowIndicator: some View {
        ZStack {
            Circle()
                .fill(EmberTheme.emberAmber.opacity(pulseExpanded ? 0.08 : 0.32))
                .frame(width: pulseExpanded ? 24 : 11, height: pulseExpanded ? 24 : 11)
            Circle()
                .fill(EmberTheme.emberOrange)
                .frame(width: 7, height: 7)
                .shadow(color: EmberTheme.emberAmber.opacity(0.9), radius: 5)
            Circle()
                .stroke(Color.white.opacity(0.95), lineWidth: 1.2)
                .frame(width: 7, height: 7)
        }
    }

    private var daytimeBadge: some View {
        HStack(spacing: 4) {
            Image(systemName: "sun.max.fill")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(EmberTheme.emberAmber)
            Text("Daytime • Dusk begins \(ScheduleCurve.formatNightHour(curve.duskStart.nightHour))")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(EmberTheme.textSecondary)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(EmberTheme.cardElevated.opacity(0.92))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(EmberTheme.hairline, lineWidth: 0.75)
        )
    }

    private func floatingReadout(text: String) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
            .foregroundStyle(EmberTheme.textPrimary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(EmberTheme.cardElevated.opacity(0.96))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(EmberTheme.emberAmber.opacity(0.55), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
    }

    private var timeTravelScrubber: some View {
        VStack(spacing: 4) {
            HStack {
                if let previewHour {
                    let target = curve.evaluate(nightHour: previewHour)
                    HStack(spacing: 4) {
                        Circle()
                            .fill(EmberTheme.emberAmber)
                            .frame(width: 5, height: 5)
                        Text("Previewing \(ScheduleCurve.formatNightHour(previewHour)) • \(Int(target.kelvin.rounded()))K")
                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                            .foregroundStyle(EmberTheme.emberAmber)
                    }
                } else {
                    HStack(spacing: 4) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 9.5))
                            .foregroundStyle(EmberTheme.textMuted)
                        Text("Drag timeline to time-travel preview")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(EmberTheme.textSecondary)
                    }
                }
                Spacer()
                Text("1600K – 6500K")
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(EmberTheme.textMuted)
            }

            GeometryReader { proxy in
                let width = max(1, proxy.size.width)
                let trackHeight: CGFloat = 6
                let activeHour = previewHour ?? currentNightHour ?? 0.0
                let progress = CGFloat(ColorMath.clamp(activeHour / ScheduleCurve.totalNightHours, min: 0.0, max: 1.0))

                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                        .frame(height: trackHeight)

                    if isScrubbing || currentNightHour != nil {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [EmberTheme.emberOrange.opacity(0.5), EmberTheme.emberAmber],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(trackHeight, width * progress), height: trackHeight)
                    }

                    Circle()
                        .fill(isScrubbing ? EmberTheme.emberAmber : EmberTheme.textPrimary)
                        .frame(width: isScrubbing ? 14 : 10, height: isScrubbing ? 14 : 10)
                        .shadow(color: isScrubbing ? EmberTheme.emberOrange.opacity(0.8) : .black.opacity(0.4), radius: isScrubbing ? 6 : 2)
                        .offset(x: min(max(0, width * progress - (isScrubbing ? 7 : 5)), width - (isScrubbing ? 14 : 10)))
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            isScrubbing = true
                            let fraction = Double(value.location.x / width)
                            let hour = ColorMath.clamp(fraction * ScheduleCurve.totalNightHours, min: 0.0, max: ScheduleCurve.totalNightHours)
                            onPreviewChanged(hour)
                        }
                        .onEnded { _ in
                            isScrubbing = false
                            onPreviewEnded()
                        }
                )
            }
            .frame(height: 16)
        }
    }

    // MARK: - Canvas Drawing

    private func drawGrid(in rect: CGRect, context: inout GraphicsContext) {
        // Horizontal warmth guide lines (0%, 50%, 100%)
        for frac in [0.0, 0.5, 1.0] {
            let y = rect.maxY - CGFloat(frac) * rect.height
            var line = Path()
            line.move(to: CGPoint(x: rect.minX, y: y))
            line.addLine(to: CGPoint(x: rect.maxX, y: y))
            context.stroke(
                line,
                with: .color(Color.white.opacity(frac == 0.0 ? 0.12 : 0.06)),
                style: StrokeStyle(lineWidth: 0.75, dash: frac == 0.5 ? [3, 4] : [])
            )
        }

        // Vertical time ticks + labels
        for (hour, label) in timeTicks {
            let x = rect.minX + CGFloat(hour / ScheduleCurve.totalNightHours) * rect.width
            var line = Path()
            line.move(to: CGPoint(x: x, y: rect.minY))
            line.addLine(to: CGPoint(x: x, y: rect.maxY))
            context.stroke(line, with: .color(Color.white.opacity(0.055)), lineWidth: 0.75)

            let text = Text(label)
                .font(.system(size: 8.5, weight: .medium).monospacedDigit())
                .foregroundColor(EmberTheme.textMuted)
            context.draw(text, at: CGPoint(x: x, y: rect.maxY + 11), anchor: .center)
        }
    }

    private func drawCurve(in rect: CGRect, context: inout GraphicsContext) {
        let samples = 96
        var curvePath = Path()
        var fillPath = Path()

        for i in 0...samples {
            let frac = Double(i) / Double(samples)
            let hour = frac * ScheduleCurve.totalNightHours
            let target = curve.evaluate(nightHour: hour)
            let pt = canvasPoint(nightHour: hour, kelvin: target.kelvin, in: rect)

            if i == 0 {
                curvePath.move(to: pt)
                fillPath.move(to: CGPoint(x: pt.x, y: rect.maxY))
                fillPath.addLine(to: pt)
            } else {
                curvePath.addLine(to: pt)
                fillPath.addLine(to: pt)
            }
        }

        fillPath.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        fillPath.closeSubpath()

        let fillGradient = Gradient(colors: [
            EmberTheme.emberOrange.opacity(0.38),
            EmberTheme.emberAmber.opacity(0.14),
            EmberTheme.emberAmber.opacity(0.02)
        ])
        context.fill(
            fillPath,
            with: .linearGradient(
                fillGradient,
                startPoint: CGPoint(x: rect.midX, y: rect.minY),
                endPoint: CGPoint(x: rect.midX, y: rect.maxY)
            )
        )

        // Subtle outer glow
        context.stroke(
            curvePath,
            with: .color(EmberTheme.emberOrange.opacity(0.28)),
            style: StrokeStyle(lineWidth: 5.5, lineCap: .round, lineJoin: .round)
        )

        // Crisp glowing ember stroke
        context.stroke(
            curvePath,
            with: .linearGradient(
                Gradient(colors: [EmberTheme.emberAmber.opacity(0.8), EmberTheme.emberMid, EmberTheme.emberOrange, EmberTheme.emberAmber.opacity(0.8)]),
                startPoint: CGPoint(x: rect.minX, y: rect.midY),
                endPoint: CGPoint(x: rect.maxX, y: rect.midY)
            ),
            style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
        )
    }

    private func drawControlPoints(in rect: CGRect, context: inout GraphicsContext) {
        for point in curve.points {
            let pt = canvasPoint(nightHour: point.nightHour, kelvin: point.kelvin, in: rect)
            let isDragging = activeDragRole == point.role
            let haloRadius: CGFloat = isDragging ? 11.5 : 8.5
            let coreRadius: CGFloat = isDragging ? 5.2 : 4.2

            let haloRect = CGRect(x: pt.x - haloRadius, y: pt.y - haloRadius, width: haloRadius * 2, height: haloRadius * 2)
            context.fill(Path(ellipseIn: haloRect), with: .color(EmberTheme.emberOrange.opacity(isDragging ? 0.38 : 0.22)))

            let coreRect = CGRect(x: pt.x - coreRadius, y: pt.y - coreRadius, width: coreRadius * 2, height: coreRadius * 2)
            context.fill(Path(ellipseIn: coreRect), with: .color(EmberTheme.cardElevated))
            context.stroke(
                Path(ellipseIn: coreRect),
                with: .color(isDragging ? EmberTheme.emberAmber : EmberTheme.emberMid),
                lineWidth: isDragging ? 2.2 : 1.8
            )
        }
    }

    private func drawPreviewMarker(hour: Double, in rect: CGRect, context: inout GraphicsContext) {
        let target = curve.evaluate(nightHour: hour)
        let pt = canvasPoint(nightHour: hour, kelvin: target.kelvin, in: rect)

        var line = Path()
        line.move(to: CGPoint(x: pt.x, y: rect.minY))
        line.addLine(to: CGPoint(x: pt.x, y: rect.maxY))
        context.stroke(line, with: .color(EmberTheme.emberAmber.opacity(0.65)), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))

        let glowRect = CGRect(x: pt.x - 9, y: pt.y - 9, width: 18, height: 18)
        context.fill(Path(ellipseIn: glowRect), with: .color(EmberTheme.emberAmber.opacity(0.28)))

        let dotRect = CGRect(x: pt.x - 4.5, y: pt.y - 4.5, width: 9, height: 9)
        context.fill(Path(ellipseIn: dotRect), with: .color(EmberTheme.emberAmber))
        context.stroke(Path(ellipseIn: dotRect), with: .color(.white.opacity(0.95)), lineWidth: 1.2)
    }

    // MARK: - Coordinate Mapping

    private func canvasPoint(nightHour: Double, kelvin: Double, in rect: CGRect) -> CGPoint {
        let xFrac = ColorMath.clamp(nightHour / ScheduleCurve.totalNightHours, min: 0.0, max: 1.0)
        let yFrac = ColorMath.warmthFraction(for: kelvin)
        return CGPoint(
            x: rect.minX + CGFloat(xFrac) * rect.width,
            y: rect.maxY - CGFloat(yFrac) * rect.height
        )
    }

    private func modelValue(for location: CGPoint, in rect: CGRect) -> (hour: Double, kelvin: Double) {
        let xFrac = ColorMath.clamp(Double((location.x - rect.minX) / rect.width), min: 0.0, max: 1.0)
        let yFrac = ColorMath.clamp(Double((rect.maxY - location.y) / rect.height), min: 0.0, max: 1.0)
        let hour = xFrac * ScheduleCurve.totalNightHours
        let kelvin = ColorMath.kelvin(forWarmthFraction: yFrac)
        return (hour, kelvin)
    }

    private func nearestControlPoint(to location: CGPoint, in rect: CGRect, maxDistance: CGFloat) -> ControlPointRole? {
        var bestRole: ControlPointRole?
        var bestDist = maxDistance

        for point in curve.points {
            let pt = canvasPoint(nightHour: point.nightHour, kelvin: point.kelvin, in: rect)
            let dist = hypot(location.x - pt.x, location.y - pt.y)
            if dist <= bestDist {
                bestDist = dist
                bestRole = point.role
            }
        }
        return bestRole
    }

    private func clampedReadoutPosition(for point: CGPoint, in size: CGSize) -> CGPoint {
        let x = min(max(point.x, 96), size.width - 96)
        let y = point.y < 36 ? point.y + 22 : point.y - 20
        return CGPoint(x: x, y: max(14, min(y, size.height - 28)))
    }
}
