import MetalKit
import SwiftUI
import TipKit
import UIKit
import simd

/// The board of cubes. One finger or Apple Pencil draws; two fingers orbit (on a trackpad: scroll to tilt,
/// twist to turn); pinch zooms (up to 3×) and pans while pinching; a two-finger tap undoes and a three-finger
/// tap redoes. ⌘+, ⌘− and ⌘0 zoom from a keyboard; ⌘-drag moves the board around; M cycles symmetry.
///
/// Apple Pencil: pressure sets the tip size, hovering shows where the tip will land, and double-tap or squeeze
/// do whatever's chosen in Settings (switch to the eraser, or show/hide the palettes). With "Only Draw with
/// Apple Pencil" on, one finger orbits instead of drawing. Tab switches brush and eraser from a keyboard.
struct PinscreenCanvasView: UIViewRepresentable {
	let model: EditorModel

	func makeUIView(context: Context) -> PinMetalView {
		PinMetalView(model: model)
	}

	func updateUIView(_ view: PinMetalView, context: Context) {
		view.wake()
	}

	static func dismantleUIView(_ view: PinMetalView, coordinator: ()) {
		view.isPaused = true
	}
}

final class PinMetalView: MTKView, MTKViewDelegate, UIPencilInteractionDelegate {
	private let model: EditorModel
	private let context: PinRenderContext?
	private var pins: MTLTexture?
	private var pinsGeneration = -1
	private var lastTime: CFTimeInterval = 0
	private var drawingTouch: UITouch?
	/// A ⌘-drag: moves the board around instead of painting.
	private var movingTouch: UITouch?
	private var drewFirstFrame = false
	private var orbitPan: UIPanGestureRecognizer!
	private var pinchZoom: UIPinchGestureRecognizer!
	/// Where the pinch's fingers were last time, to pan with them.
	private var lastPinchCentre: CGPoint?
	/// The tip's outline under a hovering Pencil or pointer.
	private let cursor = CAShapeLayer()
	/// Symmetry lines across the board.
	private let guides = CAShapeLayer()
	/// Gradients' handles, while the gradient tool is out.
	private let handles = CAShapeLayer()
	private let selectedHandles = CAShapeLayer()
	/// Press and hold (a finger, not moving): cancels the dot and sends a ripple instead.
	private var holdTask: Task<Void, Never>?
	private var holdStart = CGPoint.zero
	/// The finger that just made a ripple: if it then moves on, it starts drawing from there.
	private var rippledTouch: UITouch?

	init(model: EditorModel) {
		self.model = model
		context = PinRenderContext.shared
		super.init(frame: .zero, device: context?.device)
		delegate = self
		colorPixelFormat = PinRenderContext.colorFormat
		depthStencilPixelFormat = PinRenderContext.depthFormat
		sampleCount = PinRenderContext.sampleCount
		clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
		clearDepth = 1
		isOpaque = false
		backgroundColor = .clear
		preferredFramesPerSecond = 120
		enableSetNeedsDisplay = false
		isMultipleTouchEnabled = true
		(layer as? CAMetalLayer)?.isOpaque = false

		let orbit = UIPanGestureRecognizer(target: self, action: #selector(orbit(_:)))
		orbit.minimumNumberOfTouches = 2
		orbit.maximumNumberOfTouches = 2
		// Fingers only: Pencil always draws.
		orbit.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
		addGestureRecognizer(orbit)
		orbitPan = orbit
		updatePencilOnly()

		// Pinch zooms (touch screens and trackpads). It can start during an orbit; once it has, the orbit
		// pauses, so a pinch-and-drag pans the zoomed board instead of turning it.
		let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:)))
		pinch.delegate = self
		orbit.delegate = self
		addGestureRecognizer(pinch)
		pinchZoom = pinch

		let hover = UIHoverGestureRecognizer(target: self, action: #selector(hover(_:)))
		addGestureRecognizer(hover)

		let pencil = UIPencilInteraction(delegate: self)
		addInteraction(pencil)

		cursor.fillColor = nil
		cursor.strokeColor = UIColor.white.withAlphaComponent(0.9).cgColor
		cursor.lineWidth = 1.5
		cursor.shadowColor = UIColor.black.cgColor
		cursor.shadowOpacity = 0.6
		cursor.shadowRadius = 1.5
		cursor.shadowOffset = .zero
		cursor.isHidden = true
		guides.fillColor = nil
		guides.strokeColor = UIColor.white.withAlphaComponent(0.55).cgColor
		guides.lineWidth = 1.5
		guides.lineDashPattern = [6, 5]
		guides.shadowColor = UIColor.black.cgColor
		guides.shadowOpacity = 0.5
		guides.shadowRadius = 1
		guides.shadowOffset = .zero
		for l in [handles, selectedHandles] {
			l.fillColor = UIColor.white.withAlphaComponent(0.35).cgColor
			l.strokeColor = UIColor.white.withAlphaComponent(0.9).cgColor
			l.lineWidth = 2
			l.shadowColor = UIColor.black.cgColor
			l.shadowOpacity = 0.6
			l.shadowRadius = 2
			l.shadowOffset = .zero
		}
		handles.strokeColor = UIColor.white.withAlphaComponent(0.6).cgColor
		handles.lineWidth = 1.5
		selectedHandles.fillColor = UIColor.white.cgColor
		layer.addSublayer(guides)
		layer.addSublayer(handles)
		layer.addSublayer(selectedHandles)
		layer.addSublayer(cursor)

		// Trackpad: scroll up and down tilts, a two-finger twist turns.
		let scroll = UIPanGestureRecognizer(target: self, action: #selector(scrollTilt(_:)))
		scroll.allowedScrollTypesMask = .all
		scroll.allowedTouchTypes = []
		addGestureRecognizer(scroll)

		let twist = UIRotationGestureRecognizer(target: self, action: #selector(twist(_:)))
		twist.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
		addGestureRecognizer(twist)

		let undo = UITapGestureRecognizer(target: self, action: #selector(undoTap))
		undo.numberOfTouchesRequired = 2
		addGestureRecognizer(undo)

		let redo = UITapGestureRecognizer(target: self, action: #selector(redoTap))
		redo.numberOfTouchesRequired = 3
		addGestureRecognizer(redo)

		model.requestFrame = { [weak self] in self?.wake() }
	}

	@available(*, unavailable)
	required init(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	func wake() {
		if isPaused {
			lastTime = 0
			isPaused = false
		}
	}

	override func layoutSubviews() {
		super.layoutSubviews()
		model.viewFrame = convert(bounds, to: nil)
		wake()
	}

	override func didMoveToWindow() {
		super.didMoveToWindow()
		model.viewFrame = convert(bounds, to: nil)
		updatePencilOnly()
		if window != nil {
			DispatchQueue.main.async { [weak self] in _ = self?.becomeFirstResponder() }
		}
	}

	/// "Only Draw with Apple Pencil" (Settings › Apple Pencil): one finger moves the camera instead.
	private func updatePencilOnly() {
		orbitPan.minimumNumberOfTouches = UIPencilInteraction.prefersPencilOnlyDrawing ? 1 : 2
	}

	// MARK: Keyboard

	override var canBecomeFirstResponder: Bool { true }

	override var keyCommands: [UIKeyCommand]? {
		let tab = UIKeyCommand(title: "Switch Brush and Eraser", action: #selector(switchTool), input: "\t")
		// Tab otherwise moves keyboard focus between controls.
		tab.wantsPriorityOverSystemBehavior = true
		let brush = UIKeyCommand(title: "Brush", action: #selector(chooseBrush), input: "b")
		let eraser = UIKeyCommand(title: "Eraser", action: #selector(chooseEraser), input: "e")
		let symmetry = UIKeyCommand(title: "Cycle Symmetry", action: #selector(cycleSymmetry), input: "m")
		let zoomInCmd = UIKeyCommand(title: "Zoom In", action: #selector(zoomInKey), input: "=", modifierFlags: .command)
		let zoomInPlus = UIKeyCommand(title: "Zoom In", action: #selector(zoomInKey), input: "+", modifierFlags: .command)
		zoomInPlus.attributes = .hidden
		let zoomOutCmd = UIKeyCommand(title: "Zoom Out", action: #selector(zoomOutKey), input: "-", modifierFlags: .command)
		let actualSize = UIKeyCommand(title: "Whole Board", action: #selector(resetZoomKey), input: "0", modifierFlags: .command)
		let stamp = UIKeyCommand(title: "Stamp", action: #selector(chooseStamp), input: "s")
		let gradient = UIKeyCommand(title: "Gradient", action: #selector(chooseGradient), input: "g")
		let ripple = UIKeyCommand(title: "Ripple", action: #selector(rippleKey), input: "r")
		// Ahead of the Mac's Edit menu, which knows nothing about the board's own history.
		let undoKey = UIKeyCommand(title: "Undo", action: #selector(undoTap), input: "z", modifierFlags: .command)
		undoKey.wantsPriorityOverSystemBehavior = true
		let redoKey = UIKeyCommand(title: "Redo", action: #selector(redoTap), input: "z", modifierFlags: [.command, .shift])
		redoKey.wantsPriorityOverSystemBehavior = true
		// ⌘Y, as on Windows, for anyone used to it. Hidden from the menu: ⇧⌘Z is the Mac's redo.
		let redoY = UIKeyCommand(title: "Redo", action: #selector(redoTap), input: "y", modifierFlags: .command)
		redoY.attributes = .hidden
		redoY.wantsPriorityOverSystemBehavior = true
		var commands = [undoKey, redoKey, redoY, tab, brush, eraser, stamp, gradient, symmetry, ripple, zoomInCmd, zoomInPlus, zoomOutCmd, actualSize]
		if model.tool == .gradient, model.selectedGradientID != nil {
			commands.append(UIKeyCommand(title: "Delete Gradient", action: #selector(deleteGradient), input: "\u{8}"))
		}
		return commands
	}

	@objc private func cycleSymmetry() { model.cycleSymmetry() }
	@objc private func zoomInKey() { model.zoom(in: true) }
	@objc private func zoomOutKey() { model.zoom(in: false) }
	@objc private func resetZoomKey() { model.resetZoom() }

	@objc private func switchTool() { model.toggleTool() }
	@objc private func chooseBrush() { model.tool = .brush }
	@objc private func chooseEraser() { model.tool = .eraser }
	@objc private func chooseStamp() { model.tool = .stamp }
	@objc private func chooseGradient() { model.tool = .gradient }
	@objc private func rippleKey() { model.rippleFromCentre() }
	@objc private func deleteGradient() { model.deleteSelectedGradient() }

	// MARK: Apple Pencil

	func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
		perform(UIPencilInteraction.preferredTapAction)
	}

	func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
		guard squeeze.phase == .ended else { return }
		perform(UIPencilInteraction.preferredSqueezeAction)
	}

	/// Does what the person picked for double-tap or squeeze in Settings.
	private func perform(_ action: UIPencilPreferredAction) {
		switch action {
		case .switchEraser, .switchPrevious:
			model.toggleTool()
		case .showColorPalette, .showInkAttributes, .showContextualPalette:
			model.panelsHidden.toggle()
		default:
			// Ignore, or a system shortcut the system runs itself.
			break
		}
	}

	@objc private func hover(_ g: UIHoverGestureRecognizer) {
		// A hovering Pencil has a height above the screen; a pointer doesn't.
		let isPencil = g.zOffset > 0
		guard g.state == .began || g.state == .changed,
		      drawingTouch == nil,
		      !isPencil || UIPencilInteraction.prefersHoverToolPreview,
		      let outline = model.tipOutline(at: g.location(in: self)), outline.count > 2
		else {
			cursor.isHidden = true
			return
		}
		let path = UIBezierPath()
		path.move(to: outline[0])
		for p in outline.dropFirst() { path.addLine(to: p) }
		path.close()
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		cursor.path = path.cgPath
		cursor.lineDashPattern = model.tipShape == .soft ? [4, 4] : nil
		cursor.strokeColor = (model.tool == .eraser ? UIColor.white.withAlphaComponent(0.6) : UIColor.white.withAlphaComponent(0.9)).cgColor
		cursor.isHidden = false
		CATransaction.commit()
	}

	// MARK: Touches

	override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
		if !isFirstResponder { becomeFirstResponder() }
		cursor.isHidden = true
		// Apple Pencil always draws, whatever fingers or palms are doing.
		if drawingTouch == nil, let pencil = touches.first(where: { $0.type == .pencil }) {
			drawingTouch = pencil
			model.touchBegan(sample(pencil))
			return
		}
		if drawingTouch?.type == .pencil { return }

		let all = event?.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled && $0.type != .pencil } ?? touches
		if drawingTouch != nil, all.count > 1 {
			// A second finger: this is an orbit or a tap, not a stroke.
			drawingTouch = nil
			model.touchCancelled()
			return
		}
		guard drawingTouch == nil, movingTouch == nil, all.count == 1, let touch = touches.first else { return }
		// Holding ⌘ (a keyboard on iPad, or the Mac): drag the board around.
		if event?.modifierFlags.contains(.command) == true {
			movingTouch = touch
			return
		}
		// With "Only Draw with Apple Pencil" on, fingers move the camera instead.
		if touch.type == .direct, UIPencilInteraction.prefersPencilOnlyDrawing { return }
		drawingTouch = touch
		model.touchBegan(sample(touch))
		startHold(touch)
	}

	/// A finger held still on the board with the brush or eraser sends a ripple instead of leaving a dot.
	private func startHold(_ touch: UITouch) {
		holdTask?.cancel()
		guard touch.type != .pencil, model.tool == .brush || model.tool == .eraser else { return }
		holdStart = touch.location(in: self)
		holdTask = Task { [weak self] in
			try? await Task.sleep(for: .milliseconds(450))
			guard !Task.isCancelled, let self, let held = self.drawingTouch, held === touch else { return }
			self.drawingTouch = nil
			self.rippledTouch = touch
			self.model.touchCancelled()
			self.model.ripple(at: self.holdStart)
			RippleTip().invalidate(reason: .actionPerformed)
		}
	}

	private func endHold() {
		holdTask?.cancel()
		holdTask = nil
	}

	/// Where a touch is and, for Apple Pencil, how hard it's pressing (about 0…1, light to firm).
	private func sample(_ touch: UITouch) -> StrokeSample {
		let pressure: Float? = touch.type == .pencil && touch.maximumPossibleForce > 0
			? Float(touch.force / max(1, touch.maximumPossibleForce * 0.5))
			: nil
		return StrokeSample(point: touch.location(in: self), pressure: pressure)
	}

	override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
		// Held still long enough to ripple, then moved on: carry on as an ordinary stroke.
		if let touch = rippledTouch, touches.contains(touch) {
			let p = touch.location(in: self)
			if hypot(p.x - holdStart.x, p.y - holdStart.y) > 8 {
				rippledTouch = nil
				drawingTouch = touch
				model.touchBegan(sample(touch))
			}
			return
		}
		if let touch = movingTouch, touches.contains(touch) {
			let now = touch.location(in: self), before = touch.previousLocation(in: self)
			model.moveBoard(by: CGSize(width: now.x - before.x, height: now.y - before.y))
			return
		}
		guard let touch = drawingTouch, touches.contains(touch) else { return }
		if holdTask != nil {
			let p = touch.location(in: self)
			if hypot(p.x - holdStart.x, p.y - holdStart.y) > 8 { endHold() }
		}
		let samples = event?.coalescedTouches(for: touch) ?? [touch]
		model.touchMoved(samples.map(sample))
	}

	override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
		if let touch = rippledTouch, touches.contains(touch) { rippledTouch = nil; return }
		if let touch = movingTouch, touches.contains(touch) { movingTouch = nil; return }
		guard let touch = drawingTouch, touches.contains(touch) else { return }
		endHold()
		drawingTouch = nil
		model.touchEnded()
		if model.tool != .gradient {
			Task { await RippleTip.strokeDrawn.donate() }
		}
	}

	override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
		if let touch = rippledTouch, touches.contains(touch) { rippledTouch = nil; return }
		if let touch = movingTouch, touches.contains(touch) { movingTouch = nil; return }
		guard let touch = drawingTouch, touches.contains(touch) else { return }
		endHold()
		drawingTouch = nil
		model.touchCancelled()
	}

	private func cancelStroke() {
		// Gestures are finger-only, so they never interrupt a Pencil stroke.
		if let touch = drawingTouch, touch.type != .pencil {
			endHold()
			drawingTouch = nil
			model.touchCancelled()
		}
	}

	@objc private func orbit(_ g: UIPanGestureRecognizer) {
		cancelStroke()
		if pinchZoom.state == .began || pinchZoom.state == .changed {
			g.setTranslation(.zero, in: self)
			return
		}
		let t = g.translation(in: self)
		g.setTranslation(.zero, in: self)
		model.orbit(by: CGSize(width: t.x, height: t.y))
		if g.state == .ended { GesturesTip().invalidate(reason: .actionPerformed) }
	}

	@objc private func pinch(_ g: UIPinchGestureRecognizer) {
		cancelStroke()
		let centre = g.location(in: self)
		switch g.state {
		case .began:
			lastPinchCentre = centre
		case .changed:
			let previous = lastPinchCentre ?? centre
			// A trackpad pinch has no finger positions to pan with: just zoom about the pointer.
			let drag = g.numberOfTouches >= 2 ? CGSize(width: centre.x - previous.x, height: centre.y - previous.y) : .zero
			model.pinch(by: g.scale, at: previous, drag: drag)
			g.scale = 1
			lastPinchCentre = centre
		default:
			lastPinchCentre = nil
			model.pinchEnded()
		}
	}

	@objc private func scrollTilt(_ g: UIPanGestureRecognizer) {
		cancelStroke()
		let t = g.translation(in: self)
		g.setTranslation(.zero, in: self)
		model.tilt(by: t.y)
	}

	@objc private func twist(_ g: UIRotationGestureRecognizer) {
		cancelStroke()
		model.twist(by: g.rotation)
		g.rotation = 0
	}

	@objc private func undoTap() { model.undo() }
	@objc private func redoTap() { model.redo() }

	// MARK: Frames

	/// Redrawn with every frame, so the lines follow the camera, zoom and the open/close animation.
	private func updateGuides() {
		let lines = model.symmetryGuides()
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		if lines.isEmpty {
			guides.path = nil
		} else {
			let path = UIBezierPath()
			for (a, b) in lines {
				path.move(to: a)
				path.addLine(to: b)
			}
			guides.path = path.cgPath
		}
		updateHandles()
		CATransaction.commit()
	}

	/// Each gradient: a line between its ends, a dot at each end and (if linear) one in the middle to move it
	/// whole; radial ones also show their outer edge. The selected one is drawn solid.
	private func updateHandles() {
		let overlays = model.gradientOverlays()
		let plain = UIBezierPath(), picked = UIBezierPath()
		for o in overlays {
			let path = o.selected ? picked : plain
			path.move(to: o.start)
			path.addLine(to: o.end)
			if let first = o.ring.first {
				path.move(to: first)
				for p in o.ring.dropFirst() { path.addLine(to: p) }
			}
			let r: CGFloat = o.selected ? 8 : 6
			for (p, size) in [(o.start, r), (o.end, r)] {
				path.move(to: CGPoint(x: p.x + size, y: p.y))
				path.addArc(withCenter: p, radius: size, startAngle: 0, endAngle: 2 * .pi, clockwise: true)
			}
			if o.ring.isEmpty {
				let mid = CGPoint(x: (o.start.x + o.end.x) / 2, y: (o.start.y + o.end.y) / 2)
				path.move(to: CGPoint(x: mid.x + 4, y: mid.y))
				path.addArc(withCenter: mid, radius: 4, startAngle: 0, endAngle: 2 * .pi, clockwise: true)
			}
		}
		handles.path = overlays.isEmpty ? nil : plain.cgPath
		selectedHandles.path = overlays.isEmpty ? nil : picked.cgPath
	}

	func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
		wake()
	}

	func draw(in view: MTKView) {
		guard let context, let pass = currentRenderPassDescriptor, let drawable = currentDrawable else { return }
		let now = CACurrentMediaTime()
		let dt = lastTime == 0 ? 1.0 / 60 : min(now - lastTime, 1.0 / 20)
		lastTime = now
		let animating = model.advance(dt: Float(dt))

		if pins == nil || pinsGeneration != model.fieldGeneration {
			pins = model.field.makeTexture(device: context.device)
			pinsGeneration = model.fieldGeneration
		}
		guard let pins else { return }
		model.field.upload(to: pins)

		guard let placement = model.viewCamera() else { return }
		let uniforms = CubeUniforms(geometry: model.geometry, settings: model.settings, camera: placement.basis,
		                            viewport: (placement.scale, placement.offset))

		guard let cb = context.queue.makeCommandBuffer(), let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { return }
		context.draw(enc, pins: pins, uniforms: uniforms)
		enc.endEncoding()
		cb.present(drawable)
		cb.commit()
		updateGuides()
		if !drewFirstFrame {
			drewFirstFrame = true
			model.onFirstFrame()
		}

		// Nothing moving: stop drawing until something changes (a touch, a setting, the camera).
		if !animating {
			isPaused = true
		}
	}
}

extension PinMetalView: UIGestureRecognizerDelegate {
	/// Orbit and pinch can run together, so a pinch can take over from an orbit that's already started.
	func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
		(g === pinchZoom && other === orbitPan) || (g === orbitPan && other === pinchZoom)
	}
}
