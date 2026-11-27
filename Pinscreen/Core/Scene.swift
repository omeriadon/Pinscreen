import Foundation
import simd

// MARK: - Board

/// The physical board in world units. The short side is 2 units wide; z is up; the base plate's top is z = 0.
nonisolated struct BoardGeometry: Equatable {
	let nx: Int
	let ny: Int
	/// Distance between neighbouring cubes.
	let pitch: Float
	let halfW: Float
	let halfH: Float
	let maxHeight: Float
	/// The base plate, a little bigger than the cubes.
	let outerHalfW: Float
	let outerHalfH: Float
	let plateThickness: Float
	/// Honeycomb: pointy-topped hexagons, every other row shifted half a pitch, rows closer together.
	let hex: Bool
	/// Distance between rows: the pitch, or √3⁄2 of it on a honeycomb.
	let rowPitch: Float

	init(aspect: BoardAspect, settings s: PinscreenSettings) {
		let across = max(8, min(PinscreenSettings.pinsAcrossRange.upperBound, s.pinsAcross))
		let p = 2 / Float(across)
		hex = s.honeycomb
		let root3 = Float(3).squareRoot()
		let rp = hex ? p * root3 / 2 : p
		// The board is 2 units on its short side and 3 on its long one, whatever the layout.
		let (w, h): (Float, Float) = switch aspect {
		case .square: (2, 2)
		case .portrait: (2, 3)
		case .landscape: (3, 2)
		}
		nx = max(2, Int((w / p).rounded()))
		ny = max(2, Int((h / rp).rounded()))
		pitch = p
		rowPitch = rp
		// Shifted rows stick out half a pitch; hexagon tips a little past the outer rows' centres.
		halfW = (Float(nx) + (hex ? 0.5 : 0)) * p / 2
		if hex {
			let rowsSpan = Float(ny - 1) * rp
			halfH = (rowsSpan + p * 2 / root3) / 2
		} else {
			halfH = Float(ny) * p / 2
		}
		maxHeight = max(0.1, s.maxHeight) * p
		let margin = p * 0.6
		outerHalfW = halfW + margin
		outerHalfH = halfH + margin
		plateThickness = 0.08
	}

	/// World position of cube (x, y)'s centre.
	func center(_ x: Int, _ y: Int) -> SIMD2<Float> {
		guard hex else { return SIMD2(-halfW + (Float(x) + 0.5) * pitch, halfH - (Float(y) + 0.5) * pitch) }
		let shift: Float = y % 2 == 1 ? 0.5 : 0
		let top = halfH - pitch / Float(3).squareRoot()
		return SIMD2(-halfW + (Float(x) + 0.5 + shift) * pitch, top - Float(y) * rowPitch)
	}

	/// Highest point of anything on the board.
	var topZ: Float { maxHeight }

	/// World point on the board for 0…1 canvas coordinates (v down).
	func world(uv: SIMD2<Float>) -> SIMD2<Float> {
		SIMD2(-halfW + uv.x * 2 * halfW, halfH - uv.y * 2 * halfH)
	}

	func uv(world p: SIMD2<Float>) -> SIMD2<Float> {
		SIMD2((p.x + halfW) / (2 * halfW), (halfH - p.y) / (2 * halfH))
	}
}

// MARK: - Camera

nonisolated struct CameraBasis {
	var position: SIMD3<Float>
	var right: SIMD3<Float>
	var up: SIMD3<Float>
	var forward: SIMD3<Float>
	var tanHalfFov: Float
	var aspect: Float

	func ray(ndc: SIMD2<Float>) -> (origin: SIMD3<Float>, direction: SIMD3<Float>) {
		let d = forward + ndc.x * tanHalfFov * aspect * right + ndc.y * tanHalfFov * up
		return (position, simd_normalize(d))
	}

	/// Where a screen point lands on the plane z = `planeZ`.
	func point(ndc: SIMD2<Float>, planeZ: Float) -> SIMD2<Float>? {
		let r = ray(ndc: ndc)
		guard r.direction.z < -1e-4 else { return nil }
		let t = (planeZ - r.origin.z) / r.direction.z
		let p = r.origin + r.direction * t
		return SIMD2(p.x, p.y)
	}

	/// The same camera as a matrix for the rasteriser, matching `ray(ndc:)` exactly.
	/// `depthRange` is how far either side of the board's centre anything can be.
	func viewProjection(target: SIMD3<Float>, depthRange: Float) -> simd_float4x4 {
		let back = -forward
		let view = simd_float4x4(rows: [
			SIMD4(right, -simd_dot(right, position)),
			SIMD4(up, -simd_dot(up, position)),
			SIMD4(back, -simd_dot(back, position)),
			SIMD4(0, 0, 0, 1),
		])
		let distance = simd_length(position - target)
		let near = max(0.02, distance - depthRange)
		let far = distance + depthRange
		let f = 1 / tanHalfFov
		let proj = simd_float4x4(columns: (
			SIMD4(f / aspect, 0, 0, 0),
			SIMD4(0, f, 0, 0),
			SIMD4(0, 0, far / (near - far), -1),
			SIMD4(0, 0, near * far / (near - far), 0)
		))
		return proj * view
	}
}

/// Top-down by default; two fingers swing it into 3D.
nonisolated struct OrbitCamera: Equatable {
	/// Turn around the board's vertical axis.
	var yaw: Float = 0
	/// 0 is straight down; up to ~1.15 rad is a low, dramatic angle.
	var tilt: Float = 0

	static let maxTilt: Float = 1.15
	static let fovDegrees: Float = 22

	var isTopDown: Bool { abs(remainder(yaw, 2 * .pi)) < 1e-4 && tilt < 1e-4 }

	/// How boards sit on the shelf. Thumbnails are rendered like this, and the editor opens from it.
	static let shelf = OrbitCamera(yaw: -0.18, tilt: 0.42)
	static let shelfMargin = SIMD2<Float>(0.94, 0.94)
	/// How much of the editor's space the board fills.
	static let editorMargin = SIMD2<Float>(0.86, 0.78)

	/// The point the camera orbits around.
	static func target(_ g: BoardGeometry) -> SIMD3<Float> { SIMD3(0, 0, g.topZ * 0.3) }

	func basis(geometry g: BoardGeometry, aspect: Float, margin: SIMD2<Float> = SIMD2(0.86, 0.78)) -> CameraBasis {
		let tanHalf = tan(Self.fovDegrees * .pi / 360)
		let toCamera = SIMD3<Float>(sin(tilt) * sin(yaw), -sin(tilt) * cos(yaw), cos(tilt))
		let forward = -toCamera
		let right = SIMD3<Float>(cos(yaw), sin(yaw), 0)
		let up = simd_normalize(simd_cross(right, forward))
		let target = Self.target(g)

		// Fit the board's bounding box on screen, whatever the angle.
		var distance: Float = 0.5
		for cx in [-g.outerHalfW, g.outerHalfW] {
			for cy in [-g.outerHalfH, g.outerHalfH] {
				for cz in [-g.plateThickness, g.topZ] {
					let c = SIMD3(cx, cy, cz) - target
					let x = abs(simd_dot(c, right))
					let y = abs(simd_dot(c, up))
					let depth = simd_dot(c, toCamera)
					distance = max(distance, depth + x / (tanHalf * aspect * margin.x), depth + y / (tanHalf * margin.y))
				}
			}
		}
		return CameraBasis(position: target + toCamera * distance, right: right, up: up, forward: forward, tanHalfFov: tanHalf, aspect: aspect)
	}
}

// MARK: - Light

nonisolated enum LightRig {
	/// One fixed lamp, 50° above the horizon, over the board's top-left corner. It belongs to the board,
	/// so turning the board turns the lighting with it.
	static let direction: SIMD3<Float> = {
		let elevation: Float = 50 * .pi / 180
		let across = SIMD2<Float>(-1, 1) / sqrt(2) * cos(elevation)
		return simd_normalize(SIMD3(across.x, across.y, sin(elevation)))
	}()
}

// MARK: - Backdrop

/// The background is a dark grey (11% linear), tinted by the board's own colours: the more colourful
/// the board, the more colourful the backdrop.
nonisolated struct BackdropPalette: Equatable {
	/// Four linear colours.
	var colors: [SIMD3<Float>]
	var colourfulness: Float

	static func neutral(_ tone: BackdropTone) -> BackdropPalette {
		let base: Float = tone == .dark ? darkBase : 0.8
		return BackdropPalette(colors: Array(repeating: SIMD3(repeating: base), count: 4), colourfulness: 0)
	}

	/// The neutral backdrop: 11% grey in linear light.
	static let darkBase: Float = 0.11

	static func make(field: PinField, tone: BackdropTone, strength: Float) -> BackdropPalette {
		var weights = [Float](repeating: 0, count: 12)
		var sums = [SIMD3<Float>](repeating: .zero, count: 12)
		var saturation: Float = 0
		var cache: [UInt32: SIMD3<Float>] = [:]
		// A sample of the cubes is plenty for four colours: at most ~20k, so huge boards stay quick.
		let paint = field.paint
		let step = max(1, paint.count / 20_000)
		var sampled = 0
		for i in stride(from: 0, to: paint.count, by: step) {
			sampled += 1
			let p = paint[i]
			guard p != 0 else { continue }
			let hsv: SIMD3<Float>
			if let c = cache[p] {
				hsv = c
			} else {
				hsv = ColorMath.hsv(RGB8(packed: p)?.srgb ?? .zero)
				cache[p] = hsv
			}
			let w = hsv.y * (0.25 + 0.75 * hsv.z)
			guard w > 0.04 else { continue }
			let bin = min(11, Int(hsv.x * 12))
			weights[bin] += w
			sums[bin] += (RGB8(packed: p)?.srgb ?? .zero) * w
			saturation += w
		}
		let total = Float(max(sampled, 1))
		let colourfulness = min(1, saturation / total * 3)

		let ranked = weights.indices.filter { weights[$0] > 0 }.sorted { weights[$0] > weights[$1] }.prefix(4)
		var picks: [SIMD3<Float>] = ranked.map { sums[$0] / weights[$0] }
		if picks.isEmpty { return neutral(tone) }
		while picks.count < 4 { picks.append(picks[picks.count % max(ranked.count, 1)]) }

		let k = min(1, simd_clamp(strength, 0, 2) * (0.12 + 0.5 * colourfulness))
		let colors: [SIMD3<Float>] = picks.map { srgb in
			let lin = ColorMath.srgbToLinear(srgb)
			if tone == .dark {
				// Mostly grey: the tint is a dim wash, never a bright colour.
				let dim = lin * 0.2
				return SIMD3(repeating: darkBase) * (1 - k) + dim * k
			} else {
				let pastel = SIMD3(repeating: 0.8) * 0.45 + lin * 0.55
				return SIMD3(repeating: 0.82) * (1 - k) + pastel * k
			}
		}
		return BackdropPalette(colors: colors, colourfulness: colourfulness)
	}

	/// Visibly different enough to be worth updating the backdrop.
	func differs(from o: BackdropPalette) -> Bool {
		zip(colors, o.colors).contains { simd_length($0 - $1) > 0.004 }
	}

	/// sRGB colours for ColorfulX, which wants display colours.
	var srgbColors: [SIMD3<Float>] {
		colors.map(ColorMath.linearToSRGB)
	}
}

// MARK: - GPU uniforms (layout must match Shaders.metal)

nonisolated struct CubeUniforms {
	var viewProjection = matrix_identity_float4x4
	/// halfW, halfH, pitch, max height
	var board = SIMD4<Float>()
	/// cube half-width, plate half-width, plate half-height, plate thickness
	var sizes = SIMD4<Float>()
	/// nx, ny
	var grid = SIMD4<UInt32>()
	/// direction towards the light, strength
	var light = SIMD4<Float>()
	/// camera position, ambient
	var eye = SIMD4<Float>()
	/// linear plate colour
	var plate = SIMD4<Float>()
	/// Rounded cubes: corner radius (fraction of half-width), top bevel (world units), points per corner;
	/// x = 0 draws plain boxes. w is 1 for hexagonal columns on a honeycomb.
	var shape = SIMD4<Float>()
	/// Row pitch, and the first row's centre from the top edge.
	var rows = SIMD4<Float>()

	init() {}

	/// Bigger boards draw plain boxes even when rounded.
	static let maxRoundedPins = 60_000

	/// - viewport: where the camera's picture goes on screen, as a scale and offset in NDC. Identity fills the view.
	init(geometry g: BoardGeometry, settings s: PinscreenSettings, camera: CameraBasis, light: SIMD3<Float> = LightRig.direction,
	     viewport: (scale: SIMD2<Float>, offset: SIMD2<Float>) = (SIMD2(1, 1), SIMD2(0, 0))) {
		let fit = simd_float4x4(rows: [
			SIMD4(viewport.scale.x, 0, 0, viewport.offset.x),
			SIMD4(0, viewport.scale.y, 0, viewport.offset.y),
			SIMD4(0, 0, 1, 0),
			SIMD4(0, 0, 0, 1),
		])
		viewProjection = fit * camera.viewProjection(target: OrbitCamera.target(g), depthRange: simd_length(SIMD2(g.outerHalfW, g.outerHalfH)) + g.topZ + 0.2)
		board = SIMD4(g.halfW, g.halfH, g.pitch, g.maxHeight)
		sizes = SIMD4(g.pitch * 0.5 * simd_clamp(s.fill, 0.3, 1), g.outerHalfW, g.outerHalfH, g.plateThickness)
		grid = SIMD4(UInt32(g.nx), UInt32(g.ny), 0, 0)
		self.light = SIMD4(simd_normalize(light), simd_clamp(s.lightStrength, 0, 1.5))
		eye = SIMD4(camera.position, simd_clamp(s.ambientLevel, 0, 1))
		plate = SIMD4(s.plateColor.linear, 1)
		let round = simd_clamp(s.roundness, 0, 1)
		let pins = g.nx * g.ny
		// Fewer points per corner on bigger boards; past ~245 × 245 each cube is a couple of pixels, so they're
		// drawn as plain boxes, which costs far less.
		let firstRow: Float = g.hex ? g.pitch / Float(3).squareRoot() : g.pitch / 2
		rows = SIMD4(g.rowPitch, firstRow, 0, 0)
		if g.hex {
			shape = SIMD4(0, 0, 0, 1)
		} else if round > 0.01, pins <= Self.maxRoundedPins {
			let half = sizes.x
			let points: Float = pins <= 12_000 ? 4 : pins <= 40_000 ? 3 : 2
			shape = SIMD4(round, half * 0.45 * round, points, 0)
		}
	}
}
