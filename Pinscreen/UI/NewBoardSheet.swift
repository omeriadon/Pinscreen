import PhotosUI
import SwiftUI

/// "New pinscreen": a blank board in any shape, one made from a photo, or a copy of a piece from the gallery.
struct NewBoardSheet: View {
	var onBlank: (BoardAspect) -> Void
	var onArtwork: (GalleryArtwork) -> Void
	var onPhoto: (CGImage) -> Void
	@Environment(\.dismiss) private var dismiss
	@State private var previews = GalleryPreviews()
	@State private var photoItem: PhotosPickerItem?
	@State private var loadingPhoto = false
	@State private var choosingPhoto = false

	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(alignment: .leading, spacing: 28) {
					section("Blank") {
						HStack(spacing: 12) {
							ForEach(BoardAspect.allCases) { aspect in
								Button { onBlank(aspect) } label: { blankCard(aspect) }
									.buttonStyle(.plain)
									.accessibilityLabel("Blank \(aspect.title.lowercased()) board")
							}
							// The board takes the photo's shape, colours and (by brightness) heights.
							Button { choosingPhoto = true } label: { photoCard }
							.buttonStyle(.plain)
							.disabled(loadingPhoto)
							.accessibilityLabel("Board from a photo")
						}
					}
					section("Gallery") {
						LazyVGrid(columns: [GridItem(.adaptive(minimum: 260, maximum: 400), spacing: 20)], spacing: 26) {
							ForEach(Gallery.all) { art in
								Button { onArtwork(art) } label: { artworkCard(art) }
									.buttonStyle(.plain)
									.accessibilityLabel(art.name)
									.accessibilityHint(art.note)
							}
						}
					}
				}
				.padding(20)
			}
			.font(.blocks(.body))
			.toolbar {
				ToolbarItem(placement: .principal) {
					Text("New Pinscreen").font(.blocks(.headline))
				}
				ToolbarItem(placement: .topBarTrailing) {
					Button(role: .close) { dismiss() }
				}
			}
			.navigationBarTitleDisplayMode(.inline)
		}
		.task { await previews.renderAll() }
		.photosPicker(isPresented: $choosingPhoto, selection: $photoItem, matching: .images, photoLibrary: .shared())
		.onChange(of: photoItem) {
			guard let item = photoItem else { return }
			photoItem = nil
			loadingPhoto = true
			Task {
				defer { loadingPhoto = false }
				guard let data = try? await item.loadTransferable(type: Data.self),
				      let image = PhotoImport.image(from: data) else { return }
				onPhoto(image)
			}
		}
	}

	private var photoCard: some View {
		VStack(spacing: 8) {
			ZStack {
				RoundedRectangle(cornerRadius: 18).fill(.primary.opacity(0.06))
				if loadingPhoto {
					ProgressView()
				} else {
					Image(systemName: "photo.on.rectangle")
						.font(.system(size: 30, weight: .semibold))
						.foregroundStyle(.secondary)
				}
			}
			.frame(height: 96)
			Text("Photo")
				.font(.blocks(.subheadline))
				.foregroundStyle(.secondary)
		}
		.frame(maxWidth: .infinity)
	}

	private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
		VStack(alignment: .leading, spacing: 12) {
			Text(title)
				.font(.blocks(.title3))
			content()
		}
	}

	private func blankCard(_ aspect: BoardAspect) -> some View {
		VStack(spacing: 8) {
			ZStack {
				RoundedRectangle(cornerRadius: 18).fill(.primary.opacity(0.06))
				RoundedRectangle(cornerRadius: 6)
					.strokeBorder(.primary.opacity(0.5), style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
					.aspectRatio(CGFloat(aspect.ratio), contentMode: .fit)
					.padding(18)
			}
			.frame(height: 96)
			Text(aspect.title)
				.font(.blocks(.subheadline))
				.foregroundStyle(.secondary)
		}
		.frame(maxWidth: .infinity)
	}

	private func artworkCard(_ art: GalleryArtwork) -> some View {
		VStack(alignment: .leading, spacing: 6) {
			ZStack {
				RoundedRectangle(cornerRadius: 22)
					.fill(Color(white: 0.36)) // about the editor's backdrop grey (11% linear), so pieces look as they will
				if let image = previews.images[art.id] {
					Image(decorative: image, scale: 2)
						.resizable()
						.scaledToFit()
						.padding(6)
						.transition(.opacity)
				} else {
					ProgressView()
				}
			}
			.aspectRatio(1, contentMode: .fit)
			.clipShape(RoundedRectangle(cornerRadius: 22))
			.animation(.smooth, value: previews.images[art.id] != nil)
			Text(art.name)
				.font(.blocks(.headline))
			Text(art.note)
				.font(.blocks(.caption))
				.foregroundStyle(.secondary)
				.lineLimit(1)
		}
	}
}

/// Gallery previews, rendered once per app run, one at a time.
@Observable
final class GalleryPreviews {
	private(set) var images: [String: CGImage] = [:]
	private static var cache: [String: CGImage] = [:]

	func renderAll() async {
		images = Self.cache
		guard let context = PinRenderContext.shared else { return }
		for art in Gallery.all where Self.cache[art.id] == nil {
			let request = StillRenderer.Request(
				canvas: art.makeCanvas(), aspect: art.aspect, settings: art.boardSettings,
				camera: OrbitCamera.shelf, width: 800, height: 800,
				backdrop: nil, margin: OrbitCamera.shelfMargin
			)
			guard let image = await StillRenderer.render(request, context: context) else { continue }
			Self.cache[art.id] = image
			images[art.id] = image
		}
	}
}
