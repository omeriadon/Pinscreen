import Foundation
import simd

/// A gradient that lives on the board as an object, not as paint: two ends you can drag about, a colour
/// (or none) and a lift at each end. It's applied on top of the canvas whenever the pins are worked out, so
/// editing or deleting it never loses what's painted underneath.
///
/// Heights add to the paint's (a ramp under a sculpted hill lifts the hill). Colours show where the board
/// is unpainted: painted cubes keep their paint. Later gradients sit on top of earlier ones.
nonisolated struct BoardGradient: Codable, Equatable, Identifiable, Sendable {
	enum Kind: String, Codable, CaseIterable, Sendable {
		case linear, radial

		var title: String { self == .linear ? "Linear" : "Radial" }
		var symbol: String { self == .linear ? "square.bottomhalf.filled" : "circle.dotted.circle" }
	}

	var id = UUID()
	var kind: Kind = .linear
	/// The two ends, in canvas coordinates 0…1 (v down). Radial gradients go from the centre (start) outwards.
	var start = SIMD2<Float>(0.5, 0.15)
	var end = SIMD2<Float>(0.5, 0.85)
	/// Colour at each end, or nil for none (the unpainted colour shows through).
	var startColor: RGB8?
	var endColor: RGB8?
	/// Lift at each end, 0…1 of full height.
	var startHeight: Float = 1
	var endHeight: Float = 0

	/// How far along (0…1) a canvas point is. `size` is the canvas in texels, so radial ones stay round.
	func t(at uv: SIMD2<Float>, size: SIMD2<Float>) -> Float {
		let p = uv * size, a = start * size, b = end * size
		let ab = b - a
		let len2 = max(simd_length_squared(ab), 1e-6)
		switch kind {
		case .linear: return simd_clamp(simd_dot(p - a, ab) / len2, 0, 1)
		case .radial: return simd_clamp(simd_length(p - a) / len2.squareRoot(), 0, 1)
		}
	}

	/// Lift (0…1) and colour (linear, with coverage 0…1) at `t`.
	func sample(_ t: Float) -> (height: Float, color: SIMD3<Float>, coverage: Float) {
		Prepared(self).sample(t)
	}

	/// Ready to sample per pin: colours already in linear light.
	struct Prepared {
		let gradient: BoardGradient
		let ca: SIMD3<Float>, cb: SIMD3<Float>
		let aa: Float, ab: Float

		init(_ g: BoardGradient) {
			gradient = g
			ca = g.startColor?.linear ?? .zero
			cb = g.endColor?.linear ?? .zero
			aa = g.startColor == nil ? 0 : 1
			ab = g.endColor == nil ? 0 : 1
		}

		func t(at uv: SIMD2<Float>, size: SIMD2<Float>) -> Float { gradient.t(at: uv, size: size) }

		func sample(_ t: Float) -> (height: Float, color: SIMD3<Float>, coverage: Float) {
			let h = gradient.startHeight + (gradient.endHeight - gradient.startHeight) * t
			let coverage = aa + (ab - aa) * t
			guard coverage > 0.001 else { return (h, .zero, 0) }
			// Premultiplied, so fading to "none" doesn't darken on the way.
			let c = (ca * aa * (1 - t) + cb * ab * t) / coverage
			return (h, c, coverage)
		}
	}

}
