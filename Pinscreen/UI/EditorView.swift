import PhotosUI
import SwiftUI
import TipKit

/// One pinscreen, full screen: the board of cubes with glass controls around it.
/// It opens out of its shelf card and shrinks back into it; the model drives the board's half of that.
/// The backdrop behind it belongs to the shelf, which shows this board's colours while it's open.
///
/// Brush controls sit on the left and colours on the right, always in reach. Settings are a glass panel:
/// on the right on wide screens, with the board gliding into the space left of it, or along the bottom on
/// narrow ones, with the board above. You can keep drawing either way.
struct EditorView: View {
	@Bindable var model: EditorModel
	@State private var showSettings = false
	@Environment(\.horizontalSizeClass) private var horizontalSize
	@Environment(\.verticalSizeClass) private var verticalSize
	@State private var renaming = false
	@State private var newName = ""
	@State private var exported: ExportedImage?
	@State private var confirmClear = false
	/// Controls: faded in after opening, out before closing.
	@State private var chrome = false
	@State private var controlsFrame = CGRect.zero
	@State private var panelFrame = CGRect.zero
	/// The list of palettes beside the colour rail.
	@State private var showPalettes = false
	@State private var tips = PinTips.group()
	@State private var choosingPhoto = false
	@State private var photoItem: PhotosPickerItem?
	/// A picked photo, waiting for "colours only" or "colours and heights".
	@State private var pendingPhoto: CGImage?
	/// Only shown if an export takes a noticeable moment.
	@State private var showExporting = false

	private var wide: Bool { horizontalSize == .regular }

	var body: some View {
		ZStack {
			PinscreenCanvasView(model: model)
				.ignoresSafeArea()
			controls
				.opacity(chrome ? 1 : 0)
				.allowsHitTesting(chrome)
				.onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame in
					controlsFrame = frame
					updateRegion()
				}
		}
		.statusBarHidden(true)
		.onChange(of: showSettings) { updateRegion() }
		.onChange(of: panelFrame) { updateRegion() }
		.onChange(of: horizontalSize) { updateRegion() }
		.onAppear {
			// There's room to keep the palette list open beside the rail on wide screens.
			if wide { showPalettes = true }
			withAnimation(.smooth(duration: 0.45).delay(0.12)) { chrome = true }
		}
		.sheet(item: $exported) { item in
			ShareSheet(url: item.url)
				.presentationDetents([.medium, .large])
		}
		.alert("Rename Board", isPresented: $renaming) {
			// The app-wide block font would otherwise leak into the alert's text field.
			TextField("Name", text: $newName)
				.font(.body)
				.textInputAutocapitalization(.words)
				.submitLabel(.done)
			Button("Cancel", role: .cancel) {}
			Button("Rename") { model.rename(to: newName) }
				.disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
		} message: {
			Text("Enter a new name for this board.")
		}
		.confirmationDialog("Clear this board?", isPresented: $confirmClear, titleVisibility: .visible) {
			Button("Clear", role: .destructive) { model.clear() }
		} message: {
			Text("You can undo this.")
		}
		.photosPicker(isPresented: $choosingPhoto, selection: $photoItem, matching: .images, photoLibrary: .shared())
		.onChange(of: photoItem) {
			guard let item = photoItem else { return }
			photoItem = nil
			Task {
				guard let data = try? await item.loadTransferable(type: Data.self) else { return }
				pendingPhoto = PhotoImport.image(from: data)
			}
		}
		.confirmationDialog("Use this photo for", isPresented: Binding(get: { pendingPhoto != nil }, set: { if !$0 { pendingPhoto = nil } }),
		                    titleVisibility: .visible) {
			Button("Colours and Heights") { importPending(heights: true) }
			Button("Colours Only") { importPending(heights: false) }
			Button("Cancel", role: .cancel) { pendingPhoto = nil }
		} message: {
			Text("It replaces what's on the board. You can undo this.")
		}
		.overlay {
			if showExporting {
				ExportingOverlay()
					.transition(.opacity)
			}
		}
		.onChange(of: model.isExporting) {
			if model.isExporting {
				// Quick exports show nothing; only a slow one gets the overlay.
				Task {
					try? await Task.sleep(for: .milliseconds(350))
					if model.isExporting { withAnimation(.smooth(duration: 0.25)) { showExporting = true } }
				}
			} else {
				withAnimation(.smooth(duration: 0.25)) { showExporting = false }
			}
		}
		.onDisappear { model.close() }
	}

	private func importPending(heights: Bool) {
		guard let image = pendingPhoto else { return }
		pendingPhoto = nil
		model.importPhoto(image, heights: heights)
	}

	/// Where the board should sit: left of the settings panel, above it on narrow screens, or everywhere.
	private func updateRegion() {
		guard controlsFrame.width > 1 else { return }
		var r = controlsFrame
		if showSettings, panelFrame.width > 1 {
			if wide {
				r.size.width = max(200, panelFrame.minX - 12 - r.minX)
			} else {
				r.size.height = max(120, panelFrame.minY - 8 - r.minY)
			}
		}
		model.visibleRegion = r
	}

	private func close() {
		withAnimation(.smooth(duration: 0.3)) {
			chrome = false
			showSettings = false
		}
		model.dismiss()
	}

	private func toggleSettings() {
		withAnimation(.smooth(duration: 0.4)) { showSettings.toggle() }
	}

	/// On narrow screens the settings panel takes the bottom, so the bottom bar and side panels make way.
	private var settingsCoverBottom: Bool { showSettings && !wide }

	private var controls: some View {
		ZStack {
			VStack {
				topBar
				Spacer()
				if !settingsCoverBottom {
					// Tips sit here, never over the controls, so they never catch a click meant for a button.
					if let tip = tips.currentTip {
						TipView(tip)
							.frame(maxWidth: 420)
							.tipBackground(.regularMaterial)
							.transition(.opacity)
					}
					bottomBar
						.transition(.move(edge: .bottom).combined(with: .opacity))
				}
			}
			.padding(.horizontal, 16)
			.padding(.vertical, 8)

			if !model.panelsHidden, !settingsCoverBottom {
				HStack {
					brushPanel
					Spacer()
					if !(showSettings && wide) {
						colourRail
							.transition(.move(edge: .trailing).combined(with: .opacity))
					}
				}
				.padding(.horizontal, 12)
				.transition(.opacity)
			}

			if showSettings {
				settingsPanel
			}
		}
		.animation(.smooth(duration: 0.3), value: model.panelsHidden)
		.animation(.snappy, value: model.isZoomedOrMoved)
	}

	// MARK: Settings panel

	private var settingsPanel: some View {
		let panel = SettingsPanel(model: model, onDone: toggleSettings)
			.onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { panelFrame = $0 }
		return Group {
			if wide {
				HStack {
					Spacer()
					panel.frame(width: 360)
				}
				.padding(.top, 64)
				.padding(.bottom, 8)
				.padding(.trailing, 12)
				.transition(.move(edge: .trailing).combined(with: .opacity))
			} else {
				VStack {
					Spacer()
					panel.containerRelativeFrame(.vertical) { h, _ in h * 0.48 }
				}
				.padding(.horizontal, 8)
				.padding(.bottom, 4)
				.transition(.move(edge: .bottom).combined(with: .opacity))
			}
		}
	}

	// MARK: Top

	private var topBar: some View {
		HStack(spacing: 10) {
			Button(action: close) {
				BarIcon("chevron.left")
			}
			.buttonStyle(.glass)
			.buttonBorderShape(.circle)
			.accessibilityLabel("Back to shelf")

			Button {
				newName = model.name
				renaming = true
			} label: {
				Text(model.name)
					.font(.blocks(.headline))
					.lineLimit(1)
					.frame(height: BarIcon.size)
					.padding(.horizontal, 4)
			}
			.buttonStyle(.glass)
			.buttonBorderShape(.capsule)
			.accessibilityHint("Renames the board")

			Spacer()

			// Only while zoomed: how far, and a tap back to the whole board.
			if model.isZoomedOrMoved {
				Button { model.resetZoom() } label: {
					Text(model.zoom > 1.01 ? String(format: "%.1f×", model.zoom) : "Fit")
						.font(.blocks(.subheadline))
						.monospacedDigit()
						.frame(height: BarIcon.size)
						.padding(.horizontal, 2)
				}
				.buttonStyle(.glass)
				.buttonBorderShape(.capsule)
				.accessibilityLabel("Zoomed \(String(format: "%.1f", model.zoom)) times")
				.accessibilityHint("Shows the whole board")
				.transition(.scale.combined(with: .opacity))
			}

			GlassEffectContainer(spacing: 8) {
				HStack(spacing: 8) {
					Button { model.undo() } label: { BarIcon("arrow.uturn.backward") }
						.keyboardShortcut("z", modifiers: .command)
						.disabled(!model.canUndo)
						.accessibilityLabel("Undo")
					Button { model.redo() } label: { BarIcon("arrow.uturn.forward") }
						.keyboardShortcut("z", modifiers: [.command, .shift])
						.disabled(!model.canRedo)
						.accessibilityLabel("Redo")
					Button {
						model.toggleView()
					} label: {
						BarIcon(model.isTopDown ? "view.3d" : "square.dashed")
					}
					.accessibilityLabel(model.isTopDown ? "Tilt into 3D" : "Back to top-down")
					Menu {
						Button {
							Task {
								if let url = await model.exportImage() { exported = ExportedImage(url: url) }
							}
						} label: {
							Label("Export image", systemImage: "square.and.arrow.up")
						}
						.disabled(model.isExporting)
						Button { choosingPhoto = true } label: {
							Label("Import photo", systemImage: "photo")
						}
						Button(role: .destructive) { confirmClear = true } label: {
							Label("Clear board", systemImage: "trash")
						}
					} label: {
						BarIcon("ellipsis")
					}
					// Without this a Menu ignores the glass button style and draws a smaller bubble.
					.menuStyle(.button)
					.accessibilityLabel("More")
				}
				.buttonStyle(.glass)
				.buttonBorderShape(.circle)
			}
		}
	}

	// MARK: Bottom

	private var bottomBar: some View {
		GlassEffectContainer(spacing: 10) {
			HStack(spacing: 10) {
				ForEach(Tool.allCases) { tool in
					toolButton(tool)
				}

				Button(action: toggleSettings) {
					BarIcon("slider.horizontal.3")
				}
				.buttonStyle(showSettings ? AnyPrimitiveButtonStyle(.glassProminent) : AnyPrimitiveButtonStyle(.glass))
				.buttonBorderShape(.circle)
				.accessibilityLabel("Board settings")
			}
		}
	}

	/// Symmetry: off, mirror, four ways, or (on square boards) a kaleidoscope, two to a row in the left
	/// panel. M cycles from a keyboard.
	private var symmetryGrid: some View {
		let choices = model.symmetryChoices
		return VStack(spacing: 6) {
			Text("Symmetry")
				.font(.blocks(.caption2))
				.foregroundStyle(.secondary)
			Grid(horizontalSpacing: 4, verticalSpacing: 6) {
				ForEach(Array(stride(from: 0, to: choices.count, by: 2)), id: \.self) { i in
					GridRow {
						symmetryButton(choices[i])
						if i + 1 < choices.count {
							symmetryButton(choices[i + 1])
						} else {
							Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
						}
					}
				}
			}
		}
	}

	private func symmetryButton(_ choice: Symmetry) -> some View {
		let selected = model.activeSymmetry == choice
		return Button {
			withAnimation(.snappy) { model.symmetry = choice }
			if choice != .off { SymmetryTip().invalidate(reason: .actionPerformed) }
		} label: {
			// "Kaleidoscope" is too long for a panel button.
			PanelButtonLabel(symbol: choice.symbol, title: choice == .kaleidoscope ? "Kaleido" : choice.title, on: selected)
		}
		.buttonStyle(.plain)
		.accessibilityLabel("Symmetry: \(choice.title)")
		.accessibilityAddTraits(selected ? .isSelected : [])
	}

	/// The tools are one choice: exactly one is ever selected. Tab (or Pencil double-tap) switches brush and eraser.
	/// Names show where there's room; on narrow screens they're icons. Picking one never changes its width, so
	/// the bar doesn't shift under the pointer between press and release.
	private func toolButton(_ tool: Tool) -> some View {
		let selected = model.tool == tool
		return Button {
			withAnimation(.snappy) { model.tool = tool }
			if tool == .stamp || tool == .gradient { ToolsTip().invalidate(reason: .actionPerformed) }
		} label: {
			Label(tool.title, systemImage: tool.symbol)
				.labelStyle(ToolLabelStyle(showTitle: wide))
				.font(.blocks(.subheadline))
				.frame(minWidth: wide ? nil : BarIcon.size)
				.frame(height: BarIcon.size)
				.padding(.horizontal, wide ? 4 : 0)
		}
		.buttonStyle(selected ? AnyPrimitiveButtonStyle(.glassProminent) : AnyPrimitiveButtonStyle(.glass))
		.buttonBorderShape(.capsule)
		.accessibilityLabel(tool.title)
		.accessibilityAddTraits(selected ? .isSelected : [])
	}

	// MARK: Brush panel

	/// Size, lift and tip for the current tool (each keeps its own), or the gradient inspector.
	@ViewBuilder
	private var brushPanel: some View {
		if model.tool == .gradient {
			gradientPanel
		} else {
			paintPanel
		}
	}

	private var paintPanel: some View {
		let compact = verticalSize == .compact
		let sliderHeight: CGFloat = compact ? 86 : 176
		// Solid tips lift by whole levels; the soft tip by a smooth amount that dithers between them.
		let steps = model.tipShape == .soft ? nil : model.heightSteps
		let content = VStack(spacing: compact ? 10 : 14) {
			if model.tool == .stamp {
				Image(systemName: model.stampKind.symbol)
					.font(.system(size: 12 + CGFloat(model.tipSize) * 22, weight: .semibold))
					.foregroundStyle(model.tipHeightOnly ? Color.primary : model.color.color)
					.frame(width: 44, height: 44)
					.accessibilityHidden(true)
			} else {
				TipPreview(shape: model.tipShape, size: model.tipSize,
				           color: model.tool == .eraser ? nil : (model.tipHeightOnly ? Color.primary.opacity(0.5) : model.color.color))
			}
			HStack(spacing: 0) {
				VStack(spacing: 6) {
					BrushSizeSlider(value: $model.tipSize, height: sliderHeight)
					Image(systemName: "circle.circle")
						.font(.system(size: 12, weight: .semibold))
						.foregroundStyle(.secondary)
						.frame(height: 16)
				}
				VStack(spacing: 6) {
					LiftSlider(value: Binding(get: { model.tipLift }, set: { model.tipLift = $0 }),
					           height: sliderHeight, steps: model.tool == .stamp ? nil : steps,
					           label: model.tool == .eraser ? "Eraser lift" : "Lift")
					Text(LiftSlider.describe(model.tipLift, steps: model.tool == .stamp ? nil : steps))
						.font(.blocks(.caption2))
						.monospacedDigit()
						.foregroundStyle(.secondary)
						.frame(height: 16)
						// Just the number, straight away: no animation while dragging.
						.transaction { $0.animation = nil }
				}
			}
			VStack(spacing: 6) {
				if model.tool == .stamp {
					// Two columns: one would make a tall panel.
					Grid(horizontalSpacing: 4, verticalSpacing: 6) {
						ForEach(0 ..< StampKind.allCases.count / 2, id: \.self) { row in
							GridRow {
								stampButton(StampKind.allCases[row * 2])
								stampButton(StampKind.allCases[row * 2 + 1])
							}
						}
					}
				} else {
					ForEach(TipShape.allCases) { shape in
						tipButton(shape)
					}
				}
				if model.tool != .eraser {
					Divider().frame(width: 28)
					meldButton
						.transition(.opacity)
					heightOnlyButton
						.transition(.opacity)
				}
			}
			Divider().frame(width: 28)
			symmetryGrid
		}
		.padding(.vertical, compact ? 12 : 16)
		.padding(.horizontal, 10)
		.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 32))
		.animation(.snappy, value: model.tool)
		.animation(.snappy, value: model.tipShape)
		.animation(.snappy, value: model.stampKind)
		.animation(.snappy, value: model.activeSymmetry)

		return ViewThatFits(in: .vertical) {
			content
			ScrollView { content }.scrollIndicators(.hidden)
		}
	}

	/// Meld: mix the brush colour into what's there instead of painting over it.
	private var meldButton: some View {
		let on = model.tipMeld
		return Button {
			withAnimation(.snappy) { model.tipMeld.toggle() }
		} label: {
			PanelButtonLabel(symbol: "drop.halffull", title: "Meld", on: on)
		}
		.buttonStyle(.plain)
		.accessibilityLabel("Meld colours")
		.accessibilityHint("Mixes the colour into what's already there instead of painting over it")
		.accessibilityAddTraits(on ? .isSelected : [])
	}

	/// Height only: sculpt without touching colours.
	private var heightOnlyButton: some View {
		let on = model.tipHeightOnly
		return Button {
			withAnimation(.snappy) { model.tipHeightOnly.toggle() }
		} label: {
			PanelButtonLabel(symbol: "mountain.2.fill", title: "Height", on: on)
		}
		.buttonStyle(.plain)
		.accessibilityLabel("Height only")
		.accessibilityHint("Raises and lowers cubes without changing their colours")
		.accessibilityAddTraits(on ? .isSelected : [])
	}

	private func stampButton(_ kind: StampKind) -> some View {
		let selected = model.stampKind == kind
		return Button {
			withAnimation(.snappy) { model.stampKind = kind }
		} label: {
			PanelButtonLabel(symbol: kind.symbol, title: kind.title, on: selected)
		}
		.buttonStyle(.plain)
		.accessibilityLabel("\(kind.title) stamp")
		.accessibilityAddTraits(selected ? .isSelected : [])
	}

	// MARK: Gradient inspector

	/// With a gradient picked: its ends' lifts and colours, its kind, and swap and delete. Otherwise, how to
	/// make one and what new ones start as.
	private var gradientPanel: some View {
		let compact = verticalSize == .compact
		let sliderHeight: CGFloat = compact ? 76 : 150
		let content = VStack(spacing: compact ? 10 : 14) {
			if let g = model.selectedGradient {
				GradientSwatch(gradient: g)
				HStack(spacing: 0) {
					gradientSlider("Start", value: g.startHeight, height: sliderHeight) { $0.startHeight = $1 }
					gradientSlider("End", value: g.endHeight, height: sliderHeight) { $0.endHeight = $1 }
				}
				HStack(spacing: 10) {
					gradientColourDot(g.startColor, label: "Start colour") { $0.startColor = $1 }
					gradientColourDot(g.endColor, label: "End colour") { $0.endColor = $1 }
				}
				VStack(spacing: 6) {
					ForEach(BoardGradient.Kind.allCases, id: \.self) { kind in
						Button {
							model.lastGradientKind = kind
							model.editSelectedGradient { $0.kind = kind }
						} label: {
							PanelButtonLabel(symbol: kind.symbol, title: kind.title, on: g.kind == kind)
						}
						.buttonStyle(.plain)
						.accessibilityAddTraits(g.kind == kind ? .isSelected : [])
					}
					Divider().frame(width: 28)
					Button {
						model.editSelectedGradient { g in
							swap(&g.startColor, &g.endColor)
							swap(&g.startHeight, &g.endHeight)
						}
					} label: {
						PanelButtonLabel(symbol: "arrow.up.arrow.down", title: "Swap", on: false)
					}
					.buttonStyle(.plain)
					.accessibilityLabel("Swap ends")
					Button(role: .destructive) {
						withAnimation(.snappy) { model.deleteSelectedGradient() }
					} label: {
						PanelButtonLabel(symbol: "trash", title: "Delete", on: false)
					}
					.buttonStyle(.plain)
					.accessibilityLabel("Delete gradient")
				}
			} else {
				Image(systemName: "hand.draw")
					.font(.system(size: 20, weight: .semibold))
					.foregroundStyle(.secondary)
					.frame(height: 28)
				Text("Drag on the board to add a gradient. Tap a handle to edit one.")
					.font(.blocks(.caption2))
					.foregroundStyle(.secondary)
					.multilineTextAlignment(.center)
					.frame(width: 76)
					.fixedSize(horizontal: false, vertical: true)
				VStack(spacing: 6) {
					BrushSizeSlider(value: $model.gradientLift, height: sliderHeight, label: "New gradient lift")
					Text("Lift").font(.blocks(.caption2)).foregroundStyle(.secondary).frame(height: 16)
				}
				ForEach(BoardGradient.Kind.allCases, id: \.self) { kind in
					Button {
						withAnimation(.snappy) { model.lastGradientKind = kind }
					} label: {
						PanelButtonLabel(symbol: kind.symbol, title: kind.title, on: model.lastGradientKind == kind)
					}
					.buttonStyle(.plain)
					.accessibilityAddTraits(model.lastGradientKind == kind ? .isSelected : [])
				}
			}
		}
		.padding(.vertical, compact ? 12 : 16)
		.padding(.horizontal, 10)
		.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 32))
		.animation(.snappy, value: model.selectedGradientID)

		return ViewThatFits(in: .vertical) {
			content
			ScrollView { content }.scrollIndicators(.hidden)
		}
	}

	private func gradientSlider(_ title: String, value: Float, height: CGFloat,
	                            set: @escaping (inout BoardGradient, Float) -> Void) -> some View {
		VStack(spacing: 6) {
			BrushSizeSlider(value: Binding(get: { value }, set: { v in model.dragSelectedGradient { set(&$0, v) } }),
			                height: height, label: "\(title) lift", onEnded: { model.endGradientSlider() })
			Text(title)
				.font(.blocks(.caption2))
				.foregroundStyle(.secondary)
				.frame(height: 16)
		}
	}

	/// One end's colour: use the current colour, or none, from its menu.
	private func gradientColourDot(_ c: RGB8?, label: String, set: @escaping (inout BoardGradient, RGB8?) -> Void) -> some View {
		Menu {
			Button { model.editSelectedGradient { set(&$0, model.color) } } label: {
				Label("Use Current Colour", systemImage: "paintbrush.pointed")
			}
			Button { model.editSelectedGradient { set(&$0, nil) } } label: {
				Label("No Colour", systemImage: "circle.slash")
			}
		} label: {
			Group {
				if let c {
					Circle().fill(c.color)
						.overlay(Circle().strokeBorder(.primary.opacity(0.25), lineWidth: 1))
				} else {
					Circle().strokeBorder(.primary.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
				}
			}
			.frame(width: 28, height: 28)
			.contentShape(Circle())
		}
		.menuStyle(.button)
		.buttonStyle(.plain)
		.accessibilityLabel(label)
		.accessibilityValue(c == nil ? "None" : "Colour")
	}

	private func tipButton(_ shape: TipShape) -> some View {
		let selected = model.tipShape == shape
		return Button {
			withAnimation(.snappy) { model.tipShape = shape }
		} label: {
			PanelButtonLabel(symbol: shape.symbol, title: shape.title, on: selected)
		}
		.buttonStyle(.plain)
		.accessibilityLabel("\(shape.title) tip")
		.accessibilityAddTraits(selected ? .isSelected : [])
	}

	// MARK: Colours

	/// The palette's swatches, right there on the right edge, with the palette list one tap away.
	/// Picking a colour switches to the brush.
	private var colourRail: some View {
		let compact = verticalSize == .compact
		let custom = model.settings.swatches == SwatchPalette.customID
		let content = VStack(spacing: compact ? 8 : 10) {
			Button {
				withAnimation(.smooth(duration: 0.3)) { showPalettes.toggle() }
			} label: {
				Image(systemName: "swatchpalette")
					.font(.system(size: 17, weight: .semibold))
					.foregroundStyle(showPalettes ? .primary : .secondary)
					.frame(width: 36, height: 36)
					.background(showPalettes ? AnyShapeStyle(.primary.opacity(0.18)) : AnyShapeStyle(.clear), in: Circle())
					.contentShape(Circle())
			}
			.buttonStyle(.plain)
			.accessibilityLabel("Palettes")
			.accessibilityValue(model.railPaletteName)

			ForEach(model.railColors, id: \.self) { c in
				swatch(c, removable: custom)
			}
			if custom {
				Button {
					withAnimation(.snappy) { model.addCustomSwatch(model.color) }
				} label: {
					Image(systemName: "plus")
						.font(.system(size: 14, weight: .bold))
						.frame(width: 32, height: 32)
						.overlay(Circle().strokeBorder(.primary.opacity(0.3), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3])))
						.contentShape(Circle())
				}
				.buttonStyle(.plain)
				.accessibilityLabel("Add the current colour")
			}
			Divider().frame(width: 24)
			// Any other colour, without leaving the board: drag along the rainbow.
			HueStrip(color: model.color, height: compact ? 80 : 130) { picked in
				model.color = picked
				if model.tool == .eraser { model.tool = .brush }
			}
		}
		.padding(.vertical, 14)
		.padding(.horizontal, 10)
		.glassEffect(.regular, in: Capsule())
		.animation(.snappy, value: model.railColors)

		let rail = ViewThatFits(in: .vertical) {
			content
			ScrollView { content }.scrollIndicators(.hidden)
		}
		return HStack(alignment: .center, spacing: 10) {
			if showPalettes {
				paletteList
					// Slide all the way off the screen's edge, past the rail, before it goes.
					.transition(.offset(x: 320))
			}
			rail
		}
	}

	/// Every palette, visible at once: tap one to put it in the rail. "Mine" is your own, and editable:
	/// add the current colour with +, long-press a swatch to remove it.
	private var paletteList: some View {
		let current = model.settings.swatches
		let rows: [(id: String, name: String, colors: [RGB8])] =
			[(SwatchPalette.customID, "Mine", model.customSwatches)] +
			SwatchPalette.all.map { ($0.id, $0.id.capitalized, $0.colors) }
		return ScrollView {
			VStack(alignment: .leading, spacing: 4) {
				ForEach(rows, id: \.id) { row in
					let selected = row.id == current
					Button {
						withAnimation(.snappy) { model.settings.swatches = row.id }
					} label: {
						VStack(alignment: .leading, spacing: 6) {
							Text(row.name)
								.font(.blocks(.caption))
								.foregroundStyle(selected ? .primary : .secondary)
							HStack(spacing: 3) {
								ForEach(Array(row.colors.prefix(8).enumerated()), id: \.offset) { _, c in
									RoundedRectangle(cornerRadius: 3)
										.fill(c.color)
										.frame(width: 16, height: 16)
										.overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.primary.opacity(0.15), lineWidth: 1))
								}
								if row.colors.isEmpty {
									Text("Empty").font(.blocks(.caption2)).foregroundStyle(.tertiary)
								}
							}
						}
						.padding(.horizontal, 10)
						.padding(.vertical, 8)
						.frame(maxWidth: .infinity, alignment: .leading)
						.background(selected ? AnyShapeStyle(.primary.opacity(0.14)) : AnyShapeStyle(.clear),
						            in: RoundedRectangle(cornerRadius: 14))
						.contentShape(RoundedRectangle(cornerRadius: 14))
					}
					.buttonStyle(.plain)
					.accessibilityAddTraits(selected ? .isSelected : [])
				}
			}
			.padding(8)
		}
		.scrollIndicators(.hidden)
		.frame(width: 176)
		.frame(maxHeight: 440)
		.fixedSize(horizontal: false, vertical: true)
		.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22))
		// Slide in and out as one piece, without the glass fading or materialising.
		.glassEffectTransition(.identity)
	}

	private func swatch(_ c: RGB8, removable: Bool) -> some View {
		let selected = model.color == c && model.tool != .eraser
		return Button {
			withAnimation(.snappy) {
				model.color = c
				// Picking a colour puts the eraser down; the stamp and gradient tools keep going with it.
				if model.tool == .eraser { model.tool = .brush }
			}
		} label: {
			Circle()
				.fill(c.color)
				.overlay(Circle().strokeBorder(.primary.opacity(selected ? 0.95 : 0.2), lineWidth: selected ? 3 : 1))
				.frame(width: 32, height: 32)
				.scaleEffect(selected ? 1.12 : 1)
				.contentShape(Circle())
		}
		.buttonStyle(.plain)
		.contextMenu {
			if removable {
				Button(role: .destructive) {
					withAnimation(.snappy) { model.removeCustomSwatch(c) }
				} label: {
					Label("Remove from Mine", systemImage: "minus.circle")
				}
			} else {
				Button {
					model.addCustomSwatch(c)
				} label: {
					Label("Add to Mine", systemImage: "plus.circle")
				}
			}
		}
		.accessibilityLabel("Colour")
		.accessibilityAddTraits(selected ? .isSelected : [])
	}
}

/// A vertical rainbow: drag to pick any hue, bright and fairly saturated. Lives in the colour rail.
struct HueStrip: View {
	var color: RGB8
	var height: CGFloat
	var pick: (RGB8) -> Void

	var body: some View {
		let hues = stride(from: 0.0, through: 1.0, by: 1.0 / 12).map { Color(hue: $0, saturation: 0.85, brightness: 1) }
		GeometryReader { geo in
			Capsule()
				.fill(LinearGradient(colors: hues, startPoint: .top, endPoint: .bottom))
				.overlay(Capsule().strokeBorder(.primary.opacity(0.25), lineWidth: 1))
				.contentShape(Rectangle().inset(by: -10))
				.gesture(
					DragGesture(minimumDistance: 0)
						.onChanged { g in
							let hue = min(max(g.location.y / geo.size.height, 0), 0.999)
							pick(RGB8(Color(hue: hue, saturation: 0.85, brightness: 1)))
						}
				)
		}
		.frame(width: 22, height: height)
		.accessibilityElement()
		.accessibilityLabel("Any colour")
		.accessibilityHint("Drag to pick a hue")
	}
}

/// What the current tip looks like, growing with the size. Soft tips fade out at the edge.
struct TipPreview: View {
	var shape: TipShape
	var size: Float
	/// Nil for the eraser: an outline instead of paint.
	var color: Color?

	var body: some View {
		let d = 10 + CGFloat(size) * 34
		ZStack {
			switch shape {
			case .square:
				fill(Rectangle(), d)
			case .round:
				fill(Circle(), d)
			case .soft:
				if let color {
					Circle()
						.fill(RadialGradient(colors: [color, color.opacity(0)], center: .center, startRadius: 0, endRadius: d * 0.6))
						.frame(width: d * 1.2, height: d * 1.2)
				} else {
					Circle()
						.stroke(.primary.opacity(0.8), style: StrokeStyle(lineWidth: 1.5, dash: [2, 3]))
						.frame(width: d, height: d)
				}
			}
		}
		.frame(width: 44, height: 44)
		.animation(.snappy, value: shape)
		.accessibilityHidden(true)
	}

	@ViewBuilder
	private func fill<S: Shape>(_ s: S, _ d: CGFloat) -> some View {
		if let color {
			s.fill(color).frame(width: d, height: d)
		} else {
			s.stroke(.primary.opacity(0.8), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3])).frame(width: d, height: d)
		}
	}
}

/// An icon with its name under it, for the brush panel's tip and meld buttons.
struct PanelButtonLabel: View {
	let symbol: String
	let title: String
	let on: Bool

	var body: some View {
		VStack(spacing: 2) {
			Image(systemName: symbol)
				.font(.system(size: 17, weight: .semibold))
				.frame(height: 22)
			Text(title)
				.font(.blocks(.caption2))
				.lineLimit(1)
				.fixedSize()
		}
		.foregroundStyle(on ? .primary : .secondary)
		.frame(width: 60, height: 46)
		.background(on ? AnyShapeStyle(.primary.opacity(0.18)) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 14))
		.contentShape(RoundedRectangle(cornerRadius: 14))
	}
}

/// Type-erases the two glass button styles so a button can switch between them.
struct AnyPrimitiveButtonStyle: PrimitiveButtonStyle {
	private let make: (Configuration) -> AnyView

	init<S: PrimitiveButtonStyle>(_ style: S) {
		make = { AnyView(style.makeBody(configuration: $0)) }
	}

	func makeBody(configuration: Configuration) -> some View {
		make(configuration)
	}
}

/// A toolbar glyph in a fixed square, so every round glass button comes out the same size
/// whatever the symbol's own shape.
struct BarIcon: View {
	static let size: CGFloat = 24
	let name: String

	init(_ name: String) { self.name = name }

	var body: some View {
		Image(systemName: name)
			.font(.system(size: 17, weight: .semibold))
			.imageScale(.medium)
			.frame(width: Self.size, height: Self.size)
	}
}

/// A selected gradient at a glance: its colours, start at the top.
struct GradientSwatch: View {
	let gradient: BoardGradient

	var body: some View {
		let a = gradient.startColor?.color ?? Color.primary.opacity(0.08)
		let b = gradient.endColor?.color ?? Color.primary.opacity(0.08)
		RoundedRectangle(cornerRadius: 10)
			.fill(gradient.kind == .linear
				? AnyShapeStyle(LinearGradient(colors: [a, b], startPoint: .top, endPoint: .bottom))
				: AnyShapeStyle(RadialGradient(colors: [a, b], center: .center, startRadius: 0, endRadius: 22)))
			.overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.2), lineWidth: 1))
			.frame(width: 44, height: 44)
			.accessibilityHidden(true)
	}
}

/// Icon and title, or just the icon.
struct ToolLabelStyle: LabelStyle {
	var showTitle: Bool

	func makeBody(configuration: Configuration) -> some View {
		HStack(spacing: 6) {
			configuration.icon
			if showTitle { configuration.title }
		}
	}
}

/// A slow export: a quiet card in the middle until it's done.
struct ExportingOverlay: View {
	var body: some View {
		ZStack {
			Color.black.opacity(0.25).ignoresSafeArea()
			VStack(spacing: 12) {
				ProgressView()
					.controlSize(.large)
				Text("Exporting…")
					.font(.blocks(.headline))
			}
			.padding(28)
			.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24))
		}
		.accessibilityElement(children: .combine)
		.accessibilityLabel("Exporting image")
	}
}
