import SwiftUI
import TipKit

/// A few tips for things that are easy to miss. They show one at a time, in this order, and each goes away
/// for good once you've done what it describes (or closed it).
enum PinTips {
	/// Call once at launch.
	static func configure() {
		try? Tips.configure([.displayFrequency(.immediate)])
	}

	/// The order they appear in.
	static func group() -> TipGroup {
		TipGroup(.ordered) {
			GesturesTip()
			LiftTip()
			ToolsTip()
			SymmetryTip()
			RippleTip()
		}
	}
}

struct GesturesTip: Tip {
	var title: Text { Text("Turn, tilt and zoom") }
	var message: Text? {
		Text("Drag with two fingers to turn and tilt the board, and pinch to zoom. Tap with two fingers to undo, or three to redo. With a keyboard, hold ⌘ and drag to move the board.")
	}
	var image: Image? { Image(systemName: "hand.draw") }
}

struct LiftTip: Tip {
	var title: Text { Text("Lift") }
	var message: Text? {
		Text("Slide up to raise the cubes you paint, or down to lower them. In the middle, the brush only changes colour. Double-tap the slider to go back to the middle.")
	}
	var image: Image? { Image(systemName: "arrow.up.and.down") }
}

struct ToolsTip: Tip {
	var title: Text { Text("Stamps and gradients") }
	var message: Text? {
		Text("Stamp drops a shape: drag to place it, then let go. Gradient drags out a fade, and you can change it later by dragging its handles.")
	}
	var image: Image? { Image(systemName: "seal") }
}

struct SymmetryTip: Tip {
	var title: Text { Text("Symmetry") }
	var message: Text? { Text("Mirror every stroke across the board, four ways, or as a kaleidoscope.") }
	var image: Image? { Image(systemName: "square.split.2x1") }
}

struct RippleTip: Tip {
	/// Donated after each stroke: the ripple tip waits until you've drawn a bit.
	static let strokeDrawn = Tips.Event(id: "strokeDrawn")

	var title: Text { Text("Make waves") }
	var message: Text? { Text("Press and hold the board to send a ripple through the cubes.") }
	var image: Image? { Image(systemName: "water.waves") }

	var rules: [Rule] {
		#Rule(Self.strokeDrawn) { $0.donations.count >= 4 }
	}
}
