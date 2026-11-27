import Foundation
import simd

/// The pinscreen you see on first launch, painted with the same brushes you use.
nonisolated enum DemoArt {
	static func paint(_ canvas: PaintCanvas) {
		let w = Float(canvas.width), h = Float(canvas.height)
		let s = min(w, h)
		func p(_ x: Float, _ y: Float) -> SIMD2<Float> { SIMD2(x * w, y * h) }

		// A soft sunset gradient sweeping up from the bottom.
		canvas.beginStroke()
		canvas.gradient(from: p(0.5, 1.05), to: p(0.5, 0.38), radial: false, color: RGB8(hex: 0xFF5A1F).packed)
		canvas.endStroke()

		// Two soft hills that overlap.
		canvas.beginStroke()
		canvas.stamp(from: p(0.32, 0.36), to: p(0.32, 0.36), radius: s * 0.27, brush: .paint(RGB8(hex: 0x0A84FF).packed, soft: true))
		canvas.endStroke()
		canvas.beginStroke()
		canvas.stamp(from: p(0.6, 0.5), to: p(0.6, 0.5), radius: s * 0.24, brush: .paint(RGB8(hex: 0xFF2D55).packed, soft: true))
		canvas.endStroke()

		// A hard sun and a crisp ring around it.
		canvas.beginStroke()
		canvas.stamp(from: p(0.7, 0.24), to: p(0.7, 0.24), radius: s * 0.085, brush: .paint(RGB8(hex: 0xFFCC00).packed))
		canvas.endStroke()
		canvas.beginStroke()
		let ring: Float = s * 0.14
		var last = p(0.7, 0.24) + SIMD2(ring, 0)
		for k in 1 ... 64 {
			let a = Float(k) / 64 * 2 * .pi
			let next = p(0.7, 0.24) + SIMD2(cos(a), sin(a)) * ring
			canvas.stamp(from: last, to: next, radius: s * 0.012, brush: .paint(RGB8(hex: 0xFFFFFF).packed))
			last = next
		}
		canvas.endStroke()

		// A hard white wave across the middle.
		canvas.beginStroke()
		var prev = p(0.06, 0.7)
		for k in 1 ... 80 {
			let x = 0.06 + Float(k) / 80 * 0.88
			let next = p(x, 0.7 + 0.05 * sin(x * 14))
			canvas.stamp(from: prev, to: next, radius: s * 0.018, brush: .paint(RGB8(hex: 0xF2F2F7).packed))
			prev = next
		}
		canvas.endStroke()
	}
}
