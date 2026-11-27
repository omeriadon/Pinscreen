import SwiftUI
import UIKit

extension RGB8 {
	var color: Color {
		Color(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255)
	}

	init(_ color: Color) {
		let ui = UIColor(color)
		var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
		if let srgb = ui.cgColor.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil),
		   let c = srgb.components, c.count >= 3 {
			r = c[0]; g = c[1]; b = c[2]
		} else {
			ui.getRed(&r, green: &g, blue: &b, alpha: &a)
		}
		self.init(srgb: SIMD3(Float(r), Float(g), Float(b)))
	}
}

extension Binding where Value == RGB8 {
	/// For ColorPicker.
	var color: Binding<Color> {
		Binding<Color>(get: { wrappedValue.color }, set: { wrappedValue = RGB8($0) })
	}
}

/// A labelled slider row for the settings panel.
struct SliderRow: View {
	let title: String
	@Binding var value: Float
	let range: ClosedRange<Float>
	var format: (Float) -> String = { String(format: "%.2f", $0) }
	/// Only set the value when the drag ends, for settings that rebuild the whole board (cube count, levels):
	/// on big boards that's too much work to do on every tick.
	var commitOnRelease = false

	@State private var draft: Float?

	var body: some View {
		let shown = draft ?? value
		VStack(alignment: .leading, spacing: 4) {
			HStack {
				Text(title)
				Spacer()
				Text(format(shown))
					.monospacedDigit()
					.foregroundStyle(.secondary)
			}
			if commitOnRelease {
				Slider(value: Binding(get: { draft ?? value }, set: { draft = $0 }), in: range) { editing in
					if !editing, let d = draft {
						value = d
						draft = nil
					}
				}
			} else {
				Slider(value: $value, in: range)
			}
		}
	}
}

extension Binding where Value == Int {
	var float: Binding<Float> {
		Binding<Float>(get: { Float(wrappedValue) }, set: { wrappedValue = Int($0.rounded()) })
	}
}

/// The brush size slider on the left edge of the editor: a wide track you can grab anywhere.
struct BrushSizeSlider: View {
	@Binding var value: Float
	var height: CGFloat = 240
	var label = "Brush size"
	/// When a drag lets go, for edits that are one undo step per drag.
	var onEnded: (() -> Void)? = nil

	var body: some View {
		GeometryReader { geo in
			ZStack(alignment: .bottom) {
				Capsule().fill(.primary.opacity(0.12))
				Capsule()
					.fill(.primary.opacity(0.85))
					.frame(height: max(geo.size.width, geo.size.height * CGFloat(value)))
			}
			.contentShape(Rectangle().inset(by: -14))
			.gesture(
				DragGesture(minimumDistance: 0)
					.onChanged { g in
						let v = 1 - g.location.y / geo.size.height
						value = Float(min(max(v, 0), 1))
					}
					.onEnded { _ in onEnded?() }
			)
		}
		.frame(width: 16, height: height)
		.padding(.horizontal, 14)
		.accessibilityElement()
		.accessibilityLabel(label)
		.accessibilityValue("\(Int(value * 100)) percent")
		.accessibilityAdjustableAction { direction in
			switch direction {
			case .increment: value = min(1, value + 0.05)
			case .decrement: value = max(0, value - 0.05)
			@unknown default: break
			}
		}
	}
}

/// Lift or lower: a vertical slider with zero in the middle. Up raises the cubes a brush touches, down lowers
/// them, the middle leaves their height alone. Double-tap to snap back to the middle. With `steps`, it moves
/// in whole steps (levels), so what it shows is exactly what solid tips do.
struct LiftSlider: View {
	@Binding var value: Float
	var height: CGFloat = 240
	var steps: Int? = nil
	var label = "Lift"

	var body: some View {
		GeometryReader { geo in
			let h = geo.size.height
			let mid = h / 2
			let fill = CGFloat(abs(value)) * mid
			ZStack(alignment: .top) {
				Capsule().fill(.primary.opacity(0.12))
				// From the middle up (lift) or down (lower).
				RoundedRectangle(cornerRadius: geo.size.width / 2)
					.fill(.primary.opacity(0.85))
					.frame(height: max(4, fill))
					.offset(y: value >= 0 ? mid - max(4, fill) : mid)
				// The middle: a notch across the track, no wider than it.
				Rectangle()
					.fill(.primary.opacity(0.5))
					.frame(width: geo.size.width, height: 2)
					.offset(y: mid - 1)
			}
			.frame(width: geo.size.width, height: h)
			.contentShape(Rectangle().inset(by: -14))
			// Click or touch anywhere to jump there, drag to adjust; a double-tap goes back to the middle.
			.gesture(
				DragGesture(minimumDistance: 0).onChanged { g in
					set(Float(1 - 2 * g.location.y / h))
				}
			)
			.simultaneousGesture(TapGesture(count: 2).onEnded { value = 0 })
		}
		.frame(width: 16, height: height)
		.padding(.horizontal, 14)
		.sensoryFeedback(.selection, trigger: value == 0)
		.accessibilityElement()
		.accessibilityLabel(label)
		.accessibilityValue(Self.describe(value, steps: steps))
		.accessibilityHint("Double-tap to leave heights alone")
		.accessibilityAdjustableAction { direction in
			let step = steps.map { 1 / Float($0) } ?? 0.05
			switch direction {
			case .increment: set(value + step)
			case .decrement: set(value - step)
			@unknown default: break
			}
		}
	}

	private func set(_ v: Float) {
		var v = min(max(v, -1), 1)
		if let steps, steps > 0 {
			v = (v * Float(steps)).rounded() / Float(steps)
		} else if abs(v) < 0.04 {
			// A little stickiness at zero, so "don't change height" is easy to hit.
			v = 0
		}
		value = v
	}

	/// "+2", "−1", "0" in levels; or "+40%" without steps.
	static func describe(_ v: Float, steps: Int?) -> String {
		let n: Int
		if let steps, steps > 0 {
			n = Int((v * Float(steps)).rounded())
		} else {
			n = Int((v * 100).rounded())
		}
		let unit = steps == nil ? "%" : ""
		if n == 0 { return "0" }
		return (n > 0 ? "+" : "−") + "\(abs(n))" + unit
	}
}

/// The system share sheet, for exported images (it includes Save Image).
struct ShareSheet: UIViewControllerRepresentable {
	let url: URL

	func makeUIViewController(context: Context) -> UIActivityViewController {
		UIActivityViewController(activityItems: [url], applicationActivities: nil)
	}

	func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct ExportedImage: Identifiable {
	let url: URL
	var id: URL { url }
}
