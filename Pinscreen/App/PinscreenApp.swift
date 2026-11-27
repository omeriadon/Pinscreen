import SwiftUI

@main
struct PinscreenApp: App {
	@State private var store = PinscreenStore()

	init() {
		BlockFont.register()
		PinTips.configure()
	}

	var body: some Scene {
		WindowGroup {
			ShelfView()
				.environment(store)
				.font(.blocks(.body))
		}
	}
}
