import CoreGraphics
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers
import simd

/// Renders the demo pinscreen through the real shader and Swift renderer on the Mac and writes PNGs,
/// checks the camera matrix against touch mapping, and times frames. Doesn't touch the app.
/// Usage: run-render-check.sh <output directory>
@main
struct RenderCheck {
	static func main() async {
		let args = CommandLine.arguments
		guard args.count >= 3 else {
			print("usage: check <Shaders.metal> <output dir>")
			exit(2)
		}
		let source = try! String(contentsOfFile: args[1], encoding: .utf8)
		let outDir = URL(fileURLWithPath: args[2])
		try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

		guard let device = MTLCreateSystemDefaultDevice() else { fatalError("no Metal device") }
		let library: MTLLibrary
		do {
			library = try await device.makeLibrary(source: source, options: MTLCompileOptions())
		} catch {
			print("shader compile failed: \(error)")
			exit(1)
		}
		guard let context = PinRenderContext(device: device, library: library) else { fatalError("pipeline failed") }
		print("CubeUniforms stride \(MemoryLayout<CubeUniforms>.stride) (expect 192)")

		checkProjection()

		let canvas = PaintCanvas(aspect: .square)
		DemoArt.paint(canvas)
		let portrait = PaintCanvas(aspect: .portrait)
		DemoArt.paint(portrait)

		let base = PinscreenSettings()
		var light = base
		light.unpaintedColor = RGB8(hex: 0xEDEDE8)
		light.plateColor = RGB8(hex: 0xD8D8D4)
		var tall = base
		tall.levels = 4
		tall.maxHeight = 3
		var round = base
		round.roundness = 0.8
		var roundFine = base
		roundFine.roundness = 0.5
		roundFine.pinsAcross = 140
		var huge = base
		huge.pinsAcross = 500
		var hex = base
		hex.honeycomb = true
		var hexFine = hex
		hexFine.pinsAcross = 120

		// Gradients over a blank board, and stamps.
		var graded = base
		var g1 = BoardGradient()
		g1.start = SIMD2(0.1, 0.1); g1.end = SIMD2(0.9, 0.9)
		g1.startColor = RGB8(hex: 0xFF8A65); g1.endColor = RGB8(hex: 0x5C6BC0)
		g1.startHeight = 0.2; g1.endHeight = 0
		var g2 = BoardGradient()
		g2.kind = .radial
		g2.start = SIMD2(0.65, 0.4); g2.end = SIMD2(0.65, 0.75)
		g2.startColor = RGB8(hex: 0xFFF59D); g2.endColor = nil
		g2.startHeight = 0.8; g2.endHeight = 0
		graded.gradients = [g1, g2]
		let blank = PaintCanvas(aspect: .square)
		let stamped = PaintCanvas(aspect: .square)
		stamped.beginStroke()
		let kinds = StampKind.allCases
		for (k, kind) in kinds.enumerated() {
			let c = SIMD2(Float(k % 3) + 0.5, Float(k / 3) + 0.75) * SIMD2(Float(stamped.width) / 3, Float(stamped.height) / 2.5)
			stamped.place(kind, at: c, radius: Float(stamped.width) * 0.13,
			              brush: .paint(RGB8(hex: [0xEF5350, 0xFFA726, 0x66BB6A, 0x42A5F5, 0xAB47BC, 0xFFEE58][k]).packed))
		}
		stamped.endStroke()
		// Height only: a dome sculpted under existing paint keeps its colours.
		let sculpted = PaintCanvas(aspect: .square)
		DemoArt.paint(sculpted)
		sculpted.beginStroke()
		sculpted.place(.dome, at: SIMD2(Float(sculpted.width) / 2, Float(sculpted.height) / 2), radius: Float(sculpted.width) * 0.3,
		               brush: .paint(0xFF00_00FF, delta: 1, soft: true, keepColor: true))
		sculpted.endStroke()

		let cases: [(String, PaintCanvas, BoardAspect, PinscreenSettings, OrbitCamera, RGB8)] = [
			("topdown", canvas, .square, base, OrbitCamera(), RGB8(hex: 0x4F4F4F)),
			("tilted", canvas, .square, base, OrbitCamera(yaw: 0.35, tilt: 0.85), RGB8(hex: 0x4F4F4F)),
			("low", canvas, .square, tall, OrbitCamera(yaw: -0.5, tilt: 1.15), RGB8(hex: 0x4F4F4F)),
			("light-portrait", portrait, .portrait, light, OrbitCamera(yaw: 0.2, tilt: 0.6), RGB8(hex: 0xD0D0D0)),
			("rounded", canvas, .square, round, OrbitCamera(yaw: 0.35, tilt: 0.85), RGB8(hex: 0x4F4F4F)),
			("rounded-140", canvas, .square, roundFine, OrbitCamera(yaw: -0.3, tilt: 0.9), RGB8(hex: 0x4F4F4F)),
			("across-500", canvas, .square, huge, OrbitCamera(yaw: 0.35, tilt: 0.85), RGB8(hex: 0x4F4F4F)),
			("honeycomb-topdown", canvas, .square, hex, OrbitCamera(), RGB8(hex: 0x4F4F4F)),
			("honeycomb-tilted", canvas, .square, hex, OrbitCamera(yaw: 0.35, tilt: 0.85), RGB8(hex: 0x4F4F4F)),
			("honeycomb-portrait-120", portrait, .portrait, hexFine, OrbitCamera(yaw: -0.3, tilt: 0.7), RGB8(hex: 0x4F4F4F)),
			("gradients", blank, .square, graded, OrbitCamera(yaw: 0.35, tilt: 0.85), RGB8(hex: 0x4F4F4F)),
			("gradients-over-art", canvas, .square, graded, OrbitCamera(yaw: 0.35, tilt: 0.85), RGB8(hex: 0x4F4F4F)),
			("stamps", stamped, .square, tall, OrbitCamera(yaw: 0.35, tilt: 0.85), RGB8(hex: 0x4F4F4F)),
			("height-only", sculpted, .square, base, OrbitCamera(yaw: 0.35, tilt: 0.85), RGB8(hex: 0x4F4F4F)),
		]
		for (name, c, aspect, settings, camera, backdrop) in cases {
			let w = aspect == .portrait ? 600 : 900
			let request = StillRenderer.Request(canvas: c, aspect: aspect, settings: settings, camera: camera,
			                                    width: w, height: 900, backdrop: backdrop)
			guard let image = await StillRenderer.render(request, context: context) else {
				print("\(name): render failed")
				continue
			}
			write(image, outDir.appendingPathComponent("\(name).png"))
			print("\(name) → \(outDir.appendingPathComponent("\(name).png").path)")
		}

		await checkViewport(context: context, canvas: portrait)
		await squareTip(context: context, outDir: outDir)
		await softHills(context: context, outDir: outDir)
		await gallery(context: context, outDir: outDir)
		await timeFrames(context: context, canvas: canvas)
	}

	/// The rasteriser's matrix must put board points exactly where touch mapping (CameraBasis.point) finds them.
	static func checkProjection() {
		let g = BoardGeometry(aspect: .square, settings: PinscreenSettings())
		var worst: Float = 0
		for cam in [OrbitCamera(), OrbitCamera(yaw: 0.35, tilt: 0.85), OrbitCamera(yaw: -1.2, tilt: 1.1)] {
			for aspect: Float in [0.46, 1, 1.5] {
				let basis = cam.basis(geometry: g, aspect: aspect)
				let vp = CubeUniforms(geometry: g, settings: PinscreenSettings(), camera: basis, light: SIMD3(0, 0, 1)).viewProjection
				for ndc in [SIMD2<Float>(0, 0), SIMD2(0.5, -0.3), SIMD2(-0.7, 0.6)] {
					let z = g.maxHeight * 0.5
					// Only points on the board: real geometry never goes past it.
					guard let p = basis.point(ndc: ndc, planeZ: z), abs(p.x) <= g.outerHalfW, abs(p.y) <= g.outerHalfH else { continue }
					let clip = vp * SIMD4(p.x, p.y, z, 1)
					let back = SIMD2(clip.x, clip.y) / clip.w
					worst = max(worst, simd_length(back - ndc))
					let depth = clip.z / clip.w
					if depth < 0 || depth > 1 { print("projection: depth \(depth) out of range") }
				}
			}
		}
		print("projection vs touch mapping: worst error \(worst) NDC \(worst < 1e-4 ? "OK" : "MISMATCH")")
	}

	/// The editor opens by drawing the board inside the shelf card's rectangle of a full-screen view. That has to
	/// match the thumbnail (a standalone render of the same size) pixel for pixel, or the handoff would jump.
	static func checkViewport(context: PinRenderContext, canvas: PaintCanvas) async {
		let viewW = 1000, viewH = 1400
		let region = (x: 310, y: 420, w: 400, h: 600) // a 2:3 card
		var settings = PinscreenSettings()
		settings.pinsAcross = 30
		let thumb = StillRenderer.Request(canvas: canvas, aspect: .portrait, settings: settings, camera: OrbitCamera.shelf,
		                                  width: region.w, height: region.h, backdrop: nil, margin: OrbitCamera.shelfMargin)
		let scale = SIMD2(Float(region.w) / Float(viewW), Float(region.h) / Float(viewH))
		let offset = SIMD2(Float(2 * region.x + region.w) / Float(viewW) - 1, 1 - Float(2 * region.y + region.h) / Float(viewH))
		var full = thumb
		full.width = viewW
		full.height = viewH
		full.viewport = (scale, offset)
		full.cameraAspect = Float(region.w) / Float(region.h)
		guard let a = await StillRenderer.render(thumb, context: context), let b = await StillRenderer.render(full, context: context),
		      let crop = b.cropping(to: CGRect(x: region.x, y: region.y, width: region.w, height: region.h)) else {
			print("viewport: render failed")
			return
		}
		let pa = pixels(a), pb = pixels(crop)
		var worst = 0, off = 0
		for i in 0 ..< min(pa.count, pb.count) {
			let d = abs(Int(pa[i]) - Int(pb[i]))
			worst = max(worst, d)
			if d > 8 { off += 1 }
		}
		print("viewport vs thumbnail: \(off) of \(pa.count) channel values differ by >8, worst \(worst) \(off * 1000 < pa.count ? "OK" : "MISMATCH")")
	}

	static func pixels(_ image: CGImage) -> [UInt8] {
		var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
		let ctx = CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
		                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
		ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
		return bytes
	}

	/// A diagonal and a straight stroke with the square tip, top-down.
	static func squareTip(context: PinRenderContext, outDir: URL) async {
		let c = PaintCanvas(aspect: .square)
		c.beginStroke()
		c.stamp(from: SIMD2(80, 80), to: SIMD2(400, 300), radius: 30, brush: .paint(RGB8(hex: 0xFF3B30).packed, square: true))
		c.stamp(from: SIMD2(100, 440), to: SIMD2(420, 440), radius: 22, brush: .paint(RGB8(hex: 0x0A84FF).packed, square: true))
		c.stamp(from: SIMD2(440, 100), to: SIMD2(440, 100), radius: 40, brush: .paint(RGB8(hex: 0xFFCC00).packed))
		c.endStroke()
		let r = StillRenderer.Request(canvas: c, aspect: .square, settings: PinscreenSettings(), camera: OrbitCamera(),
		                              width: 700, height: 700, backdrop: RGB8(hex: 0x4F4F4F))
		if let image = await StillRenderer.render(r, context: context) {
			write(image, outDir.appendingPathComponent("square-tip.png"))
			print("square-tip → \(outDir.appendingPathComponent("square-tip.png").path)")
		}
	}

	/// Soft hills over bare board and over a solid plateau, a soft-eraser pit, and solid squares at two
	/// heights, tilted, so the in-between heights and their dither show.
	/// Every gallery piece, as the shelf shows it, over the editor's backdrop grey.
	static func gallery(context: PinRenderContext, outDir: URL) async {
		for art in Gallery.all {
			let r = StillRenderer.Request(canvas: art.makeCanvas(), aspect: art.aspect, settings: art.boardSettings,
			                              camera: OrbitCamera.shelf, width: 600, height: 600,
			                              backdrop: RGB8(hex: 0x4F4F4F), margin: OrbitCamera.shelfMargin)
			if let image = await StillRenderer.render(r, context: context) {
				write(image, outDir.appendingPathComponent("gallery-\(art.id).png"))
			} else {
				print("gallery \(art.id): render failed")
			}
		}
		print("gallery → \(outDir.path)/gallery-*.png")
	}

	static func softHills(context: PinRenderContext, outDir: URL) async {
		let c = PaintCanvas(aspect: .square)
		func stroke(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ radius: Float, _ brush: PaintCanvas.Brush) {
			c.beginStroke()
			c.stamp(from: a, to: b, radius: radius, brush: brush)
			c.endStroke()
		}
		// A solid plateau at half height (level 2 of 4), and a full-height block.
		stroke(SIMD2(60, 300), SIMD2(460, 300), 140, .paint(RGB8(hex: 0x0A84FF).packed, delta: 0.5, steps: 4, square: true))
		stroke(SIMD2(420, 60), SIMD2(470, 60), 30, .paint(RGB8(hex: 0xBF5AF2).packed, square: true))
		// Soft hills: one on bare board, two rising out of the plateau.
		stroke(SIMD2(140, 120), SIMD2(150, 130), 120, .paint(RGB8(hex: 0xFF9500).packed, soft: true))
		stroke(SIMD2(360, 230), SIMD2(380, 250), 100, .paint(RGB8(hex: 0xFFCC00).packed, delta: 1, soft: true))
		stroke(SIMD2(110, 420), SIMD2(260, 420), 70, .paint(RGB8(hex: 0x34C759).packed, delta: 0.85, soft: true))
		// A soft-eraser pit in the plateau.
		stroke(SIMD2(330, 380), SIMD2(330, 380), 90, .erase(delta: -1, soft: true))
		var s = PinscreenSettings()
		s.pinsAcross = 56
		s.maxHeight = 2.4
		let r = StillRenderer.Request(canvas: c, aspect: .square, settings: s, camera: OrbitCamera(yaw: -0.4, tilt: 0.95),
		                              width: 900, height: 700, backdrop: RGB8(hex: 0x4F4F4F))
		if let image = await StillRenderer.render(r, context: context) {
			write(image, outDir.appendingPathComponent("soft-hills.png"))
			print("soft-hills → \(outDir.appendingPathComponent("soft-hills.png").path)")
		}
	}

	/// Live-view cost at a phone-sized drawable (1179×2556) and at a Mac-window size, everything redrawn each frame.
	static func timeFrames(context: PinRenderContext, canvas: PaintCanvas) async {
		for (label, w, h, across, roundness) in [("iPhone-size 1179×2556, 40 across", 1179, 2556, 40, Float(0)),
		                                         ("iPhone-size 1179×2556, 120 across", 1179, 2556, 120, 0),
		                                         ("iPhone-size 1179×2556, 500 across", 1179, 2556, 500, 0),
		                                         ("iPhone-size, 40 across, rounded", 1179, 2556, 40, 0.8),
		                                         ("iPhone-size, 120 across, rounded", 1179, 2556, 120, 0.8),
		                                         ("iPhone-size, 500 across, rounded", 1179, 2556, 500, 0.8),
		                                         ("iPhone-size, 120 across, honeycomb", 1179, 2556, 120, -1),
		                                         ("iPhone-size, 500 across, honeycomb", 1179, 2556, 500, -1),
		                                         ("Mac 2560×1600, 120 across", 2560, 1600, 120, 0)] {
			var s = PinscreenSettings()
			s.pinsAcross = across
			// −1 means a honeycomb board.
			s.honeycomb = roundness < 0
			s.roundness = max(0, roundness)
			let g = BoardGeometry(aspect: .square, settings: s)
			let field = PinField(geometry: g)
			field.solve(canvas: canvas, settings: s, instant: true)
			guard let pins = field.makeTexture(device: context.device) else { return }
			field.upload(to: pins)
			let basis = OrbitCamera(yaw: 0.35, tilt: 0.85).basis(geometry: g, aspect: Float(w) / Float(h))
			let u = CubeUniforms(geometry: g, settings: s, camera: basis)

			func tex(_ f: MTLPixelFormat, _ samples: Int) -> MTLTexture {
				let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: false)
				d.textureType = samples > 1 ? .type2DMultisample : .type2D
				d.sampleCount = samples
				d.storageMode = samples > 1 ? .memoryless : .private
				if samples == 1 { d.storageMode = .private }
				d.usage = .renderTarget
				return context.device.makeTexture(descriptor: d)!
			}
			let msaa = tex(PinRenderContext.colorFormat, 4), depth = tex(PinRenderContext.depthFormat, 4), out = tex(PinRenderContext.colorFormat, 1)
			let pass = MTLRenderPassDescriptor()
			pass.colorAttachments[0].texture = msaa
			pass.colorAttachments[0].resolveTexture = out
			pass.colorAttachments[0].loadAction = .clear
			pass.colorAttachments[0].storeAction = .multisampleResolve
			pass.depthAttachment.texture = depth
			pass.depthAttachment.loadAction = .clear
			pass.depthAttachment.storeAction = .dontCare

			var times: [Double] = []
			for _ in 0 ..< 60 {
				let cb = context.queue.makeCommandBuffer()!
				let enc = cb.makeRenderCommandEncoder(descriptor: pass)!
				context.draw(enc, pins: pins, uniforms: u)
				enc.endEncoding()
				await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
					cb.addCompletedHandler { _ in done.resume() }
					cb.commit()
				}
				times.append(cb.gpuEndTime - cb.gpuStartTime)
			}
			times.sort()
			print(String(format: "%@: GPU median %.2f ms, p90 %.2f ms (%d cubes)", label, times[30] * 1000, times[54] * 1000, g.nx * g.ny))
		}
	}

	static func write(_ image: CGImage, _ url: URL) {
		let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
		CGImageDestinationAddImage(dest, image, nil)
		CGImageDestinationFinalize(dest)
	}
}
