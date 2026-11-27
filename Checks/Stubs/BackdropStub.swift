// Stand-in for UI/BackdropView.swift so the app typechecks without fetching ColorfulX.
import SwiftUI
struct BackdropView: View {
	var palette: BackdropPalette
	var motion: Float
	var body: some View { Color.black }
}
