import SwiftUI

/// Every setting for one pinscreen, in a glass panel that sits beside (or below) the board.
/// Not a sheet: it's part of the editor's own layout, so the board stays live and moves out of its way.
struct SettingsPanel: View {
	@Bindable var model: EditorModel
	var onDone: () -> Void

	var body: some View {
		NavigationStack {
			Form {
				pins
				colours
				feedback
			}
			.formStyle(.grouped)
			.scrollContentBackground(.hidden)
			.contentMargins(.horizontal, 16, for: .scrollContent)
			.font(.blocks(.body))
			.navigationTitle("Board")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .principal) {
					Text("Board").font(.blocks(.headline))
				}
				ToolbarItem(placement: .topBarTrailing) {
					Button(role: .close, action: onDone)
						.accessibilityLabel("Close settings")
				}
			}
			.containerBackground(.clear, for: .navigation)
		}
		.clipShape(RoundedRectangle(cornerRadius: 30))
		.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 30))
	}

	private var s: Binding<PinscreenSettings> { $model.settings }

	private func percent(_ v: Float) -> String { "\(Int((v * 100).rounded())) %" }

	// MARK: Pins

	private var pins: some View {
		Section {
			SliderRow(title: "Cubes across", value: s.pinsAcross.float,
			          range: Float(PinscreenSettings.pinsAcrossRange.lowerBound) ... Float(PinscreenSettings.pinsAcrossRange.upperBound),
			          format: { "\(Int($0))" }, commitOnRelease: true)
			SliderRow(title: "Cube size", value: s.fill, range: 0.35 ... 0.98, format: percent)
			Toggle("Honeycomb", isOn: s.honeycomb)
			if !model.settings.honeycomb {
				SliderRow(title: "Roundness", value: s.roundness, range: 0 ... 1, format: percent)
			}
			SliderRow(title: "Height", value: s.maxHeight, range: PinscreenSettings.maxHeightRange,
			          format: { String(format: "%.1f× width", $0) })
			SliderRow(title: "Height levels", value: s.levels.float,
			          range: 2 ... Float(PinscreenSettings.maxLevels), format: { "\(Int($0))" }, commitOnRelease: true)
		} header: {
			Text("Cubes")
		} footer: {
			Text("Honeycomb packs hexagonal columns instead of cubes. Brushes lift or lower them between these heights. Solid tips move a whole level at a time; the soft tip goes part way, with a fine dither in between.")
		}
	}

	// MARK: Colours

	private var colours: some View {
		Section {
			ColorPicker("Unpainted cubes", selection: s.unpaintedColor.color, supportsOpacity: false)
			ColorPicker("Base plate", selection: s.plateColor.color, supportsOpacity: false)
		} header: {
			Text("Colours")
		} footer: {
			Text("Palettes live in the colour rail.")
		}
	}

	// MARK: Feedback

	private var feedback: some View {
		Section("Feedback") {
			if !Platform.isMac {
				Toggle("Haptics", isOn: s.haptics)
			}
			Toggle("Pin sounds", isOn: s.sounds)
		}
	}
}
