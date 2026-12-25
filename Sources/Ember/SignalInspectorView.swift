import EmberCore
import SwiftUI

/// Collapsible telemetry drawer rendering a live dual-trace lux sparkline
/// (Raw dashed vs Kalman/EMA-filtered solid ember) and a 2×3 monospaced metrics grid.
struct SignalInspectorView: View {
    let history: RingBuffer<FusionTelemetrySnapshot>
    let latest: FusionTelemetrySnapshot?
    let spikeSecondsRemaining: Int
    let onInjectSpike: () -> Void

    private let chartHeight: CGFloat = 76

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            legendHeader
            sparklineCanvas
            metricsGrid
        }
        .padding(.top, 4)
    }

    // MARK: - Legend & Spike Control

    private var legendHeader: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                Rectangle()
                    .fill(Color.white.opacity(0.42))
                    .frame(width: 10, height: 1)
                Text("Raw")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(EmberTheme.textMuted)
            }

            HStack(spacing: 4) {
                Rectangle()
                    .fill(EmberTheme.emberOrange)
                    .frame(width: 10, height: 2)
                Text("Filtered")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(EmberTheme.textSecondary)
            }

            Spacer()

            Button(action: onInjectSpike) {
                HStack(spacing: 4) {
                    Image(systemName: spikeSecondsRemaining > 0 ? "bolt.fill" : "waveform.path.badge.plus")
                        .font(.system(size: 8.5, weight: .semibold))
                    Text(spikeSecondsRemaining > 0 ? "Spike \(spikeSecondsRemaining)s" : "Inject Spike")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                }
                .foregroundStyle(spikeSecondsRemaining > 0 ? EmberTheme.emberAmber : EmberTheme.textSecondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(spikeSecondsRemaining > 0 ? EmberTheme.emberOrange.opacity(0.16) : EmberTheme.cardElevated)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(
                            spikeSecondsRemaining > 0 ? EmberTheme.emberOrange.opacity(0.45) : EmberTheme.hairlineStrong,
                            lineWidth: 0.75
                        )
                )
            }
            .buttonStyle(.plain)
            .help("Simulate a 5-second 400 lux lamp spike to watch the filter reject noise")
        }
    }

    // MARK: - Dual-Trace Sparkline

    private var sparklineCanvas: some View {
        let samples = history.elements
        return Canvas { context, size in
            let insetX: CGFloat = 6
            let insetY: CGFloat = 8
            let plotRect = CGRect(
                x: insetX,
                y: insetY,
                width: max(1, size.width - insetX * 2),
                height: max(1, size.height - insetY * 2)
            )

            // Subtle horizontal reference lines
            for frac in [0.0, 0.5, 1.0] {
                let y = plotRect.maxY - CGFloat(frac) * plotRect.height
                var grid = Path()
                grid.move(to: CGPoint(x: plotRect.minX, y: y))
                grid.addLine(to: CGPoint(x: plotRect.maxX, y: y))
                context.stroke(
                    grid,
                    with: .color(Color.white.opacity(frac == 0.0 ? 0.10 : 0.05)),
                    style: StrokeStyle(lineWidth: 0.75, dash: frac == 0.5 ? [2, 3] : [])
                )
            }

            guard !samples.isEmpty else {
                let placeholder = Text("Waiting for ambient samples…")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundColor(EmberTheme.textMuted)
                context.draw(placeholder, at: CGPoint(x: plotRect.midX, y: plotRect.midY), anchor: .center)
                return
            }

            let maxLux = max(
                100.0,
                samples.reduce(0.0) { acc, item in
                    max(acc, max(item.rawLux, item.filteredLux))
                } * 1.12
            )

            let capacity = max(1, history.capacity - 1)
            let startOffset = max(0, history.capacity - samples.count)

            var rawPath = Path()
            var filteredPath = Path()
            var filteredFill = Path()

            for (idx, sample) in samples.enumerated() {
                let xFrac = samples.count == 1
                    ? 1.0
                    : Double(startOffset + idx) / Double(capacity)
                let x = plotRect.minX + CGFloat(xFrac) * plotRect.width

                let rawY = plotRect.maxY - CGFloat(KelvinColorMath.clamp(sample.rawLux / maxLux, min: 0.0, max: 1.0)) * plotRect.height
                let filtY = plotRect.maxY - CGFloat(KelvinColorMath.clamp(sample.filteredLux / maxLux, min: 0.0, max: 1.0)) * plotRect.height

                if idx == 0 {
                    rawPath.move(to: CGPoint(x: x, y: rawY))
                    filteredPath.move(to: CGPoint(x: x, y: filtY))
                    filteredFill.move(to: CGPoint(x: x, y: plotRect.maxY))
                    filteredFill.addLine(to: CGPoint(x: x, y: filtY))
                } else {
                    rawPath.addLine(to: CGPoint(x: x, y: rawY))
                    filteredPath.addLine(to: CGPoint(x: x, y: filtY))
                    filteredFill.addLine(to: CGPoint(x: x, y: filtY))
                }
            }

            if let last = samples.last {
                let lastX = plotRect.maxX
                filteredFill.addLine(to: CGPoint(x: lastX, y: plotRect.maxY))
                filteredFill.closeSubpath()

                context.fill(
                    filteredFill,
                    with: .linearGradient(
                        Gradient(colors: [
                            EmberTheme.emberOrange.opacity(0.24),
                            EmberTheme.emberOrange.opacity(0.02)
                        ]),
                        startPoint: CGPoint(x: plotRect.midX, y: plotRect.minY),
                        endPoint: CGPoint(x: plotRect.midX, y: plotRect.maxY)
                    )
                )

                // Draw Raw dashed trace
                context.stroke(
                    rawPath,
                    with: .color(Color.white.opacity(0.38)),
                    style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round, dash: [3, 2.5])
                )

                // Soft underglow for Filtered trace
                context.stroke(
                    filteredPath,
                    with: .color(EmberTheme.emberOrange.opacity(0.28)),
                    style: StrokeStyle(lineWidth: 4.0, lineCap: .round, lineJoin: .round)
                )

                // Crisp Filtered ember line
                context.stroke(
                    filteredPath,
                    with: .color(EmberTheme.emberOrange),
                    style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
                )

                // Latest filtered value marker
                let lastY = plotRect.maxY - CGFloat(KelvinColorMath.clamp(last.filteredLux / maxLux, min: 0.0, max: 1.0)) * plotRect.height
                let dotRect = CGRect(x: lastX - 2.5, y: lastY - 2.5, width: 5, height: 5)
                context.fill(Path(ellipseIn: dotRect), with: .color(EmberTheme.emberAmber))
            }

            // Scale ceiling label
            let maxLabel = Text("\(Int(maxLux.rounded())) lux")
                .font(.system(size: 7.5, weight: .medium, design: .monospaced))
                .foregroundColor(EmberTheme.textMuted)
            context.draw(maxLabel, at: CGPoint(x: plotRect.minX + 2, y: plotRect.minY + 1), anchor: .topLeading)
        }
        .frame(height: chartHeight)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.black.opacity(0.32))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(EmberTheme.hairline, lineWidth: 1)
        )
    }

    // MARK: - 2x3 Monospaced Metrics Grid

    private var metricsGrid: some View {
        let rawText = latest.map { $0.hasValidLux ? String(format: "%.0f lx", $0.rawLux) : "—" } ?? "—"
        let filtText = latest.map { String(format: "%.1f lx", $0.filteredLux) } ?? "—"
        let darknessText = latest.map { String(format: "%.2f", $0.darknessScore) } ?? "—"
        let circadianText = latest.map { String(format: "%.2f", $0.circadianProgress) } ?? "—"
        let deltaValue = latest?.ambientDeltaKelvin ?? 0.0
        let deltaText = String(format: "%+.0fK", deltaValue)
        let statusText = latest?.sensorStatus.displayLabel ?? "Idle"
        let isHolding = latest?.hysteresisSuppressed ?? false

        return VStack(spacing: 4) {
            HStack(spacing: 4) {
                metricCell(label: "Raw Lux", value: rawText)
                metricCell(label: "Filtered Lux", value: filtText, accent: true)
                metricCell(label: "Darkness (D)", value: darknessText)
            }
            HStack(spacing: 4) {
                metricCell(label: "Circadian (C)", value: circadianText)
                metricCell(label: "Fusion ΔK", value: deltaText, accent: abs(deltaValue) >= 1.0)
                statusCell(label: "Status", value: statusText, holding: isHolding)
            }
        }
    }

    private func metricCell(label: String, value: String, accent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 8.5, weight: .medium))
                .foregroundStyle(EmberTheme.textMuted)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(accent ? EmberTheme.emberAmber : EmberTheme.textPrimary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color.black.opacity(0.22))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(EmberTheme.hairline, lineWidth: 0.75)
        )
    }

    private func statusCell(label: String, value: String, holding: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 8.5, weight: .medium))
                .foregroundStyle(EmberTheme.textMuted)
                .lineLimit(1)
            HStack(spacing: 4) {
                if holding {
                    Circle()
                        .fill(EmberTheme.emberAmber)
                        .frame(width: 5, height: 5)
                        .help("Hysteresis deadband holding steady")
                } else {
                    Circle()
                        .fill(Color.white.opacity(0.22))
                        .frame(width: 5, height: 5)
                }
                Text(value)
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(EmberTheme.textPrimary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color.black.opacity(0.22))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(EmberTheme.hairline, lineWidth: 0.75)
        )
    }
}
