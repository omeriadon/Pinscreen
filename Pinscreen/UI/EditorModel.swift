import CoreGraphics
import Foundation
import ImageIO
import Observation
import QuartzCore
import UniformTypeIdentifiers
import simd

enum Tool: String, CaseIterable, Identifiable, Codable {
	case brush
	case eraser
	/// Press to drop a shape, drag to place it, let go to set it.
	case stamp
	/// Drag out editable gradients; drag their handles to change them.
	case gradient

	var id: String { rawValue }

	var title: String {
		switch self {
		case .brush: "Brush"
		case .eraser: "Eraser"
		case .stamp: "Stamp"
		case .gradient: "Gradient"
		}
	}

	var symbol: String {
		switch self {
		case .brush: "paintbrush.pointed.fill"
		case .eraser: "eraser.fill"
		case .stamp: "seal.fill"
		case .gradient: "square.bottomhalf.filled"
		}
	}

	/// Tools that paint with a tip (so have a size, lift and so on).
	var paints: Bool { self != .gradient }
}

/// Painting in reflection: every stroke is repeated across the board's middle lines.
enum Symmetry: String, CaseIterable, Identifiable {
	case off, mirror, quad, kaleidoscope

	var id: String { rawValue }

	var title: String {
		switch self {
		case .off: "Off"
		case .mirror: "Mirror"
		case .quad: "Four Ways"
		case .kaleidoscope: "Kaleidoscope"
		}
	}

	var symbol: String {
		switch self {
		case .off: "square.dashed"
		case .mirror: "square.split.2x1"
		case .quad: "square.split.2x2"
		case .kaleidoscope: "asterisk"
		}
	}

	/// Left and right halves mirror; four ways also mirrors top and bottom; the kaleidoscope also mirrors
	/// across the diagonals (eight copies), on square boards.
	func images(of p: SIMD2<Float>, size: SIMD2<Float>) -> [SIMD2<Float>] {
		let c = size / 2
		let d = p - c
		switch self {
		case .off:
			return [p]
		case .mirror:
			return [p, c + SIMD2(-d.x, d.y)]
		case .quad:
			return [p, c + SIMD2(-d.x, d.y), c + SIMD2(d.x, -d.y), c - d]
		case .kaleidoscope:
			guard size.x == size.y else { return Symmetry.quad.images(of: p, size: size) }
			let flips = [SIMD2(d.x, d.y), SIMD2(-d.x, d.y), SIMD2(d.x, -d.y), -d]
			return flips.map { c + $0 } + flips.map { c + SIMD2($0.y, $0.x) }
		}
	}

	/// The lines it reflects across, as canvas-texel segments.
	func axes(size: SIMD2<Float>) -> [(SIMD2<Float>, SIMD2<Float>)] {
		let w = size.x, h = size.y
		let vertical = (SIMD2(w / 2, 0), SIMD2(w / 2, h))
		let horizontal = (SIMD2(0, h / 2), SIMD2(w, h / 2))
		switch self {
		case .off: return []
		case .mirror: return [vertical]
		case .quad: return [vertical, horizontal]
		case .kaleidoscope:
			guard w == h else { return [vertical, horizontal] }
			return [vertical, horizontal, (SIMD2(0, 0), SIMD2(w, h)), (SIMD2(w, 0), SIMD2(0, h))]
		}
	}
}

/// The end of the brush.
enum TipShape: String, CaseIterable, Identifiable, Codable {
	/// Solid and round: cubes go fully up (or down) inside it.
	case round
	/// Solid and square, lined up with the cubes: for pixel art.
	case square
	/// Large and feathered: raises cubes part way, so you can sculpt hills and gradients.
	case soft

	var id: String { rawValue }

	var title: String {
		switch self {
		case .round: "Round"
		case .square: "Square"
		case .soft: "Soft"
		}
	}

	var symbol: String {
		switch self {
		case .round: "circle.fill"
		case .square: "square.fill"
		case .soft: "circle.dotted"
		}
	}
}

/// A tool's size (0…1), tip, lift (−1…1: how far it raises or lowers the cubes it touches; 0 leaves their
/// height alone) and whether it melds colour. Each tool remembers its own, across boards and launches.
struct BrushTip: Codable, Equatable {
	var size: Float
	var shape: TipShape
	var lift: Float
	var meld = false
	/// Sculpt only: change heights and leave colours exactly as they are.
	var heightOnly = false

	init(size: Float, shape: TipShape, lift: Float, meld: Bool = false) {
		self.size = size
		self.shape = shape
		self.lift = lift
		self.meld = meld
	}

	private enum CodingKeys: String, CodingKey { case size, shape, lift, meld, heightOnly, square }

	init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		size = try c.decodeIfPresent(Float.self, forKey: .size) ?? 0.3
		if let shape = try c.decodeIfPresent(TipShape.self, forKey: .shape) {
			self.shape = shape
		} else {
			// Saved before soft tips existed.
			shape = (try c.decodeIfPresent(Bool.self, forKey: .square) ?? false) ? .square : .round
		}
		// Missing (saved when tips painted *to* a height): the tool's default, filled in by whoever loads it.
		lift = try c.decodeIfPresent(Float.self, forKey: .lift) ?? .nan
		meld = try c.decodeIfPresent(Bool.self, forKey: .meld) ?? false
		heightOnly = try c.decodeIfPresent(Bool.self, forKey: .heightOnly) ?? false
	}

	func encode(to encoder: Encoder) throws {
		var c = encoder.container(keyedBy: CodingKeys.self)
		try c.encode(size, forKey: .size)
		try c.encode(shape, forKey: .shape)
		try c.encode(lift, forKey: .lift)
		try c.encode(meld, forKey: .meld)
		try c.encode(heightOnly, forKey: .heightOnly)
	}

	static let defaults: [Tool: BrushTip] = [
		.brush: BrushTip(size: 0.32, shape: .round, lift: 1),
		.eraser: BrushTip(size: 0.45, shape: .round, lift: -1),
		.stamp: BrushTip(size: 0.5, shape: .round, lift: 1),
		.gradient: BrushTip(size: 0.3, shape: .round, lift: 1),
	]
}

/// One touch sample: where, and how hard (Apple Pencil only, 0…1).
struct StrokeSample {
	var point: CGPoint
	var pressure: Float?
}

/// Where the camera's picture lands in the view, and the camera itself.
struct ViewCamera {
	var basis: CameraBasis
	/// NDC scale and offset that place the picture inside its region of the view.
	var scale: SIMD2<Float>
	var offset: SIMD2<Float>
}

/// A critically damped spring on four values at once.
nonisolated struct Spring4 {
	var value: SIMD4<Float>
	var velocity = SIMD4<Float>()

	init(_ value: SIMD4<Float>) { self.value = value }

	/// Moves towards `target`. Returns true while still moving.
	mutating func step(to target: SIMD4<Float>, dt: Float, response: Float, epsilon: Float) -> Bool {
		if value == target, velocity == .zero { return false }
		let w = 2 * Float.pi / response
		let substeps = 4
		let h = min(dt, 1.0 / 30.0) / Float(substeps)
		for _ in 0 ..< substeps {
			velocity += (w * w * (target - value) - 2 * w * velocity) * h
			value += velocity * h
		}
		if simd_reduce_max(simd_abs(target - value)) < epsilon, simd_reduce_max(simd_abs(velocity)) < epsilon * 10 {
			value = target
			velocity = .zero
			return false
		}
		return true
	}

	mutating func snap(_ v: SIMD4<Float>) {
		value = v
		velocity = .zero
	}
}

/// Everything the editor does: touches become paint, paint becomes pins, pins get saved.
@Observable
final class EditorModel {
	let store: PinscreenStore
	private(set) var meta: PinscreenMeta
	let canvas: PaintCanvas

	var tool: Tool = .brush {
		// The gradient tool shows handles over the board.
		didSet { if tool != oldValue { requestFrame() } }
	}
	private(set) var tips: [Tool: BrushTip] = BrushTip.defaults {
		didSet { Self.saveTips(tips) }
	}
	var color = RGB8(hex: 0xFF3B30)
	/// The user's own palette ("Mine" in the colour rail), shared across boards and launches.
	private(set) var customSwatches: [RGB8] = EditorModel.loadCustomSwatches() {
		didSet {
			if let data = try? JSONEncoder().encode(customSwatches) {
				UserDefaults.standard.set(data, forKey: Self.customSwatchesKey)
			}
		}
	}
	var camera = OrbitCamera() {
		didSet { requestFrame() }
	}

	private(set) var palette: BackdropPalette
	private(set) var canUndo = false
	private(set) var canRedo = false
	private(set) var isExporting = false

	@ObservationIgnored private(set) var field: PinField
	@ObservationIgnored private(set) var geometry: BoardGeometry
	/// Changes whenever `field` is replaced, so the view knows to make a new pin texture.
	@ObservationIgnored private(set) var fieldGeneration = 0
	@ObservationIgnored private(set) var isInteracting = false
	@ObservationIgnored var requestFrame: () -> Void = {}

	// MARK: Placement

	/// The Metal view's frame in window coordinates.
	@ObservationIgnored var viewFrame = CGRect.zero {
		didSet { if viewFrame != oldValue { requestFrame() } }
	}
	/// The part of the window the board should fit in (window coordinates): the space left beside
	/// the settings inspector, or above the settings sheet. Nil means the whole view.
	@ObservationIgnored var visibleRegion: CGRect? {
		didSet { if visibleRegion != oldValue { requestFrame() } }
	}
	/// Where the board sits on the shelf right now (window coordinates), to open from and close back into.
	/// Read live, so a new card, a resized window or a scrolled shelf is still where the board lands.
	@ObservationIgnored private let sourceRect: () -> CGRect?
	@ObservationIgnored private var presented = true
	@ObservationIgnored private var dismissedReported = false
	/// Called as the board starts shrinking back, so the shelf can fade in around it.
	@ObservationIgnored var onDismissBegan: () -> Void = {}
	/// Called once the board has shrunk back onto the shelf.
	@ObservationIgnored var onDismissed: () -> Void = {}
	/// Called after the first frame is on screen, so the shelf can hide its copy of the board.
	@ObservationIgnored var onFirstFrame: () -> Void = {}

	@ObservationIgnored private var regionSpring = Spring4(.zero)
	@ObservationIgnored private var regionReady = false
	/// 0 on the shelf, 1 open in the editor.
	@ObservationIgnored private var openSpring = Spring4(.zero)
	/// Yaw and tilt as shown; follows `camera` so view changes glide.
	@ObservationIgnored private var cameraSpring = Spring4(.zero)
	/// Zoom as shown (x) and pan (y, z); follows `zoom` and `zoomPan` so keyboard zooms glide.
	@ObservationIgnored private var zoomSpring = Spring4(SIMD4(1, 0, 0, 0))

	/// How far in you can zoom: enough to see single cubes up close, not so far you lose the board.
	static let maxZoom: Float = 3
	/// 1 shows the whole board. Zooming scales the picture itself, so touches still land exactly.
	private(set) var zoom: Float = 1
	/// Where the picture is, in halves of the board's region: up to (zoom − 1) + ½ either way, so the board
	/// can always be nudged around a bit, and reach every edge when zoomed.
	private(set) var zoomPan = SIMD2<Float>()

	/// Zoomed in, or moved off-centre: worth offering a way back.
	var isZoomedOrMoved: Bool { zoom > 1.01 || simd_length(zoomPan) > 0.01 }

	@ObservationIgnored private let haptics = PinHaptics()
	@ObservationIgnored private let sounds = PinSounds()
	@ObservationIgnored private var saveTask: Task<Void, Never>?
	/// Undo history across paint and gradients: each step is a canvas edit, a gradient change, or both.
	private struct HistoryStep {
		var paint = false
		var gradients: (before: [BoardGradient], after: [BoardGradient])?
	}
	@ObservationIgnored private var undoSteps: [HistoryStep] = []
	@ObservationIgnored private var redoSteps: [HistoryStep] = []

	/// The gradient being edited in the inspector, if any.
	var selectedGradientID: UUID? {
		didSet { if selectedGradientID != oldValue { requestFrame() } }
	}
	/// Which part of a gradient a touch is dragging.
	private enum GradientHandle { case start, end, middle }
	@ObservationIgnored private var gradientDrag: (id: UUID, handle: GradientHandle, grab: SIMD2<Float>, before: [BoardGradient])?
	/// Gradients changed since the pins were last solved; solved once per frame while dragging.
	@ObservationIgnored private var gradientsNeedSolve = false

	/// Shape the stamp tool drops. Remembered between launches.
	var stampKind: StampKind = StampKind(rawValue: UserDefaults.standard.string(forKey: "stampKind") ?? "") ?? .dome {
		didSet { UserDefaults.standard.set(stampKind.rawValue, forKey: "stampKind") }
	}

	@ObservationIgnored private var lastPoint: SIMD2<Float>?
	@ObservationIgnored private var lastRadius: Float = 1
	@ObservationIgnored private var closed = false

	init(store: PinscreenStore, id: UUID, sourceRect: @escaping () -> CGRect? = { nil }) {
		self.store = store
		let meta = store.meta(id) ?? PinscreenMeta(id: id, name: "Pinscreen", aspect: .square, created: Date(), modified: Date(), settings: PinscreenSettings())
		self.meta = meta
		self.sourceRect = sourceRect
		canvas = store.canvas(for: id)
		geometry = BoardGeometry(aspect: meta.aspect, settings: meta.settings)
		field = PinField(geometry: geometry)
		palette = .neutral(meta.settings.backdrop)
		tips = Self.loadTips()
		field.solve(canvas: canvas, settings: meta.settings, instant: true)
		palette = BackdropPalette.make(field: field, tone: meta.settings.backdrop, strength: meta.settings.tintStrength)
		cameraSpring.snap(SIMD4(camera.yaw, camera.tilt, 0, 0))
		openSpring.snap(SIMD4(repeating: 0))
		applyFeedbackSettings()
		updateUndoState()
	}

	// MARK: Settings

	var settings: PinscreenSettings {
		get { meta.settings }
		set { apply(newValue) }
	}

	var name: String { meta.name }

	/// Renames the board. Blank names are ignored.
	func rename(to newName: String) {
		let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty, trimmed != meta.name else { return }
		meta.name = trimmed
		store.rename(meta.id, to: trimmed)
	}
	var aspect: BoardAspect { meta.aspect }

	private func apply(_ new: PinscreenSettings) {
		let old = meta.settings
		guard new != old else { return }
		meta.settings = new
		let newGeometry = BoardGeometry(aspect: meta.aspect, settings: new)
		if !field.matches(newGeometry) {
			field = PinField(geometry: newGeometry)
			fieldGeneration += 1
			field.solve(canvas: canvas, settings: new, instant: true)
		} else if new.needsResolve(comparedTo: old) {
			let changes = field.solve(canvas: canvas, settings: new)
			feedback(changes)
		}
		geometry = newGeometry
		if new.needsResolve(comparedTo: old) {
			refreshPalette()
		}
		if new.haptics != old.haptics || new.sounds != old.sounds {
			applyFeedbackSettings()
		}
		requestFrame()
		scheduleSave()
	}

	private func applyFeedbackSettings() {
		haptics.enabled = meta.settings.haptics
		sounds.enabled = meta.settings.sounds
	}

	// MARK: Swatches

	/// The colours in the rail: the board's palette, or the user's own.
	var railColors: [RGB8] {
		settings.swatches == SwatchPalette.customID ? customSwatches : SwatchPalette.named(settings.swatches).colors
	}

	var railPaletteName: String {
		settings.swatches == SwatchPalette.customID ? "Mine" : SwatchPalette.named(settings.swatches).id.capitalized
	}

	func addCustomSwatch(_ c: RGB8) {
		customSwatches.removeAll { $0 == c }
		customSwatches.append(c)
		if customSwatches.count > 16 { customSwatches.removeFirst(customSwatches.count - 16) }
	}

	func removeCustomSwatch(_ c: RGB8) {
		customSwatches.removeAll { $0 == c }
	}

	private static let customSwatchesKey = "customSwatches"

	private static func loadCustomSwatches() -> [RGB8] {
		guard let data = UserDefaults.standard.data(forKey: customSwatchesKey),
		      let colors = try? JSONDecoder().decode([RGB8].self, from: data) else {
			return [0xFFFFFF, 0x8E8E93, 0x000000].map { RGB8(hex: $0) }
		}
		return colors
	}

	// MARK: Tips

	/// The current tool's size, 0…1.
	var tipSize: Float {
		get { tips[tool]?.size ?? 0.3 }
		set { tips[tool, default: BrushTip.defaults[tool]!].size = simd_clamp(newValue, 0, 1) }
	}

	/// The current tool's tip.
	var tipShape: TipShape {
		get { tips[tool]?.shape ?? .round }
		set { tips[tool, default: BrushTip.defaults[tool]!].shape = newValue }
	}

	/// How far the current tool lifts (+) or lowers (−) what it touches, −1…1 of full height. 0 leaves heights
	/// alone, so the brush only recolours and the eraser only removes colour.
	var tipLift: Float {
		get { tips[tool]?.lift ?? BrushTip.defaults[tool]!.lift }
		set { tips[tool, default: BrushTip.defaults[tool]!].lift = simd_clamp(newValue, -1, 1) }
	}

	/// Whether the brush (or stamp) mixes its colour into what's there instead of painting over it.
	var tipMeld: Bool {
		get { tips[colourTool]?.meld ?? false }
		set {
			tips[colourTool, default: BrushTip.defaults[colourTool]!].meld = newValue
			if newValue { tips[colourTool]?.heightOnly = false }
		}
	}

	/// Whether the brush (or stamp) only sculpts, leaving colours as they are.
	var tipHeightOnly: Bool {
		get { tips[colourTool]?.heightOnly ?? false }
		set {
			tips[colourTool, default: BrushTip.defaults[colourTool]!].heightOnly = newValue
			if newValue { tips[colourTool]?.meld = false }
		}
	}

	/// The tool whose colour options are showing: the stamp has its own, everything else uses the brush's.
	private var colourTool: Tool { tool == .stamp ? .stamp : .brush }

	/// The board's height steps (levels − 1). Solid tips move cubes a whole step at a time.
	var heightSteps: Int { max(1, min(PinscreenSettings.maxLevels, meta.settings.levels) - 1) }

	/// The lift as solid tips apply it: whole levels.
	var tipLiftSteps: Int { Int((tipLift * Float(heightSteps)).rounded()) }

	/// Brush ↔ eraser (Tab, or a double tap on Apple Pencil).
	func toggleTool() {
		tool = tool == .brush ? .eraser : .brush
	}

	/// Hides the brush and colour panels for a clear view (Apple Pencil's palette gesture).
	var panelsHidden = false

	/// Painting in reflection. Remembered between launches.
	var symmetry: Symmetry = Symmetry(rawValue: UserDefaults.standard.string(forKey: "symmetry") ?? "") ?? .off {
		didSet {
			UserDefaults.standard.set(symmetry.rawValue, forKey: "symmetry")
			requestFrame()
		}
	}

	/// Symmetry modes that make sense on this board (the kaleidoscope needs a square one).
	var symmetryChoices: [Symmetry] {
		meta.aspect == .square ? Symmetry.allCases : Symmetry.allCases.filter { $0 != .kaleidoscope }
	}

	/// The symmetry actually used here: a kaleidoscope on a non-square board works four ways.
	var activeSymmetry: Symmetry {
		symmetry == .kaleidoscope && meta.aspect != .square ? .quad : symmetry
	}

	/// M on a keyboard: off → mirror → four ways (→ kaleidoscope) → off.
	func cycleSymmetry() {
		let choices = symmetryChoices
		let i = choices.firstIndex(of: activeSymmetry) ?? 0
		symmetry = choices[(i + 1) % choices.count]
	}

	private static let tipsKey = "brushTips"

	private static func loadTips() -> [Tool: BrushTip] {
		guard let data = UserDefaults.standard.data(forKey: tipsKey),
		      let stored = try? JSONDecoder().decode([String: BrushTip].self, from: data) else { return BrushTip.defaults }
		var tips = BrushTip.defaults
		for (key, tip) in stored {
			guard let tool = Tool(rawValue: key) else { continue }
			var tip = tip
			if !tip.lift.isFinite { tip.lift = BrushTip.defaults[tool]!.lift }
			tips[tool] = tip
		}
		return tips
	}

	private static func saveTips(_ tips: [Tool: BrushTip]) {
		let stored = Dictionary(uniqueKeysWithValues: tips.map { ($0.key.rawValue, $0.value) })
		if let data = try? JSONEncoder().encode(stored) {
			UserDefaults.standard.set(data, forKey: tipsKey)
		}
	}

	/// Brush radius in cubes, for previews. Soft tips go bigger, since their edge fades out.
	var tipRadiusInCubes: Float {
		// The biggest tip is 14 cubes across on small boards, and grows on big ones so it can still cover a
		// good part of the board.
		let biggest = max(14, Float(min(geometry.nx, geometry.ny)) * 0.18)
		let r = 0.55 + tipSize * tipSize * biggest
		if tool == .stamp { return r * 1.6 + 1.5 }
		return tipShape == .soft ? r * 1.4 + 1 : r
	}

	// MARK: Camera and placement

	/// The camera as it's drawn right now: between the shelf and the editor, fitted into its region.
	func viewCamera() -> ViewCamera? {
		guard viewFrame.width > 1, viewFrame.height > 1, regionReady else { return nil }
		let t = openSpring.value.x
		let target = regionSpring.value
		let from = sourceRect().map { SIMD4(Float($0.minX), Float($0.minY), Float($0.maxX), Float($0.maxY)) } ?? Self.shrunk(target)
		let r = from + (target - from) * t
		let ox = Float(viewFrame.minX), oy = Float(viewFrame.minY)
		let w = Float(viewFrame.width), h = Float(viewFrame.height)
		let minX = r.x - ox, minY = r.y - oy, maxX = r.z - ox, maxY = r.w - oy
		let rw = max(maxX - minX, 1), rh = max(maxY - minY, 1)

		let shelf = OrbitCamera.shelf
		let shown = cameraSpring.value
		let yawDelta = remainder(shown.x - shelf.yaw, 2 * Float.pi)
		let cam = OrbitCamera(yaw: shelf.yaw + yawDelta * t, tilt: shelf.tilt + (shown.y - shelf.tilt) * t)
		let margin = OrbitCamera.shelfMargin + (OrbitCamera.editorMargin - OrbitCamera.shelfMargin) * t
		let basis = cam.basis(geometry: geometry, aspect: rw / rh, margin: margin)
		let scale = SIMD2(rw / w, rh / h)
		let offset = SIMD2((minX + maxX) / w - 1, 1 - (minY + maxY) / h)
		// Zoom eases out as the board flies back to the shelf.
		let z = zoomSpring.value
		let zoomShown = 1 + (z.x - 1) * t
		let pan = SIMD2(z.y, z.z) * t
		return ViewCamera(basis: basis, scale: scale * zoomShown, offset: offset + pan * scale)
	}

	// MARK: Zoom

	/// The board's region as full-view NDC: centre and half-size, before zoom.
	private func regionNDC() -> (centre: SIMD2<Float>, half: SIMD2<Float>)? {
		guard viewFrame.width > 1, viewFrame.height > 1 else { return nil }
		let r = regionSpring.value
		let w = Float(viewFrame.width), h = Float(viewFrame.height)
		let ox = Float(viewFrame.minX), oy = Float(viewFrame.minY)
		let minX = r.x - ox, minY = r.y - oy, maxX = r.z - ox, maxY = r.w - oy
		return (SIMD2((minX + maxX) / w - 1, 1 - (minY + maxY) / h), SIMD2(max(maxX - minX, 1) / w, max(maxY - minY, 1) / h))
	}

	/// Pinch: zooms by `factor` keeping the point under `focus` (view points) where it is, and pans by
	/// `drag` (view points) as the fingers move together.
	func pinch(by factor: CGFloat, at focus: CGPoint, drag: CGSize) {
		guard let region = regionNDC() else { return }
		let w = Float(max(viewFrame.width, 1)), h = Float(max(viewFrame.height, 1))
		let f = SIMD2(Float(focus.x) / w * 2 - 1, 1 - Float(focus.y) / h * 2)
		let fr = (f - region.centre) / region.half
		// A little gentler than the fingers, so it's easy to stop where you want.
		let newZoom = simd_clamp(zoom * pow(Float(factor), 0.7), 1, Self.maxZoom)
		var pan = fr - (fr - zoomPan) * (newZoom / zoom)
		pan += SIMD2(Float(drag.width) / w * 2, -Float(drag.height) / h * 2) / region.half
		setZoom(newZoom, pan: pan, animated: false)
	}

	/// Keyboard and button zooms: about the middle of the board's region, gliding.
	func zoom(in zoomIn: Bool) {
		let newZoom = simd_clamp(zoom * (zoomIn ? 1.3 : 1 / 1.3), 1, Self.maxZoom)
		setZoom(newZoom, pan: zoomPan * (newZoom / zoom), animated: true)
	}

	/// ⌘-drag: moves the board with the pointer.
	func moveBoard(by drag: CGSize) {
		guard let region = regionNDC() else { return }
		let w = Float(max(viewFrame.width, 1)), h = Float(max(viewFrame.height, 1))
		let d = SIMD2(Float(drag.width) / w * 2, -Float(drag.height) / h * 2) / region.half
		setZoom(zoom, pan: zoomPan + d, animated: false)
	}

	func resetZoom() {
		setZoom(1, pan: .zero, animated: true)
	}

	/// After a pinch: nearly all the way out snaps to the whole board.
	func pinchEnded() {
		if zoom < 1.08 { setZoom(1, pan: zoomPan, animated: true) }
	}

	private func setZoom(_ z: Float, pan: SIMD2<Float>, animated: Bool) {
		let limit = SIMD2(repeating: z - 1 + 0.5)
		zoom = z
		zoomPan = simd_clamp(pan, -limit, limit)
		let target = SIMD4(zoom, zoomPan.x, zoomPan.y, 0)
		if !animated { zoomSpring.snap(target) }
		requestFrame()
	}

	/// The same region shrunk around its centre: where a board with no shelf card opens from.
	private static func shrunk(_ r: SIMD4<Float>) -> SIMD4<Float> {
		let c = SIMD4(r.x + r.z, r.y + r.w, r.x + r.z, r.y + r.w) / 2
		return c + (r - c) * 0.6
	}

	private var regionTarget: SIMD4<Float> {
		let r = visibleRegion ?? viewFrame
		return SIMD4(Float(r.minX), Float(r.minY), Float(r.maxX), Float(r.maxY))
	}

	/// Two fingers on a touch screen: sideways turns, up and down tilts.
	func orbit(by delta: CGSize) {
		var c = camera
		c.yaw -= Float(delta.width) * 0.0065
		c.tilt = simd_clamp(c.tilt + Float(delta.height) * 0.0055, 0, OrbitCamera.maxTilt)
		setCameraDirectly(c)
	}

	/// Trackpad twist: the board turns the way your fingers do.
	func twist(by radians: CGFloat) {
		var c = camera
		// Trackpads report small twists: turn a bit more than the fingers do.
		c.yaw += Float(radians) * 1.8
		setCameraDirectly(c)
	}

	/// Trackpad scroll up and down tilts.
	func tilt(by points: CGFloat) {
		var c = camera
		c.tilt = simd_clamp(c.tilt + Float(points) * 0.0055, 0, OrbitCamera.maxTilt)
		setCameraDirectly(c)
	}

	/// Gestures move the camera with no lag; buttons let it glide.
	private func setCameraDirectly(_ c: OrbitCamera) {
		camera = c
		cameraSpring.snap(SIMD4(c.yaw, c.tilt, 0, 0))
	}

	var isTopDown: Bool { camera.isTopDown }

	/// Flips between flat and a nice 3/4 view.
	func toggleView() {
		camera = camera.isTopDown ? OrbitCamera(yaw: -0.3, tilt: 0.78) : OrbitCamera(yaw: (camera.yaw / (2 * .pi)).rounded() * 2 * .pi, tilt: 0)
	}

	// MARK: Drawing

	/// Canvas texel under a view point, through the current camera, or nil if it misses the board's plane.
	func canvasPoint(_ p: CGPoint) -> SIMD2<Float>? {
		guard let view = viewCamera() else { return nil }
		let w = Float(max(viewFrame.width, 1)), h = Float(max(viewFrame.height, 1))
		let full = SIMD2(Float(p.x) / w * 2 - 1, 1 - Float(p.y) / h * 2)
		let ndc = (full - view.offset) / view.scale
		guard let world = view.basis.point(ndc: ndc, planeZ: geometry.maxHeight * 0.5) else { return nil }
		let uv = geometry.uv(world: world)
		return uv * SIMD2(Float(canvas.width), Float(canvas.height))
	}

	private var brushRadius: Float {
		tipRadiusInCubes * Float(canvas.width) / Float(geometry.nx)
	}

	/// Apple Pencil pressure scales the tip: a light touch is about a third of the size.
	private func radius(pressure: Float?) -> Float {
		// Never so small it misses the texel under it (big boards have about one texel per cube): ¾ texel for
		// round tips, and half a texel for square ones, which then cover exactly one.
		let least: Float = tipShape == .square ? 0.5 : 0.75
		guard let pressure else { return max(least, brushRadius) }
		return max(least, brushRadius * (0.3 + 0.7 * simd_clamp(pressure, 0, 1).squareRoot()))
	}

	func touchBegan(_ sample: StrokeSample) {
		guard presented, let texel = canvasPoint(sample.point) else { return }
		if tool == .gradient {
			gradientTouchBegan(at: sample.point, texel: texel)
			return
		}
		isInteracting = true
		haptics.prepare()
		canvas.beginStroke()
		if tool == .stamp {
			lastPoint = texel
			placeStamp(at: texel)
			resolve(region: canvas.takeChange())
			requestFrame()
			return
		}
		let r = radius(pressure: sample.pressure)
		lastPoint = texel
		lastRadius = r
		stamp(from: texel, to: texel, radius: r)
		resolve(region: canvas.takeChange())
		requestFrame()
	}

	func touchMoved(_ samples: [StrokeSample]) {
		if tool == .gradient {
			if let last = samples.last { gradientTouchMoved(at: last.point) }
			return
		}
		guard isInteracting else { return }
		if tool == .stamp {
			// The stamp follows the finger: put back what was there, and drop it again at the newest point.
			guard let last = samples.last, let texel = canvasPoint(last.point), texel != lastPoint else { return }
			lastPoint = texel
			canvas.revertStroke()
			placeStamp(at: texel)
			resolve(region: canvas.takeChange())
			requestFrame()
			return
		}
		for (k, sample) in samples.enumerated() {
			guard let texel = canvasPoint(sample.point) else { continue }
			let from = lastPoint ?? texel
			let r = radius(pressure: sample.pressure)
			// Coalesced samples can be a texel apart; skip the ones a big brush wouldn't notice,
			// but always paint up to the newest so the stroke never lags behind the finger.
			let spacing = max(1, min(r, lastRadius) * 0.2)
			if k < samples.count - 1, simd_distance(from, texel) < spacing { continue }
			stamp(from: from, to: texel, radius: (r + lastRadius) / 2)
			lastPoint = texel
			lastRadius = r
		}
		// One solve per touch event, however many samples it carried, and only where the paint changed.
		resolve(region: canvas.takeChange())
		requestFrame()
	}

	func touchEnded() {
		if gradientDrag != nil {
			gradientTouchEnded()
			return
		}
		guard isInteracting else { return }
		isInteracting = false
		if canvas.endStroke() { record(HistoryStep(paint: true)) }
		// The pins kept up during the stroke; only solve whatever's still pending, not the whole board
		// (which takes a noticeable moment on the biggest boards).
		finishStroke(fullSolve: false)
	}

	func touchCancelled() {
		// Another finger came down (orbit, pinch, undo tap): put the gradients back as they were.
		if let drag = gradientDrag {
			gradientDrag = nil
			setGradients(drag.before)
			if let id = selectedGradientID, !drag.before.contains(where: { $0.id == id }) { selectedGradientID = nil }
			return
		}
		guard isInteracting else { return }
		isInteracting = false
		canvas.cancelStroke()
		finishStroke(fullSolve: true)
	}

	private func finishStroke(fullSolve: Bool) {
		lastPoint = nil
		if fullSolve {
			resolve()
		} else if let pending = canvas.takeChange() {
			resolve(region: pending)
		}
		refreshPalette()
		updateUndoState()
		scheduleSave()
		requestFrame()
	}

	private func stamp(from a: SIMD2<Float>, to b: SIMD2<Float>, radius: Float) {
		let brush = currentBrush
		let symmetry = activeSymmetry
		if symmetry == .off {
			canvas.stamp(from: a, to: b, radius: radius, brush: brush)
			return
		}
		// Each reflection of the dab. Where copies overlap (on an axis) they don't build up: within a stroke,
		// every texel is worked out from how it was when the stroke began.
		let size = SIMD2(Float(canvas.width), Float(canvas.height))
		let starts = symmetry.images(of: a, size: size), ends = symmetry.images(of: b, size: size)
		for (s, e) in zip(starts, ends) {
			canvas.stamp(from: s, to: e, radius: radius, brush: brush)
		}
	}

	/// Drops the current stamp, and its reflections, centred on `c` (canvas texels).
	private func placeStamp(at c: SIMD2<Float>) {
		let brush = currentBrush
		let r = brushRadius
		let size = SIMD2(Float(canvas.width), Float(canvas.height))
		for p in activeSymmetry.images(of: c, size: size) {
			canvas.place(stampKind, at: p, radius: r, brush: brush)
		}
	}

	private var currentBrush: PaintCanvas.Brush {
		if tool == .stamp {
			return .paint(color.packed, delta: tipLift, soft: true, meld: tipMeld, keepColor: tipHeightOnly)
		}
		let shape = tipShape
		let soft = shape == .soft, square = shape == .square
		// Solid tips move by whole levels, so flat colour always lands exactly on one and never dithers.
		let steps = soft ? 0 : heightSteps
		if tool == .eraser {
			return .erase(delta: tipLift, steps: steps, soft: soft, square: square)
		}
		return .paint(color.packed, delta: tipLift, steps: steps, soft: soft, square: square, meld: tipMeld, keepColor: tipHeightOnly)
	}

	/// Re-solves the pins: all of them, or just those under `region` (canvas texels).
	private func resolve(region: TexelRect? = nil) {
		let changes = field.solve(canvas: canvas, settings: meta.settings, region: region)
		feedback(changes)
	}

	/// The current tip's outline on the board under a view point, in view points, for the hover cursor.
	/// Projected through the camera, so it's the shape a stroke there would actually paint.
	func tipOutline(at p: CGPoint) -> [CGPoint]? {
		guard let view = viewCamera(), let centre = canvasPoint(p) else { return nil }
		let r = brushRadius
		var ring: [SIMD2<Float>] = []
		if tool == .gradient { return nil }
		if tipShape == .square, tool != .stamp {
			ring = [SIMD2(-r, -r), SIMD2(r, -r), SIMD2(r, r), SIMD2(-r, r)]
		} else {
			for k in 0 ..< 48 {
				let a = Float(k) / 48 * 2 * .pi
				ring.append(SIMD2(cos(a), sin(a)) * r)
			}
		}
		var out: [CGPoint] = []
		for offset in ring {
			guard let p = project(canvas: centre + offset, view: view, z: geometry.maxHeight * 0.5) else { return nil }
			out.append(p)
		}
		return out
	}

	/// The symmetry lines, on screen: pairs of points, or nothing when symmetry is off.
	func symmetryGuides() -> [(CGPoint, CGPoint)] {
		guard let view = viewCamera() else { return [] }
		let size = SIMD2(Float(canvas.width), Float(canvas.height))
		return activeSymmetry.axes(size: size).compactMap { a, b in
			guard let p = project(canvas: a, view: view, z: 0), let q = project(canvas: b, view: view, z: 0) else { return nil }
			return (p, q)
		}
	}

	/// A canvas point (texels) at height `z` above the plate, where it shows in the view.
	private func project(canvas point: SIMD2<Float>, view: ViewCamera, z: Float) -> CGPoint? {
		let w = Float(max(viewFrame.width, 1)), h = Float(max(viewFrame.height, 1))
		let uv = point / SIMD2(Float(canvas.width), Float(canvas.height))
		let world = SIMD3(-geometry.halfW + uv.x * 2 * geometry.halfW, geometry.halfH - uv.y * 2 * geometry.halfH, z)
		let rel = world - view.basis.position
		let depth = simd_dot(rel, view.basis.forward)
		guard depth > 1e-4 else { return nil }
		let ndc = SIMD2(simd_dot(rel, view.basis.right) / (depth * view.basis.tanHalfFov * view.basis.aspect),
		                simd_dot(rel, view.basis.up) / (depth * view.basis.tanHalfFov))
		let full = ndc * view.scale + view.offset
		return CGPoint(x: CGFloat((full.x + 1) / 2 * w), y: CGFloat((1 - full.y) / 2 * h))
	}

	private func feedback(_ changes: PinField.Changes) {
		guard changes.any else { return }
		haptics.pins(changed: changes.risen + changes.fallen)
		sounds.play(risen: changes.risen, fallen: changes.fallen, pan: changes.centroidX)
	}

	private func refreshPalette() {
		let next = BackdropPalette.make(field: field, tone: meta.settings.backdrop, strength: meta.settings.tintStrength)
		if next.differs(from: palette) {
			palette = next
		}
	}

	// MARK: Undo

	func undo() {
		guard !isInteracting, gradientDrag == nil, let step = undoSteps.popLast() else { return }
		if step.paint { _ = canvas.undo() }
		if let g = step.gradients { setGradients(g.before) }
		redoSteps.append(step)
		afterHistoryChange()
	}

	func redo() {
		guard !isInteracting, gradientDrag == nil, let step = redoSteps.popLast() else { return }
		if step.paint { _ = canvas.redo() }
		if let g = step.gradients { setGradients(g.after) }
		undoSteps.append(step)
		afterHistoryChange()
	}

	/// Clears paint and gradients, as one step you can undo.
	func clear() {
		let before = meta.settings.gradients
		let painted = canvas.clear()
		setGradients([])
		selectedGradientID = nil
		let step = HistoryStep(paint: painted, gradients: before.isEmpty ? nil : (before, []))
		if step.paint || step.gradients != nil { record(step) }
		afterHistoryChange()
	}

	private func record(_ step: HistoryStep) {
		undoSteps.append(step)
		redoSteps.removeAll()
		if undoSteps.count > 200 { undoSteps.removeFirst(undoSteps.count - 200) }
	}

	private func afterHistoryChange() {
		gradientsNeedSolve = false
		resolve()
		refreshPalette()
		updateUndoState()
		scheduleSave()
		requestFrame()
	}

	private func updateUndoState() {
		canUndo = !undoSteps.isEmpty
		canRedo = !redoSteps.isEmpty
	}

	// MARK: Frames

	/// Called once a frame by the view. Returns true while anything is still moving.
	func advance(dt: Float) -> Bool {
		if gradientsNeedSolve {
			gradientsNeedSolve = false
			resolve()
			// The backdrop follows gradients' colours too, once a change is finished.
			if paletteDue, gradientDrag == nil, sliderBefore == nil {
				paletteDue = false
				refreshPalette()
			}
		}
		var moving = field.step(dt: dt, springs: meta.settings.springs, bounce: meta.settings.bounce)
		if viewFrame.width > 1 {
			if !regionReady {
				regionSpring.snap(regionTarget)
				regionReady = true
			}
			if regionSpring.step(to: regionTarget, dt: dt, response: 0.45, epsilon: 0.2) { moving = true }
		}
		if openSpring.step(to: SIMD4(repeating: presented ? 1 : 0), dt: dt, response: 0.5, epsilon: 0.001) { moving = true }
		if cameraSpring.step(to: SIMD4(camera.yaw, camera.tilt, 0, 0), dt: dt, response: 0.4, epsilon: 0.0005) { moving = true }
		if zoomSpring.step(to: SIMD4(zoom, zoomPan.x, zoomPan.y, 0), dt: dt, response: 0.35, epsilon: 0.0005) { moving = true }
		if !presented, !moving, !dismissedReported {
			dismissedReported = true
			onDismissed()
		}
		return moving
	}

	/// The board shrinks back onto the shelf; `onDismissed` fires when it gets there.
	func dismiss() {
		guard presented else { return }
		presented = false
		onDismissBegan()
		close()
		requestFrame()
	}

	// MARK: Saving

	private func scheduleSave() {
		saveTask?.cancel()
		saveTask = Task { [weak self] in
			try? await Task.sleep(for: .milliseconds(700))
			guard !Task.isCancelled else { return }
			self?.saveNow()
		}
	}

	func saveNow() {
		saveTask?.cancel()
		saveTask = nil
		store.update(meta)
		store.saveCanvas(canvas, for: meta.id)
	}

	/// Leaving the editor: save and refresh the shelf preview.
	func close() {
		guard !closed else { return }
		closed = true
		saveNow()
		store.renderThumbnail(meta.id)
	}

	// MARK: Export

	/// Renders a high-resolution PNG of the board from straight above, on a solid backdrop.
	func exportImage() async -> URL? {
		guard let context = PinRenderContext.shared, !isExporting else { return nil }
		isExporting = true
		defer { isExporting = false }
		let long = 2304
		let size: SIMD2<Int> = switch meta.aspect {
		case .square: SIMD2(2048, 2048)
		case .portrait: SIMD2(long * 2 / 3, long)
		case .landscape: SIMD2(long, long * 2 / 3)
		}
		let backdrop = RGB8(srgb: ColorMath.linearToSRGB(palette.colors.reduce(.zero, +) / Float(palette.colors.count)))
		// Always straight down with the whole frame and some room around it, whatever the view is now.
		let request = StillRenderer.Request(canvas: canvas.copy(), aspect: meta.aspect, settings: meta.settings, camera: OrbitCamera(),
		                                    width: size.x, height: size.y, backdrop: backdrop, margin: SIMD2(0.84, 0.84))
		guard let image = await StillRenderer.render(request, context: context) else { return nil }
		let safeName = meta.name.replacingOccurrences(of: "/", with: "-")
		let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeName).png")
		try? FileManager.default.removeItem(at: url)
		guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return nil }
		CGImageDestinationAddImage(dest, image, nil)
		return CGImageDestinationFinalize(dest) ? url : nil
	}

	// MARK: Gradients

	var gradients: [BoardGradient] { meta.settings.gradients }

	var selectedGradient: BoardGradient? {
		guard let id = selectedGradientID else { return nil }
		return gradients.first { $0.id == id }
	}

	/// Changes gradients without solving straight away (the next frame does, once).
	private func setGradients(_ g: [BoardGradient]) {
		meta.settings.gradients = g
		if let id = selectedGradientID, !g.contains(where: { $0.id == id }) { selectedGradientID = nil }
		gradientsNeedSolve = true
		requestFrame()
	}

	/// Edits the selected gradient from the inspector, as one undoable step.
	func editSelectedGradient(_ change: (inout BoardGradient) -> Void) {
		guard let id = selectedGradientID, let i = gradients.firstIndex(where: { $0.id == id }) else { return }
		let before = gradients
		var g = before
		change(&g[i])
		guard g != before else { return }
		setGradients(g)
		record(HistoryStep(gradients: (before, g)))
		afterGradientEdit()
	}

	/// Inspector sliders: change live while dragging, and record one step when let go.
	@ObservationIgnored private var sliderBefore: [BoardGradient]?

	func dragSelectedGradient(_ change: (inout BoardGradient) -> Void) {
		guard let id = selectedGradientID, let i = gradients.firstIndex(where: { $0.id == id }) else { return }
		if sliderBefore == nil { sliderBefore = gradients }
		var g = gradients
		change(&g[i])
		setGradients(g)
	}

	func endGradientSlider() {
		guard let before = sliderBefore else { return }
		sliderBefore = nil
		if before != gradients {
			record(HistoryStep(gradients: (before, gradients)))
			afterGradientEdit()
		}
	}

	func deleteSelectedGradient() {
		guard let id = selectedGradientID else { return }
		let before = gradients
		setGradients(before.filter { $0.id != id })
		selectedGradientID = nil
		record(HistoryStep(gradients: (before, gradients)))
		afterGradientEdit()
	}

	private func afterGradientEdit() {
		updateUndoState()
		scheduleSave()
		paletteDue = true
		gradientsNeedSolve = true
		requestFrame()
	}

	@ObservationIgnored private var paletteDue = false

	/// Every gradient's handles on screen, for drawing them over the board while the gradient tool is out.
	struct GradientOverlay {
		var start: CGPoint
		var end: CGPoint
		/// A radial gradient's outer edge.
		var ring: [CGPoint]
		var selected: Bool
	}

	func gradientOverlays() -> [GradientOverlay] {
		guard tool == .gradient, presented, let view = viewCamera() else { return [] }
		let size = SIMD2(Float(canvas.width), Float(canvas.height))
		let z = geometry.maxHeight * 0.5
		return gradients.compactMap { g in
			guard let a = project(canvas: g.start * size, view: view, z: z),
			      let b = project(canvas: g.end * size, view: view, z: z) else { return nil }
			var ring: [CGPoint] = []
			if g.kind == .radial {
				let r = simd_distance(g.start * size, g.end * size)
				for k in 0 ... 64 {
					let t = Float(k) / 64 * 2 * .pi
					if let p = project(canvas: g.start * size + SIMD2(cos(t), sin(t)) * r, view: view, z: z) { ring.append(p) }
				}
			}
			return GradientOverlay(start: a, end: b, ring: ring, selected: g.id == selectedGradientID)
		}
	}

	private func gradientTouchBegan(at point: CGPoint, texel: SIMD2<Float>) {
		let size = SIMD2(Float(canvas.width), Float(canvas.height))
		let uv = texel / size
		let before = gradients
		// A handle under the finger? The selected gradient's first, then the topmost.
		let overlays = gradientOverlays()
		var order = Array(gradients.indices.reversed())
		if let sel = selectedGradientID, let i = gradients.firstIndex(where: { $0.id == sel }) {
			order.removeAll { $0 == i }
			order.insert(i, at: 0)
		}
		func near(_ p: CGPoint) -> Bool { hypot(p.x - point.x, p.y - point.y) < 26 }
		if overlays.count == gradients.count {
			for i in order {
				let o = overlays[i], g = gradients[i]
				let mid = CGPoint(x: (o.start.x + o.end.x) / 2, y: (o.start.y + o.end.y) / 2)
				let handle: GradientHandle? = near(o.end) ? .end : near(o.start) ? .start : (g.kind == .linear && near(mid)) ? .middle : nil
				if let handle {
					selectedGradientID = g.id
					gradientDrag = (g.id, handle, uv, before)
					haptics.prepare()
					return
				}
			}
		}
		// Otherwise drag out a new one, from the current colour to none, lifting by the tool's lift.
		var g = BoardGradient()
		g.kind = lastGradientKind
		g.start = uv
		g.end = uv
		g.startColor = color
		g.endColor = nil
		g.startHeight = max(0, tips[.gradient]?.lift ?? 1)
		g.endHeight = 0
		var all = before
		all.append(g)
		setGradients(all)
		selectedGradientID = g.id
		gradientDrag = (g.id, .end, uv, before)
		haptics.prepare()
	}

	private func gradientTouchMoved(at point: CGPoint) {
		guard let drag = gradientDrag, let texel = canvasPoint(point),
		      let i = gradients.firstIndex(where: { $0.id == drag.id }) else { return }
		let size = SIMD2(Float(canvas.width), Float(canvas.height))
		let uv = simd_clamp(texel / size, SIMD2(repeating: -0.25), SIMD2(repeating: 1.25))
		var g = gradients
		switch drag.handle {
		case .start: g[i].start = uv
		case .end: g[i].end = uv
		case .middle:
			let d = uv - drag.grab
			g[i].start += d
			g[i].end += d
			gradientDrag?.grab = uv
		}
		setGradients(g)
	}

	private func gradientTouchEnded() {
		guard let drag = gradientDrag else { return }
		gradientDrag = nil
		var g = gradients
		// A tap that never dragged out: no gradient (and a tap on empty board just deselects).
		if let i = g.firstIndex(where: { $0.id == drag.id }) {
			let size = SIMD2(Float(canvas.width), Float(canvas.height))
			if simd_distance(g[i].start * size, g[i].end * size) < 2, !drag.before.contains(where: { $0.id == drag.id }) {
				g.remove(at: i)
				selectedGradientID = nil
				setGradients(g)
			}
		}
		if g != drag.before {
			record(HistoryStep(gradients: (drag.before, g)))
			haptics.pins(changed: 12)
		}
		afterGradientEdit()
		requestFrame()
	}

	/// The kind new gradients start as: the last one picked in the inspector.
	var lastGradientKind: BoardGradient.Kind = BoardGradient.Kind(rawValue: UserDefaults.standard.string(forKey: "gradientKind") ?? "") ?? .linear {
		didSet { UserDefaults.standard.set(lastGradientKind.rawValue, forKey: "gradientKind") }
	}

	/// How much new gradients lift at their start, 0…1.
	var gradientLift: Float {
		get { max(0, tips[.gradient]?.lift ?? 1) }
		set { tips[.gradient, default: BrushTip.defaults[.gradient]!].lift = simd_clamp(newValue, 0, 1) }
	}

	// MARK: Ripples

	/// Sends a ripple across the cubes from a view point. Only a wave: the art doesn't change.
	func ripple(at point: CGPoint) {
		guard presented, let texel = canvasPoint(point) else { return }
		let uv = texel / SIMD2(Float(canvas.width), Float(canvas.height))
		guard uv.x >= 0, uv.x <= 1, uv.y >= 0, uv.y <= 1 else { return }
		field.ripple(at: uv)
		haptics.pins(changed: 40)
		requestFrame()
	}

	/// R on a keyboard: a ripple from the middle of the board.
	func rippleFromCentre() {
		guard presented else { return }
		field.ripple(at: SIMD2(0.5, 0.5))
		haptics.pins(changed: 40)
		requestFrame()
	}

	// MARK: Photos

	/// Replaces the board with a photo, as one step you can undo. With `heights`, brighter parts stand taller.
	func importPhoto(_ image: CGImage, heights: Bool) {
		guard !isInteracting else { return }
		guard PhotoImport.paint(image, into: canvas, heights: heights) else { return }
		record(HistoryStep(paint: true))
		afterHistoryChange()
	}
}
