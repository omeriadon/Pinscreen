import Foundation
import simd

/// A finished piece to start from: the shelf's "New pinscreen" sheet shows these beside the blank boards.
/// Every one is painted here in code, with the same canvas the brushes use, so they stay editable.
nonisolated struct GalleryArtwork: Identifiable, Sendable {
	let id: String
	let name: String
	let note: String
	let aspect: BoardAspect
	/// Board settings for this piece, from the defaults.
	let settings: @Sendable (inout PinscreenSettings) -> Void
	/// Paints a fresh canvas. Gets the board's cube grid, for pieces drawn cube by cube.
	let paint: @Sendable (PaintCanvas, BoardGeometry) -> Void

	var boardSettings: PinscreenSettings {
		var s = PinscreenSettings()
		settings(&s)
		return s
	}

	/// A painted canvas for this piece, with no undo history.
	func makeCanvas() -> PaintCanvas {
		let canvas = PaintCanvas(aspect: aspect)
		let geometry = BoardGeometry(aspect: aspect, settings: boardSettings)
		canvas.beginStroke()
		paint(canvas, geometry)
		canvas.endStroke()
		canvas.clearHistory()
		return canvas
	}
}

nonisolated enum Gallery {
	static let all: [GalleryArtwork] = [
		sunset, dunes, ripple, islands, ziggurat, bloom, aurora, weave, equaliser, moon,
		hive, dusk, tiles, terraces, checkers, mosaic, swell, rainbow, spiral,
	]

	// MARK: The pieces

	static let sunset = GalleryArtwork(
		id: "sunset", name: "Sunset", note: "Soft hills, a hard sun", aspect: .square,
		settings: { _ in },
		paint: { canvas, _ in
			canvas.endStroke()
			DemoArt.paint(canvas)
			canvas.beginStroke()
		}
	)

	static let dunes = GalleryArtwork(
		id: "dunes", name: "Dunes", note: "Wind-combed sand", aspect: .landscape,
		settings: { s in s.pinsAcross = 70; s.levels = 14; s.maxHeight = 9; s.plateColor = RGB8(hex: 0x3A2A1C) },
		paint: { canvas, _ in
			let sand = Ramp([0x7A4A22, 0xB8763A, 0xE0A860, 0xF6D9A2])
			canvas.fill { u, v in
				let crest = sin(u * 11 + 1.6 * sin(v * 5.5) + 0.8 * sin(u * 3 + v * 2))
				let ripple = 0.08 * sin((u * 1.4 + v) * 90)
				let h = 0.12 + 0.42 * (crest * 0.5 + 0.5) + ripple * (crest * 0.5 + 0.5) + 0.3 * (1 - v)
				return (sand[h], h)
			}
		}
	)

	static let ripple = GalleryArtwork(
		id: "ripple", name: "Ripple", note: "One drop, rounded cubes", aspect: .square,
		settings: { s in s.pinsAcross = 72; s.levels = 12; s.maxHeight = 6; s.roundness = 0.7; s.plateColor = RGB8(hex: 0x061A2E) },
		paint: { canvas, _ in
			let water = Ramp([0x06345C, 0x0A6FB0, 0x38B6E8, 0xC8F1FF])
			canvas.fill { u, v in
				let d = simd_length(SIMD2(u - 0.5, v - 0.5))
				let h = 0.35 + 0.5 * cos(d * 42) * exp(-d * 3.2)
				return (water[h], h)
			}
		}
	)

	static let islands = GalleryArtwork(
		id: "islands", name: "Islands", note: "Sea, sand, forest and snow", aspect: .landscape,
		settings: { s in s.pinsAcross = 110; s.levels = 18; s.maxHeight = 11; s.plateColor = RGB8(hex: 0x0B1B2A) },
		paint: { canvas, _ in
			let land = Ramp([0xE8D38E, 0x6FAE45, 0x2F7A3A, 0x6B5B4B, 0x9A8F86, 0xFFFFFF])
			let sea = Ramp([0x0A2A55, 0x125B9A, 0x2FA7C9])
			canvas.fill { u, v in
				let n = Noise.fbm(u * 3, v * 2, octaves: 5, seed: 7)
				// Fade to sea at the edges, so the land sits in the middle.
				let edge = min(min(u, 1 - u) * 5, min(v, 1 - v) * 5, 1)
				let e = n * (0.55 + 0.45 * edge)
				let shore: Float = 0.46
				if e < shore { return (sea[e / shore], 0) }
				let h = (e - shore) / (1 - shore)
				return (land[h], h * 1.2)
			}
		}
	)

	static let ziggurat = GalleryArtwork(
		id: "ziggurat", name: "Ziggurat", note: "Stepped, one level a ring", aspect: .square,
		settings: { s in s.pinsAcross = 33; s.levels = 9; s.maxHeight = 6; s.plateColor = RGB8(hex: 0x2B1A12) },
		paint: { canvas, g in
			let shades: [UInt32] = [0xB5532C, 0xD0743F, 0xE59A5C, 0xF2C28A].map(packed)
			canvas.fill { u, v in
				let x = Int(u * Float(g.nx)), y = Int(v * Float(g.ny))
				let ring = min(min(x, g.nx - 1 - x), min(y, g.ny - 1 - y))
				let step = min(ring / 2, 8)
				return (shades[step % shades.count], Float(step) / 8)
			}
		}
	)

	static let bloom = GalleryArtwork(
		id: "bloom", name: "Bloom", note: "Pixel art, cube by cube", aspect: .square,
		settings: { s in s.pinsAcross = 20; s.levels = 4; s.maxHeight = 0.9; s.roundness = 0.35; s.plateColor = RGB8(hex: 0x1E2A1E) },
		paint: { canvas, g in
			let art = [
				"......pp..pp......",
				".....pPPppPPp.....",
				"....pPPPPPPPPp....",
				"...ppPPyyyyPPpp...",
				"..pPPPyyYYyyPPPp..",
				"..pPPPyYYYYyPPPp..",
				"..pPPPyYYYYyPPPp..",
				"..pPPPyyYYyyPPPp..",
				"...ppPPyyyyPPpp...",
				"....pPPPPPPPPp....",
				".....pPPppPPp.....",
				"......pp.gpp......",
				"..GG.....g........",
				".GGGG....g...GG...",
				"..GGGG...g..GGGG..",
				"....GGG..g.GGG....",
				"......GGgggG......",
				".........g........",
			]
			let key: [Character: (UInt32, Float)] = [
				"p": (packed(0xFF7AA8), 2.0 / 3), "P": (packed(0xE23D7A), 2.0 / 3),
				"y": (packed(0xFFC93C), 1), "Y": (packed(0xFF9F1C), 1),
				"g": (packed(0x3E8E41), 1.0 / 3), "G": (packed(0x5DBB63), 1.0 / 3),
			]
			let rows = art.map(Array.init)
			let ox = (g.nx - rows[0].count) / 2, oy = (g.ny - rows.count) / 2
			canvas.fill { u, v in
				let x = Int(u * Float(g.nx)) - ox, y = Int(v * Float(g.ny)) - oy
				guard y >= 0, y < rows.count, x >= 0, x < rows[y].count, let c = key[rows[y][x]] else { return (0, 0) }
				return (c.0, c.1)
			}
		}
	)

	static let aurora = GalleryArtwork(
		id: "aurora", name: "Aurora", note: "Curtains of light", aspect: .portrait,
		settings: { s in
			s.pinsAcross = 60; s.levels = 12; s.maxHeight = 1.8
			s.unpaintedColor = RGB8(hex: 0x0B1030); s.plateColor = RGB8(hex: 0x060818)
		},
		paint: { canvas, _ in
			let glow = Ramp([0x2EE59D, 0x47F0C0, 0x7C6CF2, 0xC05CE6])
			canvas.fill { u, v in
				var best: Float = 0
				for k in 0 ..< 3 {
					let fk = Float(k)
					let centre = 0.25 + fk * 0.22 + 0.06 * sin(v * 9 + fk * 2.1) + 0.03 * sin(v * 23 + fk)
					let d = abs(u - centre)
					let curtain = max(0, 1 - d / 0.07) * (0.55 + 0.45 * sin(v * 3.1 + fk))
					best = max(best, curtain)
				}
				// Stars, flat, where there's no curtain.
				if best < 0.05 {
					return Noise.hash(Int(u * 400), Int(v * 600), 3) > 0.997 ? (packed(0xFFFFFF), 0.12) : (0, 0)
				}
				return (glow[simd_clamp(v * 1.1 - 0.05, 0, 1)], best)
			}
		}
	)

	static let weave = GalleryArtwork(
		id: "weave", name: "Weave", note: "Over, under, over", aspect: .square,
		settings: { s in s.pinsAcross = 48; s.levels = 3; s.maxHeight = 1.4; s.roundness = 0.25; s.plateColor = RGB8(hex: 0x1C1A24) },
		paint: { canvas, g in
			let warp: [UInt32] = [0x2C5F8A, 0xE9C46A, 0x2A9D8F, 0xE76F51].map(packed)
			let weft: [UInt32] = [0xF4F1DE, 0x264653].map(packed)
			canvas.fill { u, v in
				let x = Int(u * Float(g.nx)), y = Int(v * Float(g.ny))
				let band = 3
				let bx = x / band, by = y / band
				let warpOnTop = (bx + by) % 2 == 0
				return warpOnTop ? (warp[bx % warp.count], 1) : (weft[by % weft.count], 0.5)
			}
		}
	)

	static let equaliser = GalleryArtwork(
		id: "equaliser", name: "Equaliser", note: "Tall bars, many levels", aspect: .landscape,
		settings: { s in s.pinsAcross = 24; s.levels = 16; s.maxHeight = 5; s.plateColor = RGB8(hex: 0x111111) },
		paint: { canvas, g in
			let heat = Ramp([0x30D158, 0xFFD60A, 0xFF9F0A, 0xFF375F])
			canvas.fill { u, v in
				let x = Int(u * Float(g.nx)), y = Int(v * Float(g.ny))
				guard x % 3 != 2, y > 1, y < g.ny - 2 else { return (0, 0) }
				let bar = Float(x / 3)
				let level = 0.15 + 0.85 * abs(sin(bar * 0.9) * cos(bar * 0.37 + 1))
				let rowFade = 1 - abs(Float(y) / Float(g.ny) - 0.5) * 0.6
				let h = level * rowFade
				return (heat[h], h)
			}
		}
	)

	static let moon = GalleryArtwork(
		id: "moon", name: "Moon", note: "A cratered dome", aspect: .square,
		settings: { s in s.pinsAcross = 96; s.levels = 18; s.maxHeight = 16; s.plateColor = RGB8(hex: 0x0A0A0F) },
		paint: { canvas, _ in
			let rock = Ramp([0x4A4A52, 0x8C8C94, 0xC9C9CF, 0xEDEDF0])
			let craters: [(SIMD2<Float>, Float)] = [
				(SIMD2(0.40, 0.38), 0.07), (SIMD2(0.62, 0.55), 0.09), (SIMD2(0.35, 0.66), 0.05),
				(SIMD2(0.58, 0.30), 0.04), (SIMD2(0.70, 0.72), 0.05), (SIMD2(0.47, 0.52), 0.03),
			]
			canvas.fill { u, v in
				let p = SIMD2(u, v)
				let r = simd_length(p - 0.5) / 0.42
				guard r < 1 else { return (0, 0) }
				var h = sqrt(1 - r * r)
				for (c, size) in craters {
					let d = simd_length(p - c) / size
					if d < 1 { h -= 0.22 * (1 - d * d) } else if d < 1.3 { h += 0.06 * (1.3 - d) / 0.3 }
				}
				h += 0.05 * (Noise.fbm(u * 8, v * 8, octaves: 3, seed: 11) - 0.5)
				return (rock[simd_clamp(h, 0, 1)], h)
			}
		}
	)

	static let hive = GalleryArtwork(
		id: "hive", name: "Hive", note: "Honeycomb, dripping with honey", aspect: .portrait,
		settings: { s in
			s.honeycomb = true; s.pinsAcross = 30; s.levels = 10; s.maxHeight = 2.5
			s.unpaintedColor = RGB8(hex: 0x6B4513); s.plateColor = RGB8(hex: 0x2A1A08)
		},
		paint: { canvas, _ in
			let honey = Ramp([0x8A4B0F, 0xC9771C, 0xF2A93B, 0xFFD87A])
			canvas.fill { u, v in
				// Honey pools at the top and drips down in a few runs.
				let drip = 0.35 + 0.25 * sin(u * 17) * sin(u * 5 + 1) + 0.12 * sin(u * 41)
				guard v < drip else { return Noise.hash(Int(u * 30), Int(v * 52), 5) > 0.8 ? (packed(0xB8862F), 0.25) : (0, 0) }
				let depth = 1 - v / max(drip, 0.01)
				let h = 0.35 + 0.65 * depth
				return (honey[h * 0.9 + 0.1 * Noise.value(u * 20, v * 20, seed: 2)], h)
			}
		}
	)

	/// Made only of gradients: nothing's painted, so you can drag them around in the editor.
	static let dusk = GalleryArtwork(
		id: "dusk", name: "Dusk", note: "Just gradients: drag them about", aspect: .landscape,
		settings: { s in
			s.pinsAcross = 80; s.levels = 14; s.maxHeight = 4; s.plateColor = RGB8(hex: 0x14101E)
			var sky = BoardGradient()
			sky.start = SIMD2(0.5, 0); sky.end = SIMD2(0.5, 1)
			sky.startColor = RGB8(hex: 0x2B2D6E); sky.endColor = RGB8(hex: 0xF29E6B)
			sky.startHeight = 0; sky.endHeight = 0.15
			var sun = BoardGradient()
			sun.kind = .radial
			sun.start = SIMD2(0.68, 0.62); sun.end = SIMD2(0.68, 0.82)
			sun.startColor = RGB8(hex: 0xFFE9A8); sun.endColor = nil
			sun.startHeight = 0.75; sun.endHeight = 0
			var hill = BoardGradient()
			hill.start = SIMD2(0.3, 1); hill.end = SIMD2(0.42, 0.7)
			hill.startColor = RGB8(hex: 0x3B2350); hill.endColor = nil
			hill.startHeight = 0.5; hill.endHeight = 0
			s.gradients = [sky, sun, hill]
		},
		paint: { _, _ in }
	)

	static let tiles = GalleryArtwork(
		id: "tiles", name: "Tiles", note: "Sixteen pastels in a frame", aspect: .square,
		settings: { s in s.pinsAcross = 26; s.levels = 4; s.maxHeight = 1.2; s.roundness = 0.55; s.plateColor = RGB8(hex: 0x1A1A1E) },
		paint: { canvas, g in
			canvas.fill { u, v in
				let x = Int(u * Float(g.nx)), y = Int(v * Float(g.ny))
				// A two-cube frame, a gap, then a 4 × 4 grid of 4-cube tiles with gaps between.
				let ring = min(min(x, g.nx - 1 - x), min(y, g.ny - 1 - y))
				if ring < 2 { return (packed(0x8E9097), 2.0 / 3) }
				let ix = x - 3, iy = y - 3
				guard ix >= 0, iy >= 0, ix % 5 < 4, iy % 5 < 4, ix / 5 < 4, iy / 5 < 4 else { return (0, 0) }
				let hue = (Float(ix / 5 + iy / 5) / 6) * 0.8 + 0.95
				return (RGB8(srgb: Self.hsv(hue - floor(hue), 0.36, 0.98)).packed, 1)
			}
		}
	)

	static let terraces = GalleryArtwork(
		id: "terraces", name: "Terraces", note: "Rice paddies down a hill", aspect: .landscape,
		settings: { s in s.pinsAcross = 90; s.levels = 12; s.maxHeight = 7; s.plateColor = RGB8(hex: 0x1F2A14) },
		paint: { canvas, _ in
			let greens = Ramp([0x3F6B2A, 0x6FA33B, 0xA8C94E, 0xD9E68A])
			canvas.fill { u, v in
				let e = Noise.fbm(u * 2.2, v * 1.6, octaves: 3, seed: 4) * 0.7 + (1 - v) * 0.4
				let steps: Float = 10
				let h = floor(e * steps) / steps
				// The wet lip of each terrace catches the light.
				let lip = e * steps - floor(e * steps) > 0.88
				return (lip ? packed(0x8FD0E0) : greens[h], h)
			}
		}
	)

	static let checkers = GalleryArtwork(
		id: "checkers", name: "Checkers", note: "Rounded squares, two heights", aspect: .square,
		settings: { s in s.pinsAcross = 32; s.levels = 3; s.maxHeight = 1; s.roundness = 0.8; s.plateColor = RGB8(hex: 0x2B1D14) },
		paint: { canvas, g in
			canvas.fill { u, v in
				let x = Int(u * Float(g.nx)) / 4, y = Int(v * Float(g.ny)) / 4
				return (x + y) % 2 == 0 ? (packed(0xF3E3C3), 1) : (packed(0x7A4B2A), 0.5)
			}
		}
	)

	static let mosaic = GalleryArtwork(
		id: "mosaic", name: "Mosaic", note: "Hexagons, every one different", aspect: .square,
		settings: { s in s.honeycomb = true; s.pinsAcross = 24; s.levels = 8; s.maxHeight = 1.6; s.plateColor = RGB8(hex: 0x15161C) },
		paint: { canvas, g in
			let palette: [UInt32] = [0xF4A6A6, 0xF6C89F, 0xF3E5A4, 0xBFE3B4, 0xA8DADC, 0xA9B8F0, 0xC9A9E8].map(packed)
			canvas.fill { u, v in
				// One colour and height per hexagon: sample by row and (shifted) column.
				let row = Int(v * Float(g.ny))
				let shift: Float = row % 2 == 1 ? 0.5 : 0
				let col = Int(u * (Float(g.nx) + 0.5) - shift)
				let r = Noise.hash(col, row, 9)
				return (palette[Int(r * Float(palette.count)) % palette.count], 0.2 + 0.8 * Noise.hash(col, row, 10))
			}
		}
	)

	static let swell = GalleryArtwork(
		id: "swell", name: "Swell", note: "Rolling waves, foam on top", aspect: .landscape,
		settings: { s in s.pinsAcross = 64; s.levels = 16; s.maxHeight = 5; s.roundness = 0.4; s.plateColor = RGB8(hex: 0x04182A) },
		paint: { canvas, _ in
			let sea = Ramp([0x0A2E57, 0x0F5E8C, 0x2E9CC2, 0xE8F7FF])
			canvas.fill { u, v in
				let wave = sin(u * 14 - v * 3 + 0.8 * sin(v * 7)) * 0.5 + 0.5
				let h = 0.15 + 0.7 * pow(wave, 2.2) * (0.6 + 0.4 * v)
				return (sea[h * 1.15], h)
			}
		}
	)

	static let rainbow = GalleryArtwork(
		id: "rainbow", name: "Rainbow", note: "Arches of rounded cubes", aspect: .portrait,
		settings: { s in
			s.pinsAcross = 44; s.levels = 8; s.maxHeight = 2.2; s.roundness = 0.6
			s.unpaintedColor = RGB8(hex: 0xB9D7EA); s.plateColor = RGB8(hex: 0x24303A)
		},
		paint: { canvas, _ in
			let bands: [UInt32] = [0xF4A6A6, 0xF6C89F, 0xF3E5A4, 0xBFE3B4, 0xA8DADC, 0xA9B8F0, 0xC9A9E8].map(packed)
			canvas.fill { u, v in
				// Board units: portrait is 2 × 3. The arch stands on the bottom third.
				let p = SIMD2((u - 0.5) * 2, (v - 0.7) * 3)
				let r = simd_length(p)
				if p.y < 0, r > 0.32, r < 0.95 {
					let k = min(bands.count - 1, Int((0.95 - r) / 0.63 * Float(bands.count)))
					return (bands[k], 1 - Float(k) * 0.1)
				}
				// A couple of soft clouds at its feet.
				let c1 = simd_length(p - SIMD2(-0.62, 0.05)), c2 = simd_length(p - SIMD2(0.66, 0.08))
				if min(c1, c2) < 0.22 { return (packed(0xFFFFFF), 0.5) }
				return (0, 0)
			}
		}
	)

	static let spiral = GalleryArtwork(
		id: "spiral", name: "Spiral", note: "A ramp that winds inwards", aspect: .square,
		settings: { s in s.pinsAcross = 60; s.levels = 20; s.maxHeight = 6; s.plateColor = RGB8(hex: 0x16121F) },
		paint: { canvas, _ in
			let hues = Ramp([0x5E60CE, 0x48BFE3, 0x64DFDF, 0x80FFDB, 0xFFD6A5, 0xFF8FAB])
			canvas.fill { u, v in
				let p = SIMD2(u - 0.5, v - 0.5)
				let r = simd_length(p) * 2, a = atan2(p.y, p.x) / (2 * .pi) + 0.5
				guard r < 0.98 else { return (0, 0) }
				let turn = r * 4 - a
				let onArm = turn - floor(turn) < 0.62
				let h = 1 - r
				return onArm ? (hues[1 - r], h) : (0, 0)
			}
		}
	)

	// MARK: Helpers

	static func hsv(_ h: Float, _ s: Float, _ v: Float) -> SIMD3<Float> {
		let k = SIMD3<Float>(5, 3, 1)
		var c = SIMD3<Float>(repeating: 0)
		for i in 0 ..< 3 {
			let n = (k[i] + h * 6).truncatingRemainder(dividingBy: 6)
			c[i] = v - v * s * max(0, min(min(n, 4 - n), 1))
		}
		return c
	}

	static func packed(_ hex: UInt32) -> UInt32 { RGB8(hex: hex).packed }

	/// Colours spread evenly over 0…1, blended in between.
	struct Ramp {
		let stops: [SIMD3<Float>]

		init(_ hex: [UInt32]) {
			stops = hex.map { RGB8(hex: $0).srgb }
		}

		subscript(t: Float) -> UInt32 {
			let x = simd_clamp(t, 0, 1) * Float(stops.count - 1)
			let i = min(Int(x), stops.count - 2)
			let c = simd_mix(stops[i], stops[i + 1], SIMD3(repeating: x - Float(i)))
			return RGB8(srgb: c).packed
		}
	}
}

/// Small, repeatable value noise for the gallery.
nonisolated enum Noise {
	static func hash(_ x: Int, _ y: Int, _ seed: Int) -> Float {
		var h = UInt64(bitPattern: Int64(x &* 374_761_393 &+ y &* 668_265_263 &+ seed &* 2_147_483_647))
		h = (h ^ (h >> 13)) &* 1_274_126_177
		h ^= h >> 16
		return Float(h & 0xFFFFFF) / Float(0xFFFFFF)
	}

	static func value(_ x: Float, _ y: Float, seed: Int) -> Float {
		let xi = Int(floor(x)), yi = Int(floor(y))
		let fx = x - floor(x), fy = y - floor(y)
		let sx = fx * fx * (3 - 2 * fx), sy = fy * fy * (3 - 2 * fy)
		let a = hash(xi, yi, seed), b = hash(xi + 1, yi, seed)
		let c = hash(xi, yi + 1, seed), d = hash(xi + 1, yi + 1, seed)
		return (a + (b - a) * sx) + ((c + (d - c) * sx) - (a + (b - a) * sx)) * sy
	}

	/// Several octaves added up, about 0…1.
	static func fbm(_ x: Float, _ y: Float, octaves: Int, seed: Int) -> Float {
		var sum: Float = 0, amp: Float = 0.5, freq: Float = 1, norm: Float = 0
		for o in 0 ..< octaves {
			sum += value(x * freq, y * freq, seed: seed + o * 31) * amp
			norm += amp
			amp *= 0.5
			freq *= 2
		}
		return sum / norm
	}
}
