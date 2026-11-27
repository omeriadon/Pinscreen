import CoreGraphics
import Foundation
import Observation

/// One pinscreen on the shelf.
nonisolated struct PinscreenMeta: Codable, Identifiable, Equatable, Sendable {
	var id: UUID
	var name: String
	var aspect: BoardAspect
	var created: Date
	var modified: Date
	var settings: PinscreenSettings
}

/// Every pinscreen, kept in UserDefaults.
///
/// Keys: `pinscreen.index` lists the ids in shelf order; `pinscreen.meta.<id>` is the JSON name and
/// settings; `pinscreen.canvas.<id>` is the LZFSE-compressed paint canvas (a few KB to ~100 KB).
/// Undo history is never stored, and thumbnails are re-rendered rather than saved.
@Observable
final class PinscreenStore {
	private(set) var items: [PinscreenMeta] = []
	/// Rendered shelf previews, by id. Rebuilt on launch and after editing.
	var thumbnails: [UUID: CGImage] = [:]

	@ObservationIgnored private let defaults: UserDefaults
	@ObservationIgnored private var canvasCache: [UUID: PaintCanvas] = [:]
	@ObservationIgnored private var thumbnailTask: Task<Void, Never>?
	@ObservationIgnored private var queuedThumbnails: [UUID] = []

	private static let indexKey = "pinscreen.index"
	private static func metaKey(_ id: UUID) -> String { "pinscreen.meta.\(id.uuidString)" }
	private static func canvasKey(_ id: UUID) -> String { "pinscreen.canvas.\(id.uuidString)" }

	init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
		load()
		if items.isEmpty {
			seed()
		}
	}

	// MARK: Reading

	func meta(_ id: UUID) -> PinscreenMeta? {
		items.first { $0.id == id }
	}

	/// The canvas for a pinscreen. The editor paints straight into this instance.
	func canvas(for id: UUID) -> PaintCanvas {
		if let c = canvasCache[id] { return c }
		let aspect = meta(id)?.aspect ?? .square
		let canvas = defaults.data(forKey: Self.canvasKey(id)).flatMap(PaintCanvas.decode) ?? PaintCanvas(aspect: aspect)
		canvasCache[id] = canvas
		return canvas
	}

	// MARK: Writing

	@discardableResult
	/// A new blank board takes the last board's look (cubes, colours, feel), but none of its gradients.
	private static func blankSettings(from last: PinscreenSettings?) -> PinscreenSettings {
		var s = last ?? PinscreenSettings()
		s.gradients = []
		return s
	}

	func create(aspect: BoardAspect, settings: PinscreenSettings? = nil) -> PinscreenMeta {
		let now = Date()
		let meta = PinscreenMeta(
			id: UUID(),
			name: nextName(),
			aspect: aspect,
			created: now,
			modified: now,
			settings: settings ?? Self.blankSettings(from: items.last?.settings)
		)
		let canvas = PaintCanvas(aspect: aspect)
		canvasCache[meta.id] = canvas
		items.append(meta)
		write(meta)
		saveCanvas(canvas, for: meta.id)
		writeIndex()
		renderThumbnail(meta.id)
		return meta
	}

	/// A new board holding a copy of a gallery piece, named after it.
	@discardableResult
	func create(from artwork: GalleryArtwork) -> PinscreenMeta {
		var meta = create(aspect: artwork.aspect, settings: artwork.boardSettings)
		saveCanvas(artwork.makeCanvas(), for: meta.id)
		let taken = Set(items.map(\.name))
		var name = artwork.name, n = 2
		while taken.contains(name) { name = "\(artwork.name) \(n)"; n += 1 }
		rename(meta.id, to: name)
		meta = self.meta(meta.id) ?? meta
		thumbnails[meta.id] = nil
		renderThumbnail(meta.id)
		return meta
	}

	func update(_ meta: PinscreenMeta) {
		guard let i = items.firstIndex(where: { $0.id == meta.id }) else { return }
		var m = meta
		m.modified = Date()
		items[i] = m
		write(m)
	}

	func saveCanvas(_ canvas: PaintCanvas, for id: UUID) {
		canvasCache[id] = canvas
		defaults.set(canvas.encoded(), forKey: Self.canvasKey(id))
	}

	func rename(_ id: UUID, to name: String) {
		guard var m = meta(id) else { return }
		let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
		m.name = trimmed.isEmpty ? m.name : trimmed
		update(m)
	}

	@discardableResult
	func duplicate(_ id: UUID) -> PinscreenMeta? {
		guard let source = meta(id), let index = items.firstIndex(where: { $0.id == id }) else { return nil }
		var copy = source
		copy.id = UUID()
		copy.name = source.name + " copy"
		copy.created = Date()
		copy.modified = Date()
		let canvas = canvas(for: id).copy()
		canvasCache[copy.id] = canvas
		items.insert(copy, at: index + 1)
		write(copy)
		saveCanvas(canvas, for: copy.id)
		writeIndex()
		if let image = thumbnails[id] { thumbnails[copy.id] = image }
		return copy
	}

	func delete(_ id: UUID) {
		items.removeAll { $0.id == id }
		canvasCache[id] = nil
		thumbnails[id] = nil
		defaults.removeObject(forKey: Self.metaKey(id))
		defaults.removeObject(forKey: Self.canvasKey(id))
		writeIndex()
	}

	// MARK: Thumbnails

	func renderMissingThumbnails() {
		for item in items where thumbnails[item.id] == nil {
			renderThumbnail(item.id)
		}
	}

	/// Queues a fresh preview render. Renders run one at a time so the shelf stays smooth.
	func renderThumbnail(_ id: UUID) {
		if !queuedThumbnails.contains(id) { queuedThumbnails.append(id) }
		guard thumbnailTask == nil else { return }
		thumbnailTask = Task { [weak self] in
			while let self, !self.queuedThumbnails.isEmpty {
				let next = self.queuedThumbnails.removeFirst()
				guard let meta = self.meta(next), let context = PinRenderContext.shared else { continue }
				let long = 720
				let size: SIMD2<Int> = switch meta.aspect {
				case .square: SIMD2(long, long)
				case .portrait: SIMD2(long * 2 / 3, long)
				case .landscape: SIMD2(long, long * 2 / 3)
				}
				let request = StillRenderer.Request(
					canvas: self.canvas(for: next).copy(), aspect: meta.aspect, settings: meta.settings,
					camera: OrbitCamera.shelf, width: size.x, height: size.y,
					backdrop: nil, margin: OrbitCamera.shelfMargin
				)
				if let image = await StillRenderer.render(request, context: context) {
					self.thumbnails[next] = image
				}
			}
			self?.thumbnailTask = nil
		}
	}

	// MARK: Private

	private func load() {
		let ids = (defaults.stringArray(forKey: Self.indexKey) ?? []).compactMap(UUID.init(uuidString:))
		let decoder = JSONDecoder()
		items = ids.compactMap { id in
			defaults.data(forKey: Self.metaKey(id)).flatMap { try? decoder.decode(PinscreenMeta.self, from: $0) }
		}
	}

	private func write(_ meta: PinscreenMeta) {
		if let data = try? JSONEncoder().encode(meta) {
			defaults.set(data, forKey: Self.metaKey(meta.id))
		}
	}

	private func writeIndex() {
		defaults.set(items.map(\.id.uuidString), forKey: Self.indexKey)
	}

	private func nextName() -> String {
		var n = items.count + 1
		while items.contains(where: { $0.name == "Pinscreen \(n)" }) { n += 1 }
		return "Pinscreen \(n)"
	}

	/// First launch: one finished piece so the shelf isn't empty, and a blank one to draw on.
	private func seed() {
		let demo = create(aspect: .square)
		let canvas = canvas(for: demo.id)
		DemoArt.paint(canvas)
		saveCanvas(canvas, for: demo.id)
		rename(demo.id, to: "Sunset")

		var light = PinscreenSettings()
		light.unpaintedColor = RGB8(hex: 0xEDEDE8)
		light.plateColor = RGB8(hex: 0xD8D8D4)
		let second = create(aspect: .portrait, settings: light)
		rename(second.id, to: "Blank")
		queuedThumbnails.removeAll { $0 == demo.id }
		renderThumbnail(demo.id)
	}
}
