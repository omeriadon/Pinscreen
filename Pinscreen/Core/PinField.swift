import Foundation
import Metal
import simd

/// The pins themselves: where each one wants to be, where it is, and its colour.
///
/// The paint canvas is dithered into pin targets on the CPU (it's at most ~25k pins, and error
/// diffusion is sequential anyway). Each pin then springs towards its target, and only the pins that
/// moved are uploaded to the GPU.
nonisolated final class PinField {
	let nx: Int
	let ny: Int
	let hex: Bool
	/// Where on the canvas each pin samples its paint (0…1).
	private let sampleUV: [SIMD2<Float>]
	private(set) var target: [Float]
	private(set) var height: [Float]
	private var velocity: [Float]
	private(set) var color: [SIMD3<Float>]
	/// The sRGB colour of each raised pin, or 0 for a resting one. Drives the backdrop tint.
	private(set) var paint: [UInt32]
	private var staging: [Float16]
	private var errors: [Float]
	private var dirtyMin = SIMD2<Int>(Int.max, Int.max)
	private var dirtyMax = SIMD2<Int>(-1, -1)
	private(set) var isAnimating = false
	/// Waves going out across the pins. They only move what's drawn, never the targets, so the art is untouched.
	private var ripples: [Ripple] = []
	/// Each pin's offset from its wave, added on upload.
	private var wave: [Float]
	/// Pins the waves touched last frame, so they're put back once a wave has passed.
	private var waveRect: (lo: SIMD2<Int>, hi: SIMD2<Int>)?

	private struct Ripple {
		var centre: SIMD2<Float>
		var age: Float = 0
	}

	init(geometry g: BoardGeometry) {
		nx = g.nx
		ny = g.ny
		hex = g.hex
		var uvs: [SIMD2<Float>] = []
		uvs.reserveCapacity(g.nx * g.ny)
		for y in 0 ..< g.ny {
			for x in 0 ..< g.nx {
				uvs.append(simd_clamp(g.uv(world: g.center(x, y)), SIMD2(repeating: 0), SIMD2(repeating: 0.99999)))
			}
		}
		sampleUV = uvs
		let n = nx * ny
		target = Array(repeating: 0, count: n)
		height = Array(repeating: 0, count: n)
		velocity = Array(repeating: 0, count: n)
		color = Array(repeating: SIMD3(repeating: 0.6), count: n)
		paint = Array(repeating: 0, count: n)
		staging = Array(repeating: 0, count: n * 4)
		errors = Array(repeating: 0, count: n)
		wave = Array(repeating: 0, count: n)
		markAllDirty()
	}

	/// Whether this field's pins line up with `g`'s.
	func matches(_ g: BoardGeometry) -> Bool {
		nx == g.nx && ny == g.ny && hex == g.hex
	}

	struct Changes {
		var risen = 0
		var fallen = 0
		/// Mean x of changed pins, 0…1, for panning the clicks.
		var centroidX: Float = 0.5
		var any: Bool { risen + fallen > 0 }
	}

	// MARK: Solve

	/// Dithers the canvas into pin targets and colours.
	/// - instant: jump straight there (opening a pinscreen, thumbnails) instead of springing.
	/// - region: only the pins sampling this part of the canvas (texels). Mid-stroke this is all that changed,
	///   which keeps big brushes on big boards fast. Ignored for error diffusion, where every pin affects the next.
	@discardableResult
	func solve(canvas: PaintCanvas, settings s: PinscreenSettings, instant: Bool = false, region: TexelRect? = nil) -> Changes {
		let levels = max(2, min(PinscreenSettings.maxLevels, s.levels))
		let steps = Float(levels - 1)
		let rest = simd_clamp(s.restHeight, 0, 0.9)
		let unpainted = s.unpaintedColor.linear
		let ordered = OrderedThreshold(pattern: s.pattern, scale: s.patternScale, angleDegrees: s.patternAngle)
		let diffusion = DiffusionKernel(pattern: s.pattern)
		let gamma = max(0.2, s.gamma), contrast = s.contrast
		// Linear colours worked out once, not per pin.
		let gradients = s.gradients.map { BoardGradient.Prepared($0) }
		let canvasSize = SIMD2(Float(canvas.width), Float(canvas.height))

		if diffusion != nil {
			for i in errors.indices { errors[i] = 0 }
		}

		var xs = 0 ... nx - 1, ys = 0 ... ny - 1
		if let region, diffusion == nil {
			guard let px = pins(sampling: region.minX ... region.maxX, size: canvas.width, along: 0),
			      let py = pins(sampling: region.minY ... region.maxY, size: canvas.height, along: 1)
			else { return Changes() }
			xs = px
			ys = py
		}

		var changes = Changes()
		var centroid: Float = 0

		for y in ys {
			// Serpentine order keeps error diffusion from smearing in one direction.
			let reverse = diffusion != nil && y % 2 == 1
			for k in 0 ..< xs.count {
				let x = reverse ? xs.upperBound - k : xs.lowerBound + k
				let i = y * nx + x
				let uv = sampleUV[i]
				let texel = canvas.texel(canvas.texelIndex(u: uv.x, v: uv.y))

				func shaped(_ v: Float) -> Float {
					// Fully painted and fully empty stay exactly that, so solid paint never dithers.
					if v <= 0 { return 0 }
					if v >= 1 { return 1 }
					return simd_clamp((pow(simd_clamp(v, 0, 1), gamma) - 0.5) * contrast + 0.5, 0, 1)
				}

				func quantize(_ value: Float, _ steps: Float) -> Float {
					if let diffusion {
						// Solid paint and bare board ignore neighbours' error, so hard edges stay crisp.
						if value <= 0 || value >= 1 { return value * steps }
						let v = value + errors[i]
						let q = simd_clamp((v * steps).rounded(), 0, steps)
						diffusion.spread(v - q / steps, x: x, y: y, reverse: reverse, nx: nx, ny: ny, into: &errors)
						return q
					}
					// Heights exactly on a level stay there; in between, the pattern picks the level above or below.
					let scaled = value * steps
					if scaled == scaled.rounded() { return scaled }
					let t = ordered.threshold(x, y)
					return simd_clamp(floor(scaled + t), 0, steps)
				}

				// Height and colour are separate: an unpainted texel can still stand up (in the unpainted colour),
				// and a painted one can lie flat (and still shows its colour, so recolouring without lifting works).
				var lift = Float(texel.height) / 255
				var base = unpainted
				var coverage: Float = 0
				// Gradients on top: their lifts add up; their colours show where nothing's painted.
				for g in gradients {
					let sample = g.sample(g.t(at: uv, size: canvasSize))
					lift += sample.height
					if sample.coverage > 0 {
						base += (sample.color - base) * sample.coverage
						coverage = max(coverage, sample.coverage)
					}
				}
				let gradientPaint: UInt32 = coverage > 0.5 ? 1 : 0
				let level = quantize(shaped(min(lift, 1)), steps)
				let newTarget = level > 0 ? rest + (1 - rest) * (level / steps) : rest
				let newColor = texel.color != 0 ? ColorMath.linear(packed: texel.color) : base
				// The backdrop only looks at painted colours; a gradient's count as painted.
				let newPaint = texel.color != 0 ? texel.color : (gradientPaint != 0 ? Self.pack(base) : 0)

				let wasUp = target[i] > rest + 1e-4
				let isUp = newTarget > rest + 1e-4
				if wasUp != isUp {
					if isUp { changes.risen += 1 } else { changes.fallen += 1 }
					centroid += Float(x) / Float(max(nx - 1, 1))
				}
				if newTarget != target[i] || newColor != color[i] {
					target[i] = newTarget
					color[i] = newColor
					markDirty(x, y)
					if instant {
						height[i] = newTarget
						velocity[i] = 0
					} else {
						isAnimating = true
					}
				}
				paint[i] = newPaint
			}
		}
		if changes.any {
			changes.centroidX = centroid / Float(changes.risen + changes.fallen)
		}
		return changes
	}

	/// The pins (columns or rows) whose sample texel falls in `texels`. Samples go up steadily along each axis.
	/// On a honeycomb, odd rows sit half a pitch along, so columns check both an even and an odd row.
	private func pins(sampling texels: ClosedRange<Int>, size: Int, along axis: Int) -> ClosedRange<Int>? {
		let count = axis == 0 ? nx : ny
		let rowsToCheck = axis == 0 && hex && ny > 1 ? [0, nx] : [0]
		var lo = Int.max, hi = -1
		for k in 0 ..< count {
			for offset in rowsToCheck {
				let uv = sampleUV[axis == 0 ? k + offset : k * nx]
				let t = min(size - 1, max(0, Int((axis == 0 ? uv.x : uv.y) * Float(size))))
				if texels.contains(t) {
					lo = min(lo, k)
					hi = max(hi, k)
				}
			}
		}
		return hi < 0 ? nil : lo ... hi
	}

	// MARK: Springs

	private static func pack(_ linear: SIMD3<Float>) -> UInt32 {
		RGB8(srgb: ColorMath.linearToSRGB(linear)).packed
	}

	/// Moves every pin towards its target. Returns true while anything is still moving.
	@discardableResult
	func step(dt: Float, springs: Bool, bounce: Float) -> Bool {
		let rippling = stepRipples(dt: dt)
		return stepSprings(dt: dt, springs: springs, bounce: bounce) || rippling
	}

	// MARK: Ripples

	/// Sends a wave out from `uv` (0…1 across the board), like a drop in water.
	func ripple(at uv: SIMD2<Float>) {
		ripples.append(Ripple(centre: uv * SIMD2(Float(nx), Float(ny))))
		if ripples.count > 6 { ripples.removeFirst() }
	}

	var isRippling: Bool { !ripples.isEmpty }

	/// Moves the waves on and works out every pin they're over. Returns true while any are still going.
	private func stepRipples(dt: Float) -> Bool {
		guard !ripples.isEmpty || waveRect != nil else { return false }
		let span = Float(max(nx, ny))
		let speed = span * 0.55 + 12 // pins a second
		let width = max(1.6, span * 0.035)
		let amplitude: Float = 0.22
		let life: Float = 2.6
		for k in ripples.indices { ripples[k].age += min(dt, 1.0 / 20) }
		ripples.removeAll { $0.age > life }

		// The pins under any ring this frame, plus last frame's (to flatten what a ring has left).
		var lo = SIMD2<Int>(Int.max, Int.max), hi = SIMD2<Int>(-1, -1)
		for r in ripples {
			let reach = speed * r.age + width * 3
			lo = simd_min(lo, SIMD2(max(0, Int(r.centre.x - reach)), max(0, Int(r.centre.y - reach))))
			hi = simd_max(hi, SIMD2(min(nx - 1, Int(r.centre.x + reach) + 1), min(ny - 1, Int(r.centre.y + reach) + 1)))
		}
		let previous = waveRect
		waveRect = hi.x >= 0 ? (lo, hi) : nil
		if let p = previous {
			lo = simd_min(lo, p.lo)
			hi = simd_max(hi, p.hi)
		}
		guard hi.x >= lo.x, hi.y >= lo.y else { return false }

		// Each ring: a short train of crests at radius speed·age, fading as it goes and as it spreads.
		let rings = ripples.map { r -> (SIMD2<Float>, Float, Float) in
			let fade = (1 - r.age / life) * (1 - r.age / life)
			return (r.centre, speed * r.age, amplitude * fade)
		}
		let inner = 1 / width
		for y in lo.y ... hi.y {
			for x in lo.x ... hi.x {
				let p = SIMD2(Float(x) + 0.5, Float(y) + 0.5)
				var w: Float = 0
				for (c, radius, a) in rings {
					let d = (simd_distance(p, c) - radius) * inner
					guard abs(d) < 3 else { continue }
					w += a * exp(-d * d * 0.5) * cos(d * 2.4)
				}
				let i = y * nx + x
				if w != wave[i] {
					wave[i] = w
					markDirty(x, y)
				}
			}
		}
		return !ripples.isEmpty
	}

	private func stepSprings(dt: Float, springs: Bool, bounce: Float) -> Bool {
		guard isAnimating else { return false }
		guard springs else {
			for i in height.indices where height[i] != target[i] {
				height[i] = target[i]
				velocity[i] = 0
				markDirty(i % nx, i / nx)
			}
			isAnimating = false
			return false
		}
		let stiffness: Float = 420
		let damping = 2 * mixf(1.0, 0.28, simd_clamp(bounce, 0, 1)) * sqrt(stiffness)
		let substeps = 2
		let h = min(dt, 1.0 / 30.0) / Float(substeps)
		var moving = false
		for i in height.indices {
			var x = height[i], v = velocity[i]
			let goal = target[i]
			if x == goal, v == 0 { continue }
			for _ in 0 ..< substeps {
				v += (stiffness * (goal - x) - damping * v) * h
				x += v * h
			}
			if abs(goal - x) < 0.0015, abs(v) < 0.02 {
				x = goal
				v = 0
			} else {
				moving = true
			}
			height[i] = x
			velocity[i] = v
			markDirty(i % nx, i / nx)
		}
		isAnimating = moving
		return moving
	}

	/// Snaps every pin to where it's going.
	func settle() {
		for i in height.indices {
			height[i] = target[i]
			velocity[i] = 0
		}
		isAnimating = false
		markAllDirty()
	}

	// MARK: GPU

	/// Cells changed since the last upload, as (min, max) inclusive, or nil.
	var dirtyCells: (min: SIMD2<Int>, max: SIMD2<Int>)? {
		dirtyMax.x < 0 ? nil : (dirtyMin, dirtyMax)
	}

	func makeTexture(device: MTLDevice) -> MTLTexture? {
		let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: nx, height: ny, mipmapped: false)
		d.usage = [.shaderRead]
		d.storageMode = .shared
		let texture = device.makeTexture(descriptor: d)
		texture?.label = "Pins"
		markAllDirty()
		return texture
	}

	/// Writes the changed pins into `texture` (RGB colour, A height 0–1) and clears the dirty region.
	func upload(to texture: MTLTexture) {
		guard let (lo, hi) = dirtyCells else { return }
		for y in lo.y ... hi.y {
			for x in lo.x ... hi.x {
				let i = y * nx + x
				let c = color[i]
				let o = i * 4
				staging[o] = Float16(c.x)
				staging[o + 1] = Float16(c.y)
				staging[o + 2] = Float16(c.z)
				staging[o + 3] = Float16(simd_clamp(height[i] + wave[i], 0, 1.25))
			}
		}
		let region = MTLRegionMake2D(lo.x, lo.y, hi.x - lo.x + 1, hi.y - lo.y + 1)
		staging.withUnsafeBytes { raw in
			texture.replace(region: region, mipmapLevel: 0, withBytes: raw.baseAddress! + (lo.y * nx + lo.x) * 8, bytesPerRow: nx * 8)
		}
		dirtyMin = SIMD2(Int.max, Int.max)
		dirtyMax = SIMD2(-1, -1)
	}

	private func markAllDirty() {
		dirtyMin = SIMD2(0, 0)
		dirtyMax = SIMD2(nx - 1, ny - 1)
	}

	@inline(__always)
	private func markDirty(_ x: Int, _ y: Int) {
		if x < dirtyMin.x { dirtyMin.x = x }
		if y < dirtyMin.y { dirtyMin.y = y }
		if x > dirtyMax.x { dirtyMax.x = x }
		if y > dirtyMax.y { dirtyMax.y = y }
	}
}

@inline(__always)
nonisolated func mixf(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }

// MARK: - Dither patterns

/// Per-pin thresholds for the ordered patterns, in 0..<1.
nonisolated struct OrderedThreshold {
	let pattern: DitherPattern
	let scale: Float
	let cosA: Float
	let sinA: Float

	init(pattern: DitherPattern, scale: Float, angleDegrees: Float) {
		self.pattern = pattern
		self.scale = max(0.25, scale)
		let a = angleDegrees * .pi / 180
		cosA = cos(a)
		sinA = sin(a)
	}

	private static let bayer2: [Float] = [0, 2, 3, 1]
	private static let bayer4: [Float] = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]
	private static let bayer8: [Float] = {
		var m = [Float](repeating: 0, count: 64)
		for y in 0 ..< 8 {
			for x in 0 ..< 8 {
				let b4 = bayer4[(y % 4) * 4 + (x % 4)]
				let b2 = bayer2[(y / 4) * 2 + (x / 4)]
				m[y * 8 + x] = 4 * b4 + b2
			}
		}
		return m
	}()

	func threshold(_ x: Int, _ y: Int) -> Float {
		let fx = Float(x) + 0.5, fy = Float(y) + 0.5
		let u = (cosA * fx - sinA * fy) / scale
		let v = (sinA * fx + cosA * fy) / scale
		switch pattern {
		case .bayer2: return Self.cell(Self.bayer2, 2, u, v)
		case .bayer4: return Self.cell(Self.bayer4, 4, u, v)
		case .bayer8: return Self.cell(Self.bayer8, 8, u, v)
		case .dots:
			let period: Float = 4
			let fu = u / period - floor(u / period) - 0.5
			let fv = v / period - floor(v / period) - 0.5
			return min(0.999, sqrt(fu * fu + fv * fv) * 1.414)
		case .lines:
			return (Self.wrap(floor(v), 4) + 0.5) / 4
		case .crosshatch:
			let a = (Self.wrap(floor(u), 4) + 0.5) / 4
			let b = (Self.wrap(floor(v), 4) + 0.5) / 4
			// Lines in both directions appear first, then the squares between them fill in.
			return min(a, b) * 0.6 + max(a, b) * 0.4
		case .whiteNoise:
			return Self.hash(Int(floor(u)), Int(floor(v)))
		case .blueNoise:
			let fu = floor(u), fv = floor(v)
			let t = 52.9829189 * Self.fract(0.06711056 * fu + 0.00583715 * fv)
			return Self.fract(t)
		default:
			return 0.5
		}
	}

	private static func cell(_ m: [Float], _ n: Int, _ u: Float, _ v: Float) -> Float {
		let ix = Int(wrap(floor(u), Float(n)))
		let iy = Int(wrap(floor(v), Float(n)))
		return (m[iy * n + ix] + 0.5) / Float(n * n)
	}

	private static func wrap(_ v: Float, _ n: Float) -> Float {
		let r = v.truncatingRemainder(dividingBy: n)
		return r < 0 ? r + n : r
	}

	private static func fract(_ v: Float) -> Float { v - floor(v) }

	private static func hash(_ x: Int, _ y: Int) -> Float {
		var h = UInt32(truncatingIfNeeded: x &* 374_761_393 &+ y &* 668_265_263)
		h = (h ^ (h >> 13)) &* 1_274_126_177
		h ^= h >> 16
		return Float(h & 0xFFFFFF) / Float(0x1000000)
	}
}

/// Error-diffusion kernels: (dx, dy, weight), weights already divided.
nonisolated struct DiffusionKernel {
	let taps: [(Int, Int, Float)]

	init?(pattern: DitherPattern) {
		func k(_ raw: [(Int, Int, Float)], _ div: Float) -> [(Int, Int, Float)] {
			raw.map { ($0.0, $0.1, $0.2 / div) }
		}
		switch pattern {
		case .floydSteinberg:
			taps = k([(1, 0, 7), (-1, 1, 3), (0, 1, 5), (1, 1, 1)], 16)
		case .atkinson:
			taps = k([(1, 0, 1), (2, 0, 1), (-1, 1, 1), (0, 1, 1), (1, 1, 1), (0, 2, 1)], 8)
		case .jarvisJudiceNinke:
			taps = k([(1, 0, 7), (2, 0, 5), (-2, 1, 3), (-1, 1, 5), (0, 1, 7), (1, 1, 5), (2, 1, 3),
			          (-2, 2, 1), (-1, 2, 3), (0, 2, 5), (1, 2, 3), (2, 2, 1)], 48)
		case .stucki:
			taps = k([(1, 0, 8), (2, 0, 4), (-2, 1, 2), (-1, 1, 4), (0, 1, 8), (1, 1, 4), (2, 1, 2),
			          (-2, 2, 1), (-1, 2, 2), (0, 2, 4), (1, 2, 2), (2, 2, 1)], 42)
		case .sierra:
			taps = k([(1, 0, 5), (2, 0, 3), (-2, 1, 2), (-1, 1, 4), (0, 1, 5), (1, 1, 4), (2, 1, 2),
			          (-1, 2, 2), (0, 2, 3), (1, 2, 2)], 32)
		default:
			return nil
		}
	}

	@inline(__always)
	func spread(_ error: Float, x: Int, y: Int, reverse: Bool, nx: Int, ny: Int, into errors: inout [Float]) {
		for (dx, dy, w) in taps {
			let tx = reverse ? x - dx : x + dx
			let ty = y + dy
			guard tx >= 0, tx < nx, ty < ny else { continue }
			errors[ty * nx + tx] += error * w
		}
	}
}
