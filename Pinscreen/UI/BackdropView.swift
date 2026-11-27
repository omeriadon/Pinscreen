import ColorfulX
import SwiftUI

/// The slowly drifting backdrop behind a board: mostly black (or white), tinted by the board's colours.
/// This is the only file that imports ColorfulX.
struct BackdropView: View {
	var palette: BackdropPalette
	var motion: Float

	var body: some View {
		ColorfulView(
			color: .constant(palette.srgbColors.map { Color(.sRGB, red: Double($0.x), green: Double($0.y), blue: Double($0.z)) }),
			speed: .constant(Double(motion)),
			bias: .constant(0.006),
			noise: .constant(4),
			// Quick enough that flicking along the shelf keeps up with each board.
			transitionSpeed: .constant(5),
			// A slow, soft drift: 30 fps and half resolution are plenty, and leave the GPU to the pins.
			frameLimit: .constant(30),
			renderScale: .constant(0.5)
		)
		.allowsHitTesting(false)
	}
}
