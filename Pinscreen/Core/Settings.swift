import Foundation
import simd

/// An sRGB colour, 8 bits a channel. Everything you pick or paint is stored like this.
nonisolated struct RGB8: Codable, Hashable, Sendable {
	var r: UInt8
	var g: UInt8
	var b: UInt8

	init(_ r: UInt8, _ g: UInt8, _ b: UInt8) {
		self.r = r
		self.g = g
		self.b = b
	}

	init(hex: UInt32) {
		self.init(UInt8((hex >> 16) & 0xFF), UInt8((hex >> 8) & 0xFF), UInt8(hex & 0xFF))
	}

	init(srgb: SIMD3<Float>) {
		let c = simd_clamp(srgb, .zero, SIMD3(repeating: 1)) * 255
		self.init(UInt8(c.x.rounded()), UInt8(c.y.rounded()), UInt8(c.z.rounded()))
	}

	/// Packed into a canvas texel. Alpha 255 marks it as painted; 0 is reserved for "nothing".
	var packed: UInt32 {
		0xFF00_0000 | UInt32(b) << 16 | UInt32(g) << 8 | UInt32(r)
	}

	init?(packed: UInt32) {
		guard packed >> 24 != 0 else { return nil }
		self.init(UInt8(packed & 0xFF), UInt8((packed >> 8) & 0xFF), UInt8((packed >> 16) & 0xFF))
	}

	var srgb: SIMD3<Float> {
		SIMD3(Float(r), Float(g), Float(b)) / 255
	}

	var linear: SIMD3<Float> {
		ColorMath.srgbToLinear(srgb)
	}
}

nonisolated enum ColorMath {
	static func srgbToLinear(_ c: SIMD3<Float>) -> SIMD3<Float> {
		SIMD3(toLinear(c.x), toLinear(c.y), toLinear(c.z))
	}

	static func linearToSRGB(_ c: SIMD3<Float>) -> SIMD3<Float> {
		SIMD3(toSRGB(c.x), toSRGB(c.y), toSRGB(c.z))
	}

	static func toLinear(_ v: Float) -> Float {
		v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
	}

	static func toSRGB(_ v: Float) -> Float {
		let v = max(v, 0)
		return v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055
	}

	/// Linear-light lookup for 8-bit sRGB, so the dither never calls `pow` per pin.
	static let linearTable: [Float] = (0 ..< 256).map { toLinear(Float($0) / 255) }

	static func linear(packed: UInt32) -> SIMD3<Float> {
		SIMD3(linearTable[Int(packed & 0xFF)], linearTable[Int((packed >> 8) & 0xFF)], linearTable[Int((packed >> 16) & 0xFF)])
	}

	/// Hue (0–1), saturation and value of an sRGB colour.
	static func hsv(_ c: SIMD3<Float>) -> SIMD3<Float> {
		let maxC = max(c.x, max(c.y, c.z))
		let minC = min(c.x, min(c.y, c.z))
		let delta = maxC - minC
		var h: Float = 0
		if delta > 1e-5 {
			if maxC == c.x {
				h = (c.y - c.z) / delta
			} else if maxC == c.y {
				h = 2 + (c.z - c.x) / delta
			} else {
				h = 4 + (c.x - c.y) / delta
			}
			h /= 6
			if h < 0 { h += 1 }
		}
		return SIMD3(h, maxC > 0 ? delta / maxC : 0, maxC)
	}
}

/// The three board shapes. The short side always has `pinsAcross` pins.
nonisolated enum BoardAspect: String, Codable, CaseIterable, Sendable, Identifiable {
	case square
	case portrait
	case landscape

	var id: String { rawValue }

	var title: String {
		switch self {
		case .square: "Square"
		case .portrait: "Portrait 2:3"
		case .landscape: "Landscape 3:2"
		}
	}

	var symbol: String {
		switch self {
		case .square: "square"
		case .portrait: "rectangle.portrait"
		case .landscape: "rectangle"
		}
	}

	/// Width over height.
	var ratio: Float {
		switch self {
		case .square: 1
		case .portrait: 2.0 / 3.0
		case .landscape: 1.5
		}
	}

	/// Paint canvas size in texels. The short side is fixed so brushes feel the same on every shape.
	var canvasSize: SIMD2<Int> {
		switch self {
		case .square: SIMD2(512, 512)
		case .portrait: SIMD2(512, 768)
		case .landscape: SIMD2(768, 512)
		}
	}
}

nonisolated enum DitherPattern: String, Codable, CaseIterable, Sendable, Identifiable {
	case bayer2, bayer4, bayer8
	case dots, lines, crosshatch
	case whiteNoise, blueNoise, flat
	case floydSteinberg, atkinson, jarvisJudiceNinke, stucki, sierra

	var id: String { rawValue }

	var title: String {
		switch self {
		case .bayer2: "Bayer 2×2"
		case .bayer4: "Bayer 4×4"
		case .bayer8: "Bayer 8×8"
		case .dots: "Halftone dots"
		case .lines: "Lines"
		case .crosshatch: "Crosshatch"
		case .whiteNoise: "Noise"
		case .blueNoise: "Blue noise"
		case .flat: "Flat"
		case .floydSteinberg: "Floyd–Steinberg"
		case .atkinson: "Atkinson"
		case .jarvisJudiceNinke: "Jarvis–Judice–Ninke"
		case .stucki: "Stucki"
		case .sierra: "Sierra"
		}
	}

	var isErrorDiffusion: Bool {
		switch self {
		case .floydSteinberg, .atkinson, .jarvisJudiceNinke, .stucki, .sierra: true
		default: false
		}
	}

	static let ordered: [DitherPattern] = allCases.filter { !$0.isErrorDiffusion }
	static let diffusion: [DitherPattern] = allCases.filter(\.isErrorDiffusion)
}

nonisolated enum BackdropTone: String, Codable, CaseIterable, Sendable, Identifiable {
	case dark
	case light

	var id: String { rawValue }
	var title: String { self == .dark ? "Dark" : "Light" }
}

/// Everything about how one pinscreen looks. Stored per pinscreen.
nonisolated struct PinscreenSettings: Codable, Equatable, Sendable {
	// Pins
	var pinsAcross: Int = 40
	static let pinsAcrossRange = 12 ... 500
	/// How much of its cell each cube fills.
	var fill: Float = 0.86
	/// Tallest cube, in cube widths.
	var maxHeight: Float = 1.4
	/// How many heights a cube can stand at (including flat). Solid tips move cubes a whole level at a time;
	/// soft tips dither in between.
	var levels: Int = 5
	static let maxLevels = 20
	static let maxHeightRange: ClosedRange<Float> = 0.2 ... 20
	/// 0 = sharp cubes, 1 = as round as a cube gets (a rounded square footprint with soft sides).
	var roundness: Float = 0
	/// Hexagonal columns on a honeycomb, instead of cubes on a square grid.
	var honeycomb = false

	// Colours
	var unpaintedColor = RGB8(hex: 0x3F3F3F)
	var plateColor = RGB8(hex: 0x1A1B1F)

	// Feedback
	var haptics = true
	var sounds = true

	// Fixed looks: these aren't settings any more, so they aren't stored or shown.
	/// "Off" pins sit flat on the plate.
	var restHeight: Float { 0 }
	/// Soft paint dithers between height levels with a fine ordered pattern; solid paint never dithers.
	var pattern: DitherPattern { .bayer4 }
	var patternScale: Float { 1 }
	var patternAngle: Float { 0 }
	var contrast: Float { 1 }
	var gamma: Float { 1 }
	/// Direct light.
	var lightStrength: Float { 1 }
	/// Light that reaches every face.
	var ambientLevel: Float { 0.55 }
	var backdrop: BackdropTone { .dark }
	var tintStrength: Float { 2 }
	var backdropMotion: Float { 0.12 }
	var springs: Bool { true }
	var bounce: Float { 0.6 }

	// Painting
	var swatches: String = SwatchPalette.all[0].id
	/// Editable gradients on the board, bottom first. Not paint: they're applied whenever pins are solved.
	var gradients: [BoardGradient] = []

	init() {}

	/// Decodes whatever is there and keeps defaults for anything new, so old pinscreens keep opening.
	/// Keys for settings that are now fixed or gone (dither, backdrop, materials…) are simply ignored.
	init(from decoder: Decoder) throws {
		self.init()
		let c = try decoder.container(keyedBy: CodingKeys.self)
		func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
			(try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
		}
		pinsAcross = v(.pinsAcross, pinsAcross); fill = v(.fill, fill); maxHeight = v(.maxHeight, maxHeight)
		levels = v(.levels, levels); roundness = v(.roundness, roundness)
		honeycomb = v(.honeycomb, honeycomb)
		unpaintedColor = v(.unpaintedColor, unpaintedColor); plateColor = v(.plateColor, plateColor)
		haptics = v(.haptics, haptics); sounds = v(.sounds, sounds)
		swatches = v(.swatches, swatches)
		gradients = v(.gradients, gradients)
	}

	/// Settings that change which pins are up, so the pins have to be solved again.
	func needsResolve(comparedTo o: PinscreenSettings) -> Bool {
		pinsAcross != o.pinsAcross || levels != o.levels || restHeight != o.restHeight || unpaintedColor != o.unpaintedColor
			|| gradients != o.gradients
	}
}

/// Quick colours for painting, mostly carried over from Bayer.
nonisolated struct SwatchPalette: Identifiable, Sendable {
	let id: String
	let colors: [RGB8]

	init(_ id: String, _ hex: [UInt32]) {
		self.id = id
		colors = hex.map { RGB8(hex: $0) }
	}

	static let all: [SwatchPalette] = [
		SwatchPalette("VIVID", [0xFF3B30, 0xFF9500, 0xFFCC00, 0x34C759, 0x00C7BE, 0x0A84FF, 0x5E5CE6, 0xFF2D55]),
		SwatchPalette("MONO", [0x000000, 0x3A3A3C, 0x8E8E93, 0xD1D1D6, 0xFFFFFF]),
		SwatchPalette("POCKET", [0x0F380F, 0x306230, 0x8BAC0F, 0x9BBC0F]),
		SwatchPalette("CGA", [0x000000, 0xFF55FF, 0x55FFFF, 0xFFFFFF]),
		SwatchPalette("NEWSPRINT", [0x1B1A17, 0x6B6358, 0xCFC6B5, 0xF4EFE6]),
		SwatchPalette("AMBER", [0x140B00, 0x6B3F00, 0xC27C0E, 0xFFB000]),
		SwatchPalette("BLUEPRINT", [0x0B1F4A, 0x1E4C9A, 0x6FA3EF, 0xE6F0FF]),
		SwatchPalette("THERMAL", [0x000004, 0x57106E, 0xBC3754, 0xF98E09, 0xFCFFA4]),
		SwatchPalette("SUNSET", [0x2B0F3A, 0x8C2155, 0xE8574A, 0xF7B267]),
	]

	/// The user's own colours, edited from the colour rail. Shared by every board.
	static let customID = "MINE"

	static func named(_ id: String) -> SwatchPalette {
		all.first { $0.id == id } ?? all[0]
	}
}
