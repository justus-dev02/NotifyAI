//
//  LiveWaveform.swift
//  DesignSystem
//

import SwiftUI

/// The voice of a running recording as soft, flowing waves.
///
/// Levels arrive ten times per second; drawn as bars they jump. Here they only set how high the
/// waves are, and the waves move on every frame: the height follows the level with a short
/// easing, so the picture stays smooth whatever the rate of the levels. Three layers with
/// different frequencies and directions overlap and taper towards both ends, which reads as a
/// voice rather than as a meter. Paused, the waves rest as a calm grey line.
public struct LiveWaveform: View {
    /// Recent levels (0…1), oldest first. Only the last few matter.
    public let levels: [Float]
    public var isActive = true
    public var tint: Color = Theme.recording

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var smoother = LevelSmoother()

    public init(levels: [Float], isActive: Bool = true, tint: Color = Theme.recording) {
        self.levels = levels
        self.isActive = isActive
        self.tint = tint
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !isActive)) { context in
            Canvas { canvas, size in
                let time = context.date.timeIntervalSinceReferenceDate
                let level = isActive ? smoother.value(toward: target, at: time) : 0
                draw(in: &canvas, size: size, level: level, time: reduceMotion ? time * 0.25 : time)
            }
        }
        .accessibilityHidden(true)
    }

    /// The level the waves move towards: the louder of the latest readings, so syllables show.
    private var target: Double {
        let recent = levels.suffix(3)
        guard !recent.isEmpty else { return 0 }
        let mean = recent.reduce(0, +) / Float(recent.count)
        return Double(max(mean, recent.last ?? 0))
    }

    private struct Layer {
        let height: Double
        /// Waves across the width.
        let frequency: Double
        /// Radians per second; the sign sets the direction.
        let speed: Double
        let phase: Double
        let lineWidth: Double
        let opacity: Double
    }

    private static let layers = [
        Layer(height: 1, frequency: 1.6, speed: 2.6, phase: 0, lineWidth: 2.4, opacity: 1),
        Layer(height: 0.7, frequency: 2.3, speed: -1.9, phase: 1.3, lineWidth: 1.6, opacity: 0.55),
        Layer(height: 0.45, frequency: 3.2, speed: 3.4, phase: 2.6, lineWidth: 1.2, opacity: 0.35),
    ]

    private func draw(in canvas: inout GraphicsContext, size: CGSize, level: Double, time: TimeInterval) {
        let middle = size.height / 2
        // Silence still breathes a little, so a running recording never looks frozen.
        let amplitude = (size.height / 2 - 1.5) * (isActive ? max(0.06, level) : 0.02)
        let colors = isActive ? [tint.opacity(0.55), tint, Color.pink, tint.opacity(0.55)] : [Color.secondary.opacity(0.5)]
        let shading = GraphicsContext.Shading.linearGradient(
            Gradient(colors: colors),
            startPoint: .zero,
            endPoint: CGPoint(x: size.width, y: 0)
        )

        for (index, layer) in Self.layers.enumerated().reversed() {
            let points = wave(size: size, middle: middle, amplitude: amplitude * layer.height, layer: layer, time: time)
            if index == 0, isActive {
                // A soft body under the main wave: its mirror image closes the shape.
                var body = Path()
                body.addLines(points + points.reversed().map { CGPoint(x: $0.x, y: 2 * middle - $0.y) })
                body.closeSubpath()
                canvas.fill(body, with: .linearGradient(
                    Gradient(colors: [tint.opacity(0), tint.opacity(0.16), tint.opacity(0)]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: size.width, y: 0)
                ))
            }
            var line = Path()
            line.addLines(points)
            var layerContext = canvas
            layerContext.opacity = layer.opacity
            layerContext.stroke(line, with: shading, style: StrokeStyle(lineWidth: layer.lineWidth, lineCap: .round, lineJoin: .round))
        }
    }

    private func wave(size: CGSize, middle: Double, amplitude: Double, layer: Layer, time: TimeInterval) -> [CGPoint] {
        let width = max(size.width, 1)
        let count = max(24, Int(width / max(1.5, width / 160)))
        return (0...count).map { index in
            let position = Double(index) / Double(count)
            // Tapers to zero at both ends, round in the middle.
            let envelope = pow(sin(.pi * position), 2)
            let y = middle + amplitude * envelope * sin(2 * .pi * layer.frequency * position + layer.speed * time + layer.phase)
            return CGPoint(x: position * width, y: y)
        }
    }
}

/// Eases the shown level towards the latest reading, frame by frame. A reference type, so the
/// drawing can update it without causing another render.
private final class LevelSmoother {
    private var value = 0.0
    private var lastTime: TimeInterval?

    func value(toward target: Double, at time: TimeInterval) -> Double {
        let elapsed = lastTime.map { min(max(time - $0, 0), 0.1) } ?? 0
        lastTime = time
        // Rises quickly with a syllable, falls a little slower, like a voice.
        let rate = target > value ? 14.0 : 7.0
        value += (target - value) * (1 - exp(-rate * elapsed))
        return value
    }
}
