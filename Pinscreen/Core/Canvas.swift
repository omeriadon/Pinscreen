import Foundation
import simd

/// What you paint on, before it becomes pins.
///
/// Each texel holds a colour and a height, separately. Every brush lifts or lowers what's there by its own
/// amount (zero just recolours) and paints, melds or erases colour. Pins then stand at the height under them,
/// rounded to the board's levels, with a fine dither where it falls in between. A colour of 0 means
/// unpainted: those cubes show the board's unpainted colour, at whatever height they're at.
nonisolated final class PaintCanvas {
	let width: Int
	let height: Int
	private(set) var color: [UInt32]
	private(set) var heights: [UInt8]

	/// Bumped on every change, so pins re-solve only when needed.
	private(set) var revision = 0

	private var snapColor: [UInt32] = []
	private var snapHeight: [UInt8] = []
	private var mask: [UInt8]
	private var strokeRect: TexelRect?
	private var pendingChange: TexelRect?
	/// The last solid dab this stroke; everything inside it is already painted.
	private var lastSolidShape: StampShape?
	private var stroking = false

	private var undoStack: [CanvasEdit] = []
	private var redoStack: [CanvasEdit] = []
	private let undoLimit = 60
	/// Undo history budget. A full-canvas edit at 512×768 is about 4 MB, so this keeps 20-odd of those
	/// or many more small strokes.
	private let undoByteBudget = 96 << 20

	var canUndo: Bool { !undoStack.isEmpty }
	var canRedo: Bool { !redoStack.isEmpty }

	init(width: Int, height: Int) {
		self.width = width
		self.height = height
		color = Array(repeating: 0, count: width * height)
		heights = Array(repeating: 0, count: width * height)
		mask = Array(repeating: 0, count: width * height)
	}

	convenience init(aspect: BoardAspect) {
		let size = aspect.canvasSize
		self.init(width: size.x, height: size.y)
	}

	func copy() -> PaintCanvas {
		let c = PaintCanvas(width: width, height: height)
		c.color = color
		c.heights = heights
		return c
	}

	// MARK: Strokes

	/// What a dab does.
	struct Brush {
		/// The paint colour, or nil to erase colour (back to unpainted).
		var color: UInt32?
		/// How far it lifts (+) or lowers (−) the cubes, as a fraction of full height. 0 leaves heights alone.
		var delta: Float = 1
		/// The board's height steps (levels − 1). Solid tips move cubes by whole steps, so they stay exactly on
		/// a level and never dither. 0 means don't snap.
		var steps = 0
		/// Feathered edge; otherwise solid.
		var soft = false
		/// A square tip lined up with the grid (always solid).
		var square = false
		/// Mix the colour into what's there instead of painting over it.
		var meld = false
		/// Sculpt only: heights change, colours stay exactly as they are.
		var keepColor = false

		static func paint(_ color: UInt32, delta: Float = 1, steps: Int = 0, soft: Bool = false, square: Bool = false,
		                  meld: Bool = false, keepColor: Bool = false) -> Brush {
			Brush(color: color, delta: delta, steps: steps, soft: soft, square: square, meld: meld, keepColor: keepColor)
		}

		static func erase(delta: Float = -1, steps: Int = 0, soft: Bool = false, square: Bool = false) -> Brush {
			Brush(color: nil, delta: delta, steps: steps, soft: soft, square: square)
		}
	}

	func beginStroke() {
		snapColor = color
		snapHeight = heights
		strokeRect = nil
		pendingChange = nil
		lastSolidShape = nil
		stroking = true
	}

	/// Paints a dab swept from `a` to `b` (canvas texels).
	/// Within one stroke, overlapping dabs never build up past the brush's own strength.
	///
	/// This runs for every touch sample, with brushes up to ~370 texels across, so it only visits texels
	/// inside the shape (worked out a row at a time) and works on raw buffers.
	func stamp(from a: SIMD2<Float>, to b: SIMD2<Float>, radius: Float, brush: Brush) {
		guard stroking else { return }
		let r = max(radius, 0.5)
		let minX = max(0, Int(floor(min(a.x, b.x) - r)))
		let maxX = min(width - 1, Int(ceil(max(a.x, b.x) + r)))
		let minY = max(0, Int(floor(min(a.y, b.y) - r)))
		let maxY = min(height - 1, Int(ceil(max(a.y, b.y) + r)))
		guard minX <= maxX, minY <= maxY else { return }

		let square = brush.square
		let soft = brush.soft && !square
		let shape = StampShape(a: a, b: b, radius: r, square: square)
		// Solid dabs in one stroke all set the same thing, so texels inside the previous dab are done:
		// each row only visits the sliver the brush newly covers. That's what keeps big brushes cheap.
		let previous = soft ? nil : lastSolidShape
		lastSolidShape = soft ? nil : shape
		let rule = DabRule(brush)
		// Plain floats: SIMD maths isn't inlined in unoptimised Debug builds, and this loop is hot.
		let ax = a.x, ay = a.y, abx = b.x - a.x, aby = b.y - a.y
		let len2 = max(abx * abx + aby * aby, 1e-6)
		let r2 = r * r, invR2 = 1 / (r * r)
		let w = width

		// Raw pointers rather than buffer pointers: their subscripts are inlined even in unoptimised Debug builds.
		color.withUnsafeMutableBufferPointer { colorBuffer in
		heights.withUnsafeMutableBufferPointer { heightBuffer in
		mask.withUnsafeMutableBufferPointer { maskBuffer in
		snapColor.withUnsafeBufferPointer { snapColorBuffer in
		snapHeight.withUnsafeBufferPointer { snapHeightBuffer in
			let color = colorBuffer.baseAddress!, heights = heightBuffer.baseAddress!, mask = maskBuffer.baseAddress!
			let snapColor = snapColorBuffer.baseAddress!, snapHeight = snapHeightBuffer.baseAddress!

			@inline(__always) func put(_ i: Int, _ a8: UInt8) {
				mask[i] = a8
				let out = rule.apply(color: snapColor[i], height: snapHeight[i], alpha: a8)
				color[i] = out.color
				heights[i] = out.height
			}

			var y = minY
			while y <= maxY {
				defer { y += 1 }
				let py = Float(y) + 0.5
				guard let span = shape.span(row: py) else { continue }
				let (x0, x1) = Self.texels(inside: span, clampedTo: minX, maxX)
				guard x0 <= x1 else { continue }
				let row = y * w

				if soft {
					let dy = py - ay
					var x = x0
					while x <= x1 {
						let i = row + x
						let px = Float(x) + 0.5 - ax
						let t = min(max((px * abx + dy * aby) / len2, 0), 1)
						let ex = px - abx * t, ey = dy - aby * t
						let d2 = ex * ex + ey * ey
						if d2 < r2 {
							let f = 1 - d2 * invR2
							let a8 = UInt8(min(255, (f * f * 255).rounded()))
							if a8 > mask[i] { put(i, a8) }
						}
						x += 1
					}
					continue
				}

				// Solid: skip the part of the row the previous dab already painted.
				var skip0 = 1, skip1 = 0
				if let previous, let prior = previous.span(row: py) {
					(skip0, skip1) = Self.texels(inside: prior, clampedTo: 0, w - 1)
				}
				var x = x0
				while x <= x1 {
					if x >= skip0, x <= skip1 {
						x = skip1 + 1
						continue
					}
					let i = row + x
					if mask[i] != 255 { put(i, 255) }
					x += 1
				}
			}
		}}}}}

		let rect = TexelRect(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
		grow(rect)
		pendingChange = pendingChange.map { $0.union(rect) } ?? rect
		revision &+= 1
	}

	/// What one brush does to one texel, worked out once per dab.
	struct DabRule {
		let paint: UInt32
		let erasing: Bool
		let meld: Bool
		let keepColor: Bool
		let soft: Bool
		/// Soft tips: the lift in height units (−255…255).
		let delta: Float
		/// Solid tips: whole steps to move, and the step count (0 = move by `delta` unsnapped).
		let stepDelta: Int
		let steps: Int

		init(_ b: Brush) {
			paint = b.color ?? 0
			erasing = b.color == nil
			meld = b.meld && !erasing
			keepColor = b.keepColor
			soft = b.soft && !b.square
			let d = simd_clamp(b.delta, -1, 1)
			delta = d * 255
			steps = b.steps
			stepDelta = b.steps > 0 ? Int((d * Float(b.steps)).rounded()) : 0
		}

		/// One texel under one dab, from how it was when the stroke began. `alpha` is the dab's coverage there
		/// (255 for solid tips).
		@inline(__always)
		func apply(color c0: UInt32, height h0: UInt8, alpha a8: UInt8) -> (color: UInt32, height: UInt8) {
			let a = Float(a8) / 255
			let h: UInt8
			if soft {
				h = UInt8(min(255, max(0, (Float(h0) + a * delta).rounded())))
			} else if steps > 0 {
				if stepDelta == 0 {
					h = h0
				} else {
					// Whole steps from the nearest level, so solid paint lands exactly on one.
					let level = min(steps, max(0, Int((Float(h0) * Float(steps) / 255).rounded()) + stepDelta))
					h = UInt8((Float(level) * 255 / Float(steps)).rounded())
				}
			} else {
				h = UInt8(min(255, max(0, (Float(h0) + delta).rounded())))
			}

			let c: UInt32
			if keepColor {
				c = c0
			} else if erasing {
				c = soft && a8 < 128 ? c0 : 0
			} else if meld, c0 != 0 {
				c = Self.mix(c0, paint, 0.5 * a)
			} else if soft {
				// The colour changes where the brush dominates: under most of the dab, or anywhere bare.
				c = a8 >= 128 || h0 == 0 || c0 == 0 ? paint : c0
			} else {
				c = paint
			}
			return (c, h)
		}

		/// Two packed sRGB colours mixed in linear light.
		static func mix(_ a: UInt32, _ b: UInt32, _ t: Float) -> UInt32 {
			let la = ColorMath.linear(packed: a), lb = ColorMath.linear(packed: b)
			let m = ColorMath.linearToSRGB(la + (lb - la) * t)
			func byte(_ v: Float) -> UInt32 { UInt32(min(255, max(0, (v * 255).rounded()))) }
			return 0xFF00_0000 | byte(m.z) << 16 | byte(m.y) << 8 | byte(m.x)
		}
	}

	/// Texel columns whose centres are strictly inside a span.
	@inline(__always)
	private static func texels(inside span: (lo: Float, hi: Float), clampedTo lo: Int, _ hi: Int) -> (Int, Int) {
		(max(lo, Int(floor(span.lo - 0.5)) + 1), min(hi, Int(ceil(span.hi - 0.5)) - 1))
	}

	/// The area changed since the last call, so pins only re-solve where the paint moved.
	func takeChange() -> TexelRect? {
		defer { pendingChange = nil }
		return pendingChange
	}

	/// Fills the whole canvas with `color`, its height ramping from full at `a` to nothing at `b`.
	func gradient(from a: SIMD2<Float>, to b: SIMD2<Float>, radial: Bool, color paint: UInt32) {
		guard stroking else { return }
		let ab = b - a
		let len2 = max(simd_length_squared(ab), 1)
		let len = sqrt(len2)
		for y in 0 ..< height {
			for x in 0 ..< width {
				let p = SIMD2(Float(x) + 0.5, Float(y) + 0.5)
				let s: Float = radial ? simd_length(p - a) / len : simd_dot(p - a, ab) / len2
				let h = UInt8(((1 - simd_clamp(s, 0, 1)) * 255).rounded())
				let i = y * width + x
				color[i] = h == 0 ? 0 : paint
				heights[i] = h
			}
		}
		strokeRect = TexelRect(minX: 0, minY: 0, maxX: width - 1, maxY: height - 1)
		revision &+= 1
	}

	/// Drops a stamp shape centred on `c` (texels), `radius` texels out to its edge. It lifts by its profile
	/// times the brush's lift, like a soft dab, and colours by the brush. Within a stroke, call
	/// `revertStroke()` first to move it rather than add another.
	func place(_ kind: StampKind, at c: SIMD2<Float>, radius: Float, brush: Brush) {
		guard stroking else { return }
		let r = max(radius, 1)
		let minX = max(0, Int(floor(c.x - r))), maxX = min(width - 1, Int(ceil(c.x + r)))
		let minY = max(0, Int(floor(c.y - r))), maxY = min(height - 1, Int(ceil(c.y + r)))
		guard minX <= maxX, minY <= maxY else { return }
		var soft = brush
		soft.soft = true
		soft.square = false
		soft.steps = 0
		let rule = DabRule(soft)
		for y in minY ... maxY {
			let dy = (Float(y) + 0.5 - c.y) / r
			for x in minX ... maxX {
				let dx = (Float(x) + 0.5 - c.x) / r
				let p = kind.profile(dx, dy)
				guard p > 0.002 else { continue }
				let i = y * width + x
				let a8 = UInt8(min(255, (p * 255).rounded()))
				guard a8 > mask[i] else { continue }
				mask[i] = a8
				let out = rule.apply(color: snapColor[i], height: snapHeight[i], alpha: a8)
				color[i] = out.color
				heights[i] = out.height
			}
		}
		let rect = TexelRect(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
		grow(rect)
		pendingChange = pendingChange.map { $0.union(rect) } ?? rect
		revision &+= 1
	}

	/// Puts back everything this stroke has changed so far, but keeps the stroke going (a stamp being dragged).
	func revertStroke() {
		guard stroking, let rect = strokeRect else { return }
		restore(rect, from: crop(rect, snapColor, snapHeight))
		clearMask(rect)
		pendingChange = pendingChange.map { $0.union(rect) } ?? rect
		strokeRect = nil
		lastSolidShape = nil
		revision &+= 1
	}

	/// Sets texels from a function of their centre (u, v in 0…1, v down): a colour (0 = unpainted) and a
	/// height (0…1), or nil to leave one alone. How the gallery's artworks are painted. Needs a stroke.
	func fill(_ f: (_ u: Float, _ v: Float) -> (color: UInt32, height: Float)?) {
		guard stroking else { return }
		let fw = Float(width), fh = Float(height)
		for y in 0 ..< height {
			let v = (Float(y) + 0.5) / fh
			for x in 0 ..< width {
				guard let t = f((Float(x) + 0.5) / fw, v) else { continue }
				let i = y * width + x
				color[i] = t.color
				heights[i] = UInt8((simd_clamp(t.height, 0, 1) * 255).rounded())
			}
		}
		strokeRect = TexelRect(minX: 0, minY: 0, maxX: width - 1, maxY: height - 1)
		revision &+= 1
	}

	/// Forgets undo and redo (a gallery piece starts with nothing to undo).
	func clearHistory() {
		undoStack.removeAll()
		redoStack.removeAll()
	}

	/// Wipes everything, as one undoable edit.
	/// Returns whether it made an edit (and so an undo step).
	@discardableResult
	func clear() -> Bool {
		beginStroke()
		for i in color.indices {
			color[i] = 0
			heights[i] = 0
		}
		strokeRect = TexelRect(minX: 0, minY: 0, maxX: width - 1, maxY: height - 1)
		revision &+= 1
		return endStroke()
	}

	@discardableResult
	func endStroke() -> Bool {
		guard stroking else { return false }
		stroking = false
		lastSolidShape = nil
		guard let rect = strokeRect else { return false }
		let edit = CanvasEdit(
			rect: rect,
			before: crop(rect, snapColor, snapHeight),
			after: crop(rect, color, heights)
		)
		undoStack.append(edit)
		redoStack.removeAll()
		var bytes = undoStack.reduce(0) { $0 + $1.byteCount }
		while undoStack.count > 1, undoStack.count > undoLimit || bytes > undoByteBudget {
			bytes -= undoStack.removeFirst().byteCount
		}
		clearMask(rect)
		strokeRect = nil
		return true
	}

	/// Throws away the stroke in progress, e.g. when a second finger lands to orbit.
	func cancelStroke() {
		guard stroking else { return }
		stroking = false
		lastSolidShape = nil
		if let rect = strokeRect {
			restore(rect, from: crop(rect, snapColor, snapHeight))
			clearMask(rect)
			revision &+= 1
		}
		strokeRect = nil
	}

	@discardableResult
	func undo() -> Bool {
		guard !stroking, let edit = undoStack.popLast() else { return false }
		restore(edit.rect, from: edit.before)
		redoStack.append(edit)
		revision &+= 1
		return true
	}

	@discardableResult
	func redo() -> Bool {
		guard !stroking, let edit = redoStack.popLast() else { return false }
		restore(edit.rect, from: edit.after)
		undoStack.append(edit)
		revision &+= 1
		return true
	}

	// MARK: Reading

	/// The texel nearest a point in 0…1 canvas space.
	@inline(__always)
	func texelIndex(u: Float, v: Float) -> Int {
		let x = min(width - 1, max(0, Int(u * Float(width))))
		let y = min(height - 1, max(0, Int(v * Float(height))))
		return y * width + x
	}

	@inline(__always)
	func texel(_ i: Int) -> (color: UInt32, height: UInt8) {
		(color[i], heights[i])
	}

	var isBlank: Bool {
		!heights.contains { $0 != 0 }
	}

	// MARK: Storage

	/// Colour + height planes.
	private static let magic: UInt32 = 0x324E_5350 // "PSN2"
	/// The old format: two colours and a mix per texel, with height implied by the mix.
	private static let magicV1: UInt32 = 0x314E_5350 // "PSN1"

	/// Compact binary form for UserDefaults: a tiny header, the planes, then LZFSE.
	func encoded() -> Data {
		var data = Data(capacity: 12 + width * height * 5)
		func put(_ v: UInt32) {
			withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) }
		}
		put(Self.magic)
		put(UInt32(width))
		put(UInt32(height))
		color.withUnsafeBytes { data.append(contentsOf: $0) }
		heights.withUnsafeBytes { data.append(contentsOf: $0) }
		return (try? (data as NSData).compressed(using: .lzfse) as Data) ?? data
	}

	static func decode(_ blob: Data) -> PaintCanvas? {
		guard let raw = try? (blob as NSData).decompressed(using: .lzfse) as Data else { return nil }
		guard raw.count >= 12 else { return nil }
		func get(_ offset: Int) -> UInt32 {
			raw.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
		}
		let version = get(0)
		guard version == magic || version == magicV1 else { return nil }
		let w = Int(get(4)), h = Int(get(8))
		let n = w * h
		guard w > 0, h > 0, raw.count == 12 + n * (version == magic ? 5 : 9) else { return nil }
		let canvas = PaintCanvas(width: w, height: h)
		raw.withUnsafeBytes { buffer in
			let base = buffer.baseAddress! + 12
			if version == magic {
				canvas.color.withUnsafeMutableBytes { $0.copyMemory(from: UnsafeRawBufferPointer(start: base, count: n * 4)) }
				canvas.heights.withUnsafeMutableBytes { $0.copyMemory(from: UnsafeRawBufferPointer(start: base + n * 4, count: n)) }
				return
			}
			// PSN1: "top over under, mix of top". Its pins stood at the painted share's height, picking
			// whichever colour had more when both were paint; keep exactly that.
			let tops = base.bindMemory(to: UInt32.self, capacity: n)
			let unders = (base + n * 4).bindMemory(to: UInt32.self, capacity: n)
			let mixes = (base + n * 8).bindMemory(to: UInt8.self, capacity: n)
			for i in 0 ..< n {
				let t = UInt32(littleEndian: tops[i]), u = UInt32(littleEndian: unders[i]), m = mixes[i]
				let topPainted = t >> 24 != 0, underPainted = u >> 24 != 0
				if topPainted, underPainted {
					canvas.color[i] = t == u || m >= 128 ? t : u
					canvas.heights[i] = 255
				} else if topPainted {
					canvas.color[i] = m == 0 ? 0 : t
					canvas.heights[i] = m
				} else if underPainted {
					canvas.color[i] = m == 255 ? 0 : u
					canvas.heights[i] = 255 - m
				}
			}
		}
		return canvas
	}

	// MARK: Private

	private func grow(_ r: TexelRect) {
		strokeRect = strokeRect.map { $0.union(r) } ?? r
	}

	private func clearMask(_ r: TexelRect) {
		for y in r.minY ... r.maxY {
			let row = y * width
			for x in r.minX ... r.maxX { mask[row + x] = 0 }
		}
	}

	private func crop(_ r: TexelRect, _ c: [UInt32], _ h: [UInt8]) -> CanvasEdit.Planes {
		var cc: [UInt32] = [], ch: [UInt8] = []
		let n = r.width * r.height
		cc.reserveCapacity(n); ch.reserveCapacity(n)
		for y in r.minY ... r.maxY {
			let start = y * width + r.minX
			let end = start + r.width
			cc.append(contentsOf: c[start ..< end])
			ch.append(contentsOf: h[start ..< end])
		}
		return CanvasEdit.Planes(color: cc, height: ch)
	}

	private func restore(_ r: TexelRect, from p: CanvasEdit.Planes) {
		var k = 0
		for y in r.minY ... r.maxY {
			let row = y * width
			for x in r.minX ... r.maxX {
				color[row + x] = p.color[k]
				heights[row + x] = p.height[k]
				k += 1
			}
		}
	}
}

/// A brush dab swept along a segment: a capsule, or for square tips a square swept along it.
/// Both are convex, so each row crosses them in one span.
nonisolated struct StampShape {
	private let ax: Float, ay: Float, bx: Float, by: Float
	private let r: Float
	private let square: Bool
	/// The capsule's straight sides, as a quad (empty for a dot).
	private let band: [SIMD2<Float>]

	init(a: SIMD2<Float>, b: SIMD2<Float>, radius r: Float, square: Bool) {
		ax = a.x; ay = a.y; bx = b.x; by = b.y
		self.r = r
		self.square = square
		let d = b - a
		let len = simd_length(d)
		if !square, len > 1e-4 {
			let n = SIMD2(-d.y, d.x) / len * r
			band = [a + n, b + n, b - n, a - n]
		} else {
			band = []
		}
	}

	/// Where the row at height `y` enters and leaves the shape.
	@inline(__always)
	func span(row y: Float) -> (lo: Float, hi: Float)? {
		if square {
			// The tip's centre runs along the segment; it covers this row while its centre is within r of it.
			// x is linear along the segment, so the ends of that stretch are the extremes.
			let dy = by - ay
			var t0: Float = 0, t1: Float = 1
			if abs(dy) < 1e-6 {
				guard abs(y - ay) < r else { return nil }
			} else {
				let ta = (y - r - ay) / dy, tb = (y + r - ay) / dy
				t0 = max(0, min(ta, tb))
				t1 = min(1, max(ta, tb))
				guard t0 < t1 || (t0 == t1 && abs(y - (ay + dy * t0)) < r) else { return nil }
			}
			let x0 = ax + (bx - ax) * t0, x1 = ax + (bx - ax) * t1
			return (min(x0, x1) - r, max(x0, x1) + r)
		}

		var lo = Float.infinity, hi = -Float.infinity
		// The end circles.
		let da = y - ay, db = y - by
		if abs(da) < r {
			let h = (r * r - da * da).squareRoot()
			lo = min(lo, ax - h)
			hi = max(hi, ax + h)
		}
		if abs(db) < r {
			let h = (r * r - db * db).squareRoot()
			lo = min(lo, bx - h)
			hi = max(hi, bx + h)
		}
		// The band between them: where the row crosses its four edges.
		if band.count == 4 {
			var k = 0
			while k < 4 {
				let p = band[k], q = band[(k + 1) & 3]
				if (p.y - y) * (q.y - y) <= 0, p.y != q.y {
					let x = p.x + (y - p.y) / (q.y - p.y) * (q.x - p.x)
					lo = min(lo, x)
					hi = max(hi, x)
				}
				k += 1
			}
		}
		return lo < hi ? (lo, hi) : nil
	}
}

nonisolated struct TexelRect: Equatable, Sendable {
	var minX: Int, minY: Int, maxX: Int, maxY: Int

	var width: Int { maxX - minX + 1 }
	var height: Int { maxY - minY + 1 }

	func union(_ o: TexelRect) -> TexelRect {
		TexelRect(minX: min(minX, o.minX), minY: min(minY, o.minY), maxX: max(maxX, o.maxX), maxY: max(maxY, o.maxY))
	}
}

/// One undo step: only the rectangle a stroke touched, before and after.
nonisolated struct CanvasEdit {
	struct Planes {
		var color: [UInt32]
		var height: [UInt8]
	}

	let rect: TexelRect
	let before: Planes
	let after: Planes

	var byteCount: Int { (before.color.count + after.color.count) * 5 }
}

// MARK: - Stamps

/// Shapes the stamp tool drops onto the board. Each is a height profile over its footprint, 0…1.
nonisolated enum StampKind: String, CaseIterable, Identifiable, Codable, Sendable {
	case dome, pyramid, cone, crater, ring, star, cube, smiley

	var id: String { rawValue }

	var title: String {
		switch self {
		case .dome: "Dome"
		case .pyramid: "Pyramid"
		case .cone: "Cone"
		case .crater: "Crater"
		case .ring: "Ring"
		case .star: "Star"
		case .cube: "Cube"
		case .smiley: "Smiley"
		}
	}

	var symbol: String {
		switch self {
		case .dome: "circle.bottomhalf.filled"
		case .pyramid: "pyramid"
		case .cone: "cone"
		case .crater: "circle.circle"
		case .ring: "circle"
		case .star: "star.fill"
		case .cube: "cube.fill"
		case .smiley: "face.smiling"
		}
	}

	/// Height at (x, y), in units of the stamp's radius from its centre; 0 outside.
	func profile(_ x: Float, _ y: Float) -> Float {
		let r = (x * x + y * y).squareRoot()
		switch self {
		case .dome:
			return r < 1 ? (1 - r * r).squareRoot() : 0
		case .pyramid:
			let m = max(abs(x), abs(y))
			return m < 1 ? 1 - m : 0
		case .cone:
			return r < 1 ? 1 - r : 0
		case .crater:
			guard r < 1 else { return 0 }
			let rim = exp(-pow((r - 0.72) / 0.15, 2))
			return max(rim, r < 0.72 ? 0.18 + 0.2 * r : 0) * min(1, (1 - r) * 8)
		case .ring:
			guard r < 1 else { return 0 }
			let v = exp(-pow((r - 0.72) / 0.13, 2))
			return v > 0.03 ? v : 0
		case .star:
			// Five points, top one up; height falls from the middle to the outline.
			let angle = atan2(x, -y)
			let k = abs(cos(angle * 2.5))
			let reach = 0.45 + 0.55 * pow(k, 6)
			return r < reach ? 1 - r / reach : 0
		case .cube:
			// A flat-topped block with sheer sides.
			let m = max(abs(x), abs(y))
			return min(1, max(0, (0.8 - m) * 30))
		case .smiley:
			// A raised face with sunken eyes and grin, and a little nose sticking out. The sunken bits keep
			// a sliver of lift so they still take the colour.
			guard r < 1 else { return 0 }
			let face: Float = 0.55
			let sunk: Float = 0.06
			let nose = 0.12 - ((x * x + (y - 0.02) * (y - 0.02)).squareRoot())
			if nose > 0 { return 0.75 + 2 * nose }
			for ex: Float in [-0.34, 0.34] where ((x - ex) * (x - ex) + (y + 0.3) * (y + 0.3)).squareRoot() < 0.14 {
				return sunk
			}
			// The grin: a band along the lower part of a circle round the middle.
			let fromMouth = ((x * x + (y + 0.05) * (y + 0.05)).squareRoot())
			if y > 0.2, abs(fromMouth - 0.55) < 0.085 { return sunk }
			return face * min(1, (1 - r) * 12)
		}
	}
}
