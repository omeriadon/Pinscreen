import SwiftUI

/// Your pinscreens, side by side like objects on a shelf. Swipe between them; tap one to edit it.
struct ShelfView: View {
	@Environment(PinscreenStore.self) private var store
	@State private var focused: UUID?
	/// The open editor, presented over the shelf. Made once per opening, so SwiftUI can't build throwaway copies.
	@State private var editor: EditorModel?
	/// The card whose board the editor is showing in its place (hidden on the shelf meanwhile).
	@State private var hiddenCard: UUID?
	/// Where each card's picture sits on screen, so the board can grow out of it and shrink back.
	/// A plain object, so scrolling updates it without redrawing the shelf.
	@State private var cardFrames = CardFrames()
	/// The shelf's own content fades away while a board is open.
	@State private var shelfHidden = false

	private final class CardFrames {
		var frames: [UUID: CGRect] = [:]
	}
	@State private var showNew = false
	@State private var renaming: PinscreenMeta?
	@State private var newName = ""
	@State private var palettes: [UUID: BackdropPalette] = [:]
	var body: some View {
		ZStack {
			// One backdrop for shelf and editor: it takes the open board's colours.
			BackdropView(palette: editor?.palette ?? focusedPalette, motion: PinscreenSettings().backdropMotion)
				.ignoresSafeArea()

			VStack(spacing: 0) {
				// Plain text sits straight on the dark backdrop, so it stays light whatever the system
				// appearance. Glass, menus and alerts follow the system.
				header
					.environment(\.colorScheme, .dark)
				carousel
				footer
					.environment(\.colorScheme, .dark)
			}
			.opacity(shelfHidden ? 0 : 1)
			.allowsHitTesting(editor == nil)

			if let editor {
				EditorView(model: editor)
					.zIndex(1)
			}
		}
		.onAppear {
			if focused == nil { focused = store.items.first?.id }
			store.renderMissingThumbnails()
		}
		.onChange(of: focused) { _, id in
			if let id { loadPalette(id) }
		}
		// On a Mac, a page-sized sheet re-lays itself out until AppKit gives up (an uncaught "more Layout Window
		// passes than there are views" exception), so there it opens as a full-window page instead.
		.sheet(isPresented: Binding(get: { showNew && !Self.onMac }, set: { showNew = $0 })) {
			newBoardSheet
				.presentationSizing(.page)
		}
		.fullScreenCover(isPresented: Binding(get: { showNew && Self.onMac }, set: { showNew = $0 })) {
			newBoardSheet
		}
		.alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
			TextField("Name", text: $newName)
			Button("Cancel", role: .cancel) { renaming = nil }
			Button("Rename") {
				if let r = renaming { store.rename(r.id, to: newName) }
				renaming = nil
			}
		}
	}

	private var focusedPalette: BackdropPalette {
		focused.flatMap { palettes[$0] } ?? .neutral(.dark)
	}

	// MARK: Pieces

	private var header: some View {
		HStack {
			Text("Pinscreen")
				.font(.blocks(.largeTitle))
			Spacer()
			Button {
				showNew = true
			} label: {
				Image(systemName: "plus")
					.font(.title3.weight(.semibold))
					.frame(width: 28, height: 28)
			}
			.buttonStyle(.glass)
			.buttonBorderShape(.circle)
			.accessibilityLabel("New pinscreen")
		}
		.padding(.horizontal, 24)
		.padding(.top, 12)
	}

	private var carousel: some View {
		GeometryReader { geo in
			let cardWidth = min(geo.size.width * 0.74, 520)
			ScrollView(.horizontal) {
				LazyHStack(spacing: 0) {
					ForEach(store.items) { item in
						card(item, width: cardWidth, height: geo.size.height)
							.id(item.id)
					}
					newCard(width: cardWidth, height: geo.size.height)
						.id(Self.newCardID)
				}
				.scrollTargetLayout()
			}
			.scrollTargetBehavior(.viewAligned)
			.scrollPosition(id: $focused, anchor: .center)
			.scrollIndicators(.hidden)
			.contentMargins(.horizontal, (geo.size.width - cardWidth) / 2, for: .scrollContent)
		}
	}

	private static let newCardID = UUID()

	private func card(_ item: PinscreenMeta, width: CGFloat, height: CGFloat) -> some View {
		Button {
			open(item.id)
		} label: {
			ZStack {
				if let image = store.thumbnails[item.id] {
					Image(decorative: image, scale: 1)
						.resizable()
						.aspectRatio(contentMode: .fit)
						.opacity(hiddenCard == item.id ? 0 : 1)
						.transition(.opacity)
				} else {
					ProgressView()
				}
			}
			.frame(width: width, height: height * 0.86)
			.contentShape(Rectangle())
			.onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame in
				cardFrames.frames[item.id] = Self.fit(item.aspect, in: frame)
			}
		}
		.buttonStyle(.plain)
		.frame(width: width, height: height)
		.scrollTransition(.interactive, axis: .horizontal) { content, phase in
			content
				.rotation3DEffect(.degrees(phase.value * -28), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
				.scaleEffect(1 - abs(phase.value) * 0.16)
				.opacity(1 - abs(phase.value) * 0.45)
				.offset(y: abs(phase.value) * 24)
		}
		.contextMenu {
			Button("Rename", systemImage: "pencil") {
				newName = item.name
				renaming = item
			}
			Button("Duplicate", systemImage: "plus.square.on.square") {
				if let copy = store.duplicate(item.id) { focused = copy.id }
			}
			Button("Delete", systemImage: "trash", role: .destructive) {
				store.delete(item.id)
				focused = store.items.first?.id
			}
		}
		.accessibilityLabel(item.name)
		.accessibilityHint("Opens the pinscreen")
	}

	private func newCard(width: CGFloat, height: CGFloat) -> some View {
		Button {
			showNew = true
		} label: {
			VStack(spacing: 14) {
				Image(systemName: "plus")
					.font(.system(size: 40, weight: .light))
				Text("New pinscreen")
					.font(.blocks(.headline))
			}
			.foregroundStyle(.secondary)
			.frame(width: width * 0.7, height: width * 0.7)
			.glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 32))
		}
		.buttonStyle(.plain)
		.frame(width: width, height: height)
		.scrollTransition(.interactive, axis: .horizontal) { content, phase in
			content
				.rotation3DEffect(.degrees(phase.value * -28), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
				.scaleEffect(1 - abs(phase.value) * 0.16)
				.opacity(1 - abs(phase.value) * 0.45)
		}
	}

	private var footer: some View {
		VStack(spacing: 4) {
			if let id = focused, let item = store.meta(id) {
				Text(item.name)
					.font(.blocks(.title2))
				Text("\(item.aspect.title) · \(item.modified.formatted(.relative(presentation: .named)))")
					.font(.blocks(.subheadline))
					.foregroundStyle(.secondary)
			} else {
				Text(" ").font(.blocks(.title2))
				Text(" ").font(.blocks(.subheadline))
			}
		}
		.contentTransition(.numericText())
		.animation(.smooth, value: focused)
		.padding(.bottom, 28)
		.frame(maxWidth: .infinity)
	}

	// MARK: Actions

	private static let onMac = ProcessInfo.processInfo.isiOSAppOnMac

	private var newBoardSheet: some View {
		NewBoardSheet(
			onBlank: { aspect in
				showNew = false
				create(aspect)
			},
			onArtwork: { art in
				showNew = false
				let meta = store.create(from: art)
				focused = meta.id
				open(meta.id)
			},
			onPhoto: { image in
				showNew = false
				createFromPhoto(image)
			}
		)
	}

	private func create(_ aspect: BoardAspect) {
		let meta = store.create(aspect: aspect)
		focused = meta.id
		open(meta.id)
	}

	/// A board shaped like the photo, painted with it, brighter parts standing taller.
	private func createFromPhoto(_ image: CGImage) {
		var settings = PinscreenSettings()
		settings.pinsAcross = 90
		settings.levels = 12
		settings.maxHeight = 2
		let meta = store.create(aspect: PhotoImport.aspect(for: image), settings: settings)
		let canvas = store.canvas(for: meta.id)
		PhotoImport.paint(image, into: canvas, heights: true)
		canvas.clearHistory()
		store.saveCanvas(canvas, for: meta.id)
		store.rename(meta.id, to: "Photo")
		focused = meta.id
		open(meta.id)
	}

	/// Opens a board: the editor draws it exactly where the card's picture is, then grows it to fill the screen.
	private func open(_ id: UUID) {
		guard editor == nil else { return }
		// An off-centre card glides to the middle as the board grows out of it.
		if focused != id { withAnimation(.smooth) { focused = id } }
		let frames = cardFrames
		let model = EditorModel(store: store, id: id, sourceRect: { frames.frames[id] })
		model.onFirstFrame = { hiddenCard = id }
		model.onDismissBegan = {
			withAnimation(.smooth(duration: 0.4)) { shelfHidden = false }
		}
		model.onDismissed = {
			hiddenCard = nil
			editor = nil
			palettes[id] = nil
			loadPalette(id)
		}
		editor = model
		withAnimation(.smooth(duration: 0.4)) { shelfHidden = true }
	}

	/// The thumbnail's rectangle inside its card: the board's shape, fitted.
	private static func fit(_ aspect: BoardAspect, in frame: CGRect) -> CGRect {
		let ratio = CGFloat(aspect.ratio)
		var size = frame.size
		if size.width / max(size.height, 1) > ratio {
			size.width = size.height * ratio
		} else {
			size.height = size.width / ratio
		}
		return CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height)
	}

	/// The backdrop tint for a board, worked out from its canvas the same way the editor does.
	private func loadPalette(_ id: UUID) {
		guard palettes[id] == nil, let meta = store.meta(id) else { return }
		let geometry = BoardGeometry(aspect: meta.aspect, settings: meta.settings)
		let field = PinField(geometry: geometry)
		field.solve(canvas: store.canvas(for: id), settings: meta.settings, instant: true)
		palettes[id] = BackdropPalette.make(field: field, tone: .dark, strength: meta.settings.tintStrength)
	}
}
