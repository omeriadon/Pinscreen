import CoreText
import SwiftUI
import UIKit

/// The app's typeface: Stipple's 5x7 block digits, extended to the whole of ASCII (see Checks/make-block-font.py).
/// Registered from the bundle at launch, so it needs no Info.plist entry.
enum BlockFont {
	static let name = "PinscreenBlocks-Regular"

	static func register() {
		if let url = Bundle.main.url(forResource: "PinscreenBlocks", withExtension: "ttf") {
			CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
		}
		// Navigation bar titles are UIKit's, so they need telling separately.
		let bar = UINavigationBar.appearance()
		if let title = UIFont(name: name, size: 17) {
			bar.titleTextAttributes = [.font: UIFontMetrics(forTextStyle: .headline).scaledFont(for: title)]
		}
		if let large = UIFont(name: name, size: 34) {
			bar.largeTitleTextAttributes = [.font: UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: large)]
		}
	}

	/// Sizes for each text style; the font scales with Dynamic Type from there.
	static func size(_ style: Font.TextStyle) -> CGFloat {
		switch style {
		case .largeTitle: 34
		case .title: 28
		case .title2: 22
		case .title3: 20
		case .headline, .body: 17
		case .callout: 16
		case .subheadline: 15
		case .footnote: 13
		case .caption: 12
		case .caption2: 11
		@unknown default: 17
		}
	}
}

extension Font {
	/// The block font at a text style's size. It has one weight, so there's no bold.
	static func blocks(_ style: Font.TextStyle) -> Font {
		.custom(BlockFont.name, size: BlockFont.size(style), relativeTo: style)
	}
}
