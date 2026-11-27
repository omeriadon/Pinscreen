import CoreGraphics
import Foundation
import simd

/// Brush and canvas checks, on the Mac: the span-filled brushes against plain per-texel maths, solid strokes
/// against the union of their dabs, solving only changed pins against a full solve, undo/redo/cancel, that
/// boards saved in the old format still give the same pins, and timing for big strokes.
/// Usage: Checks/run-stroke-check.sh [-O|-Onone] [fixtures directory]
@main
struct StrokeCheck {
	static var failures = 0

	static func check(_ ok: Bool, _ message: String) {
		if !ok { failures += 1 }
		print("\(message) \(ok ? "OK" : "FAIL")")
	}

	static func main() {
		let paint: UInt32 = 0xFF_FF3B30

		// 1. Single dabs on a blank canvas: every texel centre strictly inside the reference shape gets the
		// brush's effect, nothing else does.
		for (name, square, soft) in [("round", false, false), ("square", true, false), ("soft", false, true)] {
			var worst = 0
			for trial in 0 ..< 200 {
				var rng = SplitMix(seed: UInt64(trial + 1))
				let c = PaintCanvas(width: 256, height: 192)
				let a = SIMD2(rng.float(0, 256), rng.float(0, 192))
				let b = trial % 5 == 0 ? a : a + SIMD2(rng.float(-90, 90), rng.float(-90, 90))
				let r = rng.float(0.5, 60)
				let level = rng.float(0.2, 1)
				let level8 = UInt8((level * 255).rounded())
				let brush = PaintCanvas.Brush.paint(paint, delta: level, soft: soft, square: square)
				let rule = PaintCanvas.DabRule(brush)
				c.beginStroke()
				c.stamp(from: a, to: b, radius: r, brush: brush)
				for y in 0 ..< c.height {
					for x in 0 ..< c.width {
						let p = SIMD2(Float(x) + 0.5, Float(y) + 0.5)
						let d = reference(p, a, b, square: square) / max(r, 0.5)
						var expected: UInt8 = 0
						if d < 1 {
							if soft {
								let f = 1 - d * d
								let a8 = UInt8(min(255, (f * f * 255).rounded()))
								expected = rule.apply(color: 0, height: 0, alpha: a8).height
							} else {
								expected = level8
							}
						}
						let t = c.texel(y * c.width + x)
						let got: UInt8 = t.color == paint ? t.height : 0
						// Texels a hair from the edge can go either way with float rounding.
						if got != expected, abs(d - 1) > 1e-3 {
							worst = max(worst, abs(Int(got) - Int(expected)))
						}
					}
				}
			}
			check(worst <= 1, "\(name) tip vs reference: worst difference \(worst)")
		}

		// 2. Solid strokes (which skip what the previous dab painted) paint exactly the union of their dabs.
		for square in [false, true] {
			var wrong = 0
			for trial in 0 ..< 60 {
				var rng = SplitMix(seed: UInt64(1000 + trial))
				let c = PaintCanvas(width: 300, height: 220)
				var dabs: [(SIMD2<Float>, SIMD2<Float>, Float)] = []
				var p = SIMD2(rng.float(0, 300), rng.float(0, 220))
				c.beginStroke()
				for _ in 0 ..< 14 {
					let q = p + SIMD2(rng.float(-30, 30), rng.float(-30, 30))
					let r = rng.float(0.5, 50)
					c.stamp(from: p, to: q, radius: r, brush: .paint(paint, square: square))
					dabs.append((p, q, r))
					p = q
				}
				for y in 0 ..< c.height {
					for x in 0 ..< c.width {
						let pt = SIMD2(Float(x) + 0.5, Float(y) + 0.5)
						let ds = dabs.map { reference(pt, $0.0, $0.1, square: square) / max($0.2, 0.5) }
						if ds.contains(where: { abs($0 - 1) < 1e-3 }) { continue }
						let expected = ds.contains { $0 < 1 }
						let t = c.texel(y * c.width + x)
						if (t.color == paint && t.height == 255) != expected { wrong += 1 }
					}
				}
			}
			check(wrong == 0, "\(square ? "square" : "round") multi-dab strokes vs reference: \(wrong) texels wrong")
		}

		// 2b. Brushes lift and lower relative to what's there.
		do {
			let c = PaintCanvas(width: 64, height: 64)
			func dab(_ b: PaintCanvas.Brush) {
				c.beginStroke()
				c.stamp(from: SIMD2(32, 32), to: SIMD2(32, 32), radius: 6, brush: b)
				c.endStroke()
			}
			let mid = 32 * 64 + 32
			dab(.paint(paint, delta: 0.5, steps: 4))
			check(c.texel(mid) == (paint, 128), "solid +2 of 4 levels from flat: level 2 \(c.texel(mid))")
			dab(.paint(paint, delta: 0.5, steps: 4))
			check(c.texel(mid).height == 255, "and again: level 4 (top)")
			dab(.paint(paint, delta: 0.5, steps: 4))
			check(c.texel(mid).height == 255, "and again: stays at the top")
			dab(.paint(0xFF_00FF00, delta: 0, steps: 4))
			check(c.texel(mid) == (0xFF_00FF00, 255), "zero lift recolours without changing height")
			dab(.erase(delta: -0.25, steps: 4))
			check(c.texel(mid) == (0, 191), "eraser −1 level: unpainted, level 3 \(c.texel(mid))")
			dab(.erase(delta: 0, steps: 4))
			check(c.texel(mid).height == 191, "zero-lift eraser leaves height alone")
			dab(.paint(0xFF_0000FF, delta: 0, steps: 4))
			dab(.paint(0xFF_FF0000, delta: 0, steps: 4, meld: true))
			let m = c.texel(mid).color
			check(m & 0xFF > 0x80 && (m >> 16) & 0xFF > 0x80 && (m >> 8) & 0xFF == 0, "meld mixes red into blue: \(String(m, radix: 16))")
			// A zero-lift brush on a flat, fresh board still shows: flat cubes show their paint.
			do {
				var fs = PinscreenSettings()
				fs.pinsAcross = 16
				let fc = PaintCanvas(aspect: .square)
				let ff = PinField(geometry: BoardGeometry(aspect: .square, settings: fs))
				ff.solve(canvas: fc, settings: fs, instant: true)
				let before = ff.color[8 * 16 + 8]
				fc.beginStroke()
				fc.stamp(from: SIMD2(256, 256), to: SIMD2(256, 256), radius: 40, brush: .paint(0xFF_00FF00, delta: 0, steps: 4))
				fc.endStroke()
				ff.solve(canvas: fc, settings: fs, instant: true)
				check(ff.target[8 * 16 + 8] == 0 && ff.color[8 * 16 + 8] != before, "zero-lift paint on a flat board: cube stays flat, shows the colour")
			}
			// Soft tips add their coverage times the lift; the centre gets the full lift.
			let s = PaintCanvas(width: 64, height: 64)
			s.beginStroke()
			s.stamp(from: SIMD2(32, 32), to: SIMD2(32, 32), radius: 20, brush: .paint(paint, delta: 0.4, soft: true))
			s.endStroke()
			let h1 = s.texel(mid).height
			s.beginStroke()
			s.stamp(from: SIMD2(32, 32), to: SIMD2(32, 32), radius: 20, brush: .paint(paint, delta: -0.2, soft: true))
			s.endStroke()
			let h2 = s.texel(mid).height
			check(abs(Int(h1) - 102) <= 1 && abs(Int(h2) - 51) <= 1, "soft lift +40% then −20%: \(h1), \(h2)")
		}

		// 3. Solving only the changed pins gives the same board as solving them all; undo, redo and cancel
		// restore both planes exactly.
		var settings = PinscreenSettings()
		settings.pinsAcross = 57
		settings.levels = 5
		let geometry = BoardGeometry(aspect: .portrait, settings: settings)
		let canvas = PaintCanvas(aspect: .portrait)
		let partial = PinField(geometry: geometry)
		partial.solve(canvas: canvas, settings: settings, instant: true)
		var rng = SplitMix(seed: 42)
		var history: [Data] = [canvas.encoded()]
		for stroke in 0 ..< 40 {
			canvas.beginStroke()
			var p = SIMD2(rng.float(0, 512), rng.float(0, 768))
			let brush: PaintCanvas.Brush = stroke % 4 == 3
				? .erase(delta: rng.float(-1, 0.2), steps: stroke % 8 == 3 ? 0 : 4, soft: stroke % 8 == 3)
				: .paint(0xFF_000000 | UInt32(stroke * 2_654_435 & 0xFFFFFF), delta: rng.float(-0.5, 1), steps: stroke % 3 == 0 ? 0 : 4,
				         soft: stroke % 3 == 0, square: stroke % 3 == 1, meld: stroke % 5 == 2)
			for _ in 0 ..< 12 {
				let q = p + SIMD2(rng.float(-40, 40), rng.float(-40, 40))
				canvas.stamp(from: p, to: q, radius: rng.float(2, 90), brush: brush)
				p = q
				partial.solve(canvas: canvas, settings: settings, instant: true, region: canvas.takeChange())
			}
			canvas.endStroke()
			history.append(canvas.encoded())
		}
		let full = PinField(geometry: geometry)
		full.solve(canvas: canvas, settings: settings, instant: true)
		let between = full.target.filter { $0 > 0 && $0 < 1 }.count
		check(partial.target == full.target && partial.color == full.color,
		      "region solve vs full solve: identical (\(between) pins at in-between heights)")

		canvas.beginStroke()
		canvas.stamp(from: SIMD2(100, 100), to: SIMD2(400, 600), radius: 120, brush: .paint(paint, soft: true))
		canvas.cancelStroke()
		check(canvas.encoded() == history.last!, "cancelled stroke leaves the canvas as it was:")
		var undoOK = true
		for k in stride(from: history.count - 2, through: 0, by: -1) {
			canvas.undo()
			if canvas.encoded() != history[k] { undoOK = false }
		}
		var redoOK = true
		for k in 1 ..< history.count {
			canvas.redo()
			if canvas.encoded() != history[k] { redoOK = false }
		}
		check(undoOK && redoOK, "undo all and redo all match every step:")

		// 4. Boards saved in the old format (two colours and a mix) decode to the same pins.
		let fixtures = CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath: $0) }
		if let fixtures, let blob = try? Data(contentsOf: fixtures.appendingPathComponent("hard.psn")),
		   let old = PaintCanvas.decode(blob) {
			for levels in [2, 5] {
				var s = PinscreenSettings()
				s.levels = levels
				s.pinsAcross = 57
				s.unpaintedColor = RGB8(hex: 0xC8CACF) // the default when the fixtures were made
				let f = PinField(geometry: BoardGeometry(aspect: .portrait, settings: s))
				f.solve(canvas: old, settings: s, instant: true)
				let text = (try? String(contentsOf: fixtures.appendingPathComponent("hard-\(levels).txt"), encoding: .utf8)) ?? ""
				let lines = text.split(separator: "\n")
				let target = lines.first.map { $0.split(separator: ",").compactMap { Float(String($0)) } } ?? []
				let colours = lines.dropFirst().first.map {
					$0.split(separator: ";").map { $0.split(separator: ",").compactMap { Float(String($0)) } }.map { SIMD3($0[0], $0[1], $0[2]) }
				} ?? []
				// Same heights everywhere, and the same colour on every raised cube. (Flat cubes that were painted
				// now show their paint rather than the unpainted colour.)
				let raised = f.target.indices.filter { f.target[$0] > 1e-4 }
				let sameColours = colours.count == f.color.count && raised.allSatisfy { colours[$0] == f.color[$0] }
				let recoloured = f.target.indices.filter { colours.count == f.color.count && colours[$0] != f.color[$0] }.count
				check(target == f.target && sameColours,
				      "old-format board, \(levels) levels: same heights, same colours on raised cubes (\(recoloured) flat cubes now show paint)")
			}
			if let demo = try? Data(contentsOf: fixtures.appendingPathComponent("demo.psn")) {
				check(PaintCanvas.decode(demo) != nil, "old-format demo board decodes:")
			}
		} else {
			print("(no old-format fixtures given; skipped)")
		}

		// 5. Timing: a fast, full-size scribble, one touch event at a time like the app.
		for across in [40, 500] {
		for (name, square, soft) in [("round", false, false), ("square", true, false), ("soft", false, true)] {
			let c = PaintCanvas(aspect: .portrait)
			var s = PinscreenSettings()
			s.pinsAcross = across
			let g = BoardGeometry(aspect: .portrait, settings: s)
			let f = PinField(geometry: g)
			f.solve(canvas: c, settings: s, instant: true)
			// The biggest tip, as EditorModel sizes it.
			let biggest = max(14, Float(across) * 0.18)
			let r = 0.55 + biggest
			let radius: Float = (soft ? r * 1.4 + 1 : r) * 512 / Float(across)
			var times: [Double] = []
			c.beginStroke()
			var last = SIMD2<Float>(60, 60)
			for event in 0 ..< 120 {
				let start = DispatchTime.now().uptimeNanoseconds
				for k in 1 ... 2 { // two coalesced samples per event
					let t = Float(event * 2 + k) / 240
					let q = SIMD2(256 + 200 * cos(t * 9), 384 + 300 * sin(t * 5))
					c.stamp(from: last, to: q, radius: radius, brush: .paint(0xFF_0A84FF, delta: 0.8, steps: soft ? 0 : 4, soft: soft, square: square, meld: true))
					last = q
				}
				f.solve(canvas: c, settings: s, region: c.takeChange())
				times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
			}
			c.endStroke()
			times.sort()
			print(String(format: "biggest %@ tip, %d across: median %.2f ms, p90 %.2f ms per touch event", name, across, times[60], times[108]))
		}
		}

		// 6. Whole-board work on the biggest board: a full solve (settings changes, undo, opening) and the
		// backdrop palette refresh.
		do {
			var s = PinscreenSettings()
			s.pinsAcross = 500
			let c = PaintCanvas(aspect: .landscape)
			c.beginStroke()
			c.gradient(from: SIMD2(0, 512), to: SIMD2(0, 0), radial: false, color: 0xFF_1F5AFF)
			c.endStroke()
			let g = BoardGeometry(aspect: .landscape, settings: s)
			var t0 = DispatchTime.now().uptimeNanoseconds
			let f = PinField(geometry: g)
			f.solve(canvas: c, settings: s, instant: true)
			let solveMs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
			t0 = DispatchTime.now().uptimeNanoseconds
			_ = BackdropPalette.make(field: f, tone: .dark, strength: 2)
			let paletteMs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
			print(String(format: "%d × %d cubes: new field + full solve %.1f ms, backdrop palette %.1f ms", g.nx, g.ny, solveMs, paletteMs))
		}

		newFeatures()
		print(failures == 0 ? "ALL OK" : "\(failures) FAILED")
		exit(failures == 0 ? 0 : 1)
	}

	/// Plain per-texel distance: to the segment for round tips, in squares for square ones.
	static func reference(_ p: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>, square: Bool) -> Float {
		if !square {
			let ab = b - a
			let t = simd_clamp(simd_dot(p - a, ab) / max(simd_length_squared(ab), 1e-6), 0, 1)
			return simd_length(p - (a + ab * t))
		}
		// The minimum of a max of two |linear| functions sits at a kink: where either gap is zero or they're equal.
		func at(_ t: Float) -> Float {
			let q = a + (b - a) * t
			return max(abs(p.x - q.x), abs(p.y - q.y))
		}
		var best = min(at(0), at(1))
		let d = b - a, u = p - a
		for (num, den) in [(u.x, d.x), (u.y, d.y), (u.x - u.y, d.x - d.y), (u.x + u.y, d.x + d.y)] where abs(den) > 1e-6 {
			let t = num / den
			if t > 0, t < 1 { best = min(best, at(t)) }
		}
		return best
	}
}

extension StrokeCheck {
	/// Stamps, height only, gradients, ripples and the honeycomb layout.
	static func newFeatures() {
		// A stamp that's moved leaves nothing behind where it was, and is one undo step.
		let c = PaintCanvas(width: 200, height: 200)
		c.beginStroke()
		c.place(.dome, at: SIMD2(50, 50), radius: 20, brush: .paint(0xFF0000FF))
		c.revertStroke()
		c.place(.dome, at: SIMD2(150, 150), radius: 20, brush: .paint(0xFF0000FF))
		check(c.endStroke(), "stamp makes an edit")
		check(c.texel(50 * 200 + 50).height == 0 && c.texel(50 * 200 + 50).color == 0, "moved stamp leaves nothing behind")
		check(c.texel(150 * 200 + 150).height > 200 && c.texel(150 * 200 + 150).color == 0xFF0000FF, "stamp lands where it ends up")
		check(c.undo() && c.texel(150 * 200 + 150).height == 0 && !c.canUndo, "stamp is one undo step")

		// Height only keeps colours exactly.
		let h = PaintCanvas(width: 64, height: 64)
		h.beginStroke()
		h.stamp(from: SIMD2(32, 32), to: SIMD2(32, 32), radius: 30, brush: .paint(0xFF00FF00, delta: 0))
		h.endStroke()
		let before = (0 ..< 64 * 64).map { h.texel($0).color }
		h.beginStroke()
		h.stamp(from: SIMD2(32, 32), to: SIMD2(32, 32), radius: 20, brush: .paint(0xFFFF0000, delta: 1, soft: true, keepColor: true))
		h.endStroke()
		check((0 ..< 64 * 64).allSatisfy { h.texel($0).color == before[$0] }, "height only keeps colours")
		check(h.texel(32 * 64 + 32).height > 200, "height only still lifts")

		// Gradients: lift and colour unpainted pins; painted pins keep their paint; nothing on the canvas changes.
		var s = PinscreenSettings()
		s.pinsAcross = 20
		s.levels = 20
		var g = BoardGradient()
		g.start = SIMD2(0, 0.5); g.end = SIMD2(1, 0.5)
		g.startColor = RGB8(hex: 0xFF0000); g.endColor = nil
		g.startHeight = 1; g.endHeight = 0
		s.gradients = [g]
		let geo = BoardGeometry(aspect: .square, settings: s)
		let field = PinField(geometry: geo)
		let blank = PaintCanvas(aspect: .square)
		field.solve(canvas: blank, settings: s, instant: true)
		let left = 10 * field.nx + 0, right = 10 * field.nx + field.nx - 1
		check(field.target[left] > field.target[right] + 0.5, "gradient lifts its start end")
		check(field.color[left].x > field.color[left].y * 3, "gradient colours unpainted pins")
		check(field.paint[left] != 0 && field.paint[right] == 0, "gradient colour counts for the backdrop, none doesn't")

		// Ripples move what's drawn but never the targets, and die out.
		let targets = field.target
		field.ripple(at: SIMD2(0.5, 0.5))
		var frames = 0
		while field.step(dt: 1.0 / 60, springs: true, bounce: 0.3), frames < 600 { frames += 1 }
		check(frames > 30 && frames < 600, "ripple runs a while and stops (\(frames) frames)")
		check(field.target == targets, "ripple leaves targets alone")

		// Honeycomb: rows closer together, odd rows shifted, and every pin's centre on the board.
		var hs = s
		hs.honeycomb = true
		let hg = BoardGeometry(aspect: .square, settings: hs)
		check(hg.ny > hg.nx, "honeycomb packs more rows")
		let a = hg.center(0, 0), b = hg.center(0, 1)
		check(abs((b.x - a.x) - hg.pitch / 2) < 1e-5 && abs((a.y - b.y) - hg.rowPitch) < 1e-5, "honeycomb rows shift and step")
		let inside = (0 ..< hg.ny).allSatisfy { y in (0 ..< hg.nx).allSatisfy { x in
			let p = hg.center(x, y); return abs(p.x) < hg.halfW && abs(p.y) < hg.halfH } }
		check(inside, "honeycomb pins inside the board")

		// Honeycomb, mid-stroke: solving just the changed region gives the same pins as solving everything.
		var hb = PinscreenSettings()
		hb.honeycomb = true
		hb.pinsAcross = 41
		hb.levels = 6
		let hgeo = BoardGeometry(aspect: .landscape, settings: hb)
		let partial = PinField(geometry: hgeo), whole = PinField(geometry: hgeo)
		let hc = PaintCanvas(aspect: .landscape)
		partial.solve(canvas: hc, settings: hb, instant: true)
		for (k, centre) in [SIMD2<Float>(131, 97), SIMD2(402, 260), SIMD2(13, 480)].enumerated() {
			hc.beginStroke()
			hc.stamp(from: centre, to: centre + SIMD2(Float(k) * 9, 5), radius: 7, brush: .paint(0xFF20A0FF, delta: 1, steps: 5))
			partial.solve(canvas: hc, settings: hb, region: hc.takeChange())
			hc.endStroke()
		}
		whole.solve(canvas: hc, settings: hb, instant: true)
		check(partial.target == whole.target, "honeycomb region solves match a full solve")

		// A full solve with three gradients on the biggest board: what a gradient handle drag costs per frame.
		var big = PinscreenSettings()
		big.pinsAcross = 500
		big.gradients = [g, g, g]
		let bigField = PinField(geometry: BoardGeometry(aspect: .landscape, settings: big))
		let bigCanvas = PaintCanvas(aspect: .landscape)
		var times: [Double] = []
		for _ in 0 ..< 5 {
			let t0 = CFAbsoluteTimeGetCurrent()
			bigField.solve(canvas: bigCanvas, settings: big)
			times.append((CFAbsoluteTimeGetCurrent() - t0) * 1000)
		}
		times.sort()
		print(String(format: "750 × 500 cubes, 3 gradients: full solve median %.1f ms", times[2]))

		// Photos: the top-left pixel lands on texel (0, 0), red stays red, brightness becomes height.
		let pw = 4, ph = 4
		var rgba = [UInt8](repeating: 0, count: pw * ph * 4)
		for i in 0 ..< pw * ph { rgba[i * 4] = 0; rgba[i * 4 + 1] = 0; rgba[i * 4 + 2] = 255; rgba[i * 4 + 3] = 255 } // blue
		rgba[0] = 255; rgba[1] = 0; rgba[2] = 0 // top-left red
		let ctx = CGContext(data: &rgba, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: pw * 4,
		                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
		                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
		let img = ctx.makeImage()!
		let pc = PaintCanvas(width: 8, height: 8)
		check(PhotoImport.paint(img, into: pc, heights: true), "photo import makes an edit")
		check(pc.texel(0).color == RGB8(hex: 0xFF0000).packed, "photo's top-left pixel is red at texel (0, 0)")
		check(pc.texel(7 * 8 + 7).color == RGB8(hex: 0x0000FF).packed, "rest of the photo is blue")
		check(pc.texel(0).height > pc.texel(63).height, "brighter pixels stand taller")
	}
}

struct SplitMix {
	var state: UInt64
	init(seed: UInt64) { state = seed }
	mutating func next() -> UInt64 {
		state &+= 0x9E37_79B9_7F4A_7C15
		var z = state
		z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
		z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
		return z ^ (z >> 31)
	}
	mutating func float(_ lo: Float, _ hi: Float) -> Float {
		lo + (hi - lo) * Float(next() >> 40) / Float(1 << 24)
	}
}
