import CoreGraphics
import Foundation
import Metal
import simd

/// Device, queue and the two pipelines (boxes and rounded cubes), shared by the live view and still renders.
/// Both draw with the same formats, so whatever the checks render is what the app shows.
final class PinRenderContext {
	static let colorFormat: MTLPixelFormat = .bgra8Unorm_srgb
	static let depthFormat: MTLPixelFormat = .depth32Float
	static let sampleCount = 4
	/// Five faces of two triangles per cube.
	static let verticesPerCube = 30

	let device: MTLDevice
	let queue: MTLCommandQueue
	let pipeline: MTLRenderPipelineState
	let roundPipeline: MTLRenderPipelineState
	let hexPipeline: MTLRenderPipelineState
	let depth: MTLDepthStencilState

	init?(device: MTLDevice, library: MTLLibrary) {
		self.device = device
		guard let queue = device.makeCommandQueue() else { return nil }
		self.queue = queue
		let d = MTLRenderPipelineDescriptor()
		d.label = "Cubes"
		d.vertexFunction = library.makeFunction(name: "cubeVertex")
		d.fragmentFunction = library.makeFunction(name: "cubeFragment")
		d.colorAttachments[0].pixelFormat = Self.colorFormat
		d.depthAttachmentPixelFormat = Self.depthFormat
		d.rasterSampleCount = Self.sampleCount
		guard d.vertexFunction != nil, d.fragmentFunction != nil,
		      let pipeline = try? device.makeRenderPipelineState(descriptor: d) else { return nil }
		self.pipeline = pipeline
		d.label = "Rounded cubes"
		d.vertexFunction = library.makeFunction(name: "roundVertex")
		d.fragmentFunction = library.makeFunction(name: "roundFragment")
		guard d.vertexFunction != nil, d.fragmentFunction != nil,
		      let roundPipeline = try? device.makeRenderPipelineState(descriptor: d) else { return nil }
		self.roundPipeline = roundPipeline
		d.label = "Hexagonal columns"
		d.vertexFunction = library.makeFunction(name: "hexVertex")
		d.fragmentFunction = library.makeFunction(name: "cubeFragment")
		guard d.vertexFunction != nil, let hexPipeline = try? device.makeRenderPipelineState(descriptor: d) else { return nil }
		self.hexPipeline = hexPipeline
		let ds = MTLDepthStencilDescriptor()
		ds.depthCompareFunction = .less
		ds.isDepthWriteEnabled = true
		guard let depth = device.makeDepthStencilState(descriptor: ds) else { return nil }
		self.depth = depth
	}

	/// The app's context, from the compiled default library.
	static let shared: PinRenderContext? = {
		guard let device = MTLCreateSystemDefaultDevice(), let library = device.makeDefaultLibrary() else { return nil }
		return PinRenderContext(device: device, library: library)
	}()

	/// Draws the board into a render pass that's already set up (colour, depth, MSAA).
	func draw(_ encoder: MTLRenderCommandEncoder, pins: MTLTexture, uniforms: CubeUniforms) {
		var u = uniforms
		let hex = u.shape.w > 0
		let rounded = !hex && u.shape.x > 0
		encoder.setRenderPipelineState(hex ? hexPipeline : rounded ? roundPipeline : pipeline)
		encoder.setDepthStencilState(depth)
		encoder.setCullMode(.back)
		encoder.setFrontFacing(.counterClockwise)
		encoder.setVertexBytes(&u, length: MemoryLayout<CubeUniforms>.stride, index: 0)
		encoder.setFragmentBytes(&u, length: MemoryLayout<CubeUniforms>.stride, index: 0)
		encoder.setVertexTexture(pins, index: 0)
		// One instance per pin, plus the base plate.
		// Rounded: sides, bevel and top around 4·n rim points, 15 vertices per point.
		// Hexagonal: six sides and a six-triangle top, 54 vertices.
		let vertices = hex ? 54 : rounded ? 60 * max(2, Int(u.shape.z)) : Self.verticesPerCube
		encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices,
		                       instanceCount: pins.width * pins.height + 1)
	}
}

/// Renders finished images: shelf thumbnails and exports.
enum StillRenderer {
	struct Request {
		var canvas: PaintCanvas
		var aspect: BoardAspect
		var settings: PinscreenSettings
		var camera = OrbitCamera()
		var width: Int
		var height: Int
		/// A solid backdrop (exports), or transparent (thumbnails).
		var backdrop: RGB8?
		var margin = SIMD2<Float>(0.9, 0.9)
		/// Where the camera's picture goes in the image (NDC scale and offset). Identity fills it.
		var viewport = (scale: SIMD2<Float>(1, 1), offset: SIMD2<Float>(0, 0))
		/// The camera's aspect ratio; nil uses the image's.
		var cameraAspect: Float?
	}

	static func render(_ r: Request, context: PinRenderContext) async -> CGImage? {
		let geometry = BoardGeometry(aspect: r.aspect, settings: r.settings)
		let field = PinField(geometry: geometry)
		field.solve(canvas: r.canvas, settings: r.settings, instant: true)
		guard let pins = field.makeTexture(device: context.device) else { return nil }
		field.upload(to: pins)

		let camera = r.camera.basis(geometry: geometry, aspect: r.cameraAspect ?? Float(r.width) / Float(r.height), margin: r.margin)
		let uniforms = CubeUniforms(geometry: geometry, settings: r.settings, camera: camera, viewport: r.viewport)

		func target(_ format: MTLPixelFormat, samples: Int, storage: MTLStorageMode, usage: MTLTextureUsage) -> MTLTexture? {
			let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: r.width, height: r.height, mipmapped: false)
			d.textureType = samples > 1 ? .type2DMultisample : .type2D
			d.sampleCount = samples
			d.storageMode = storage
			d.usage = usage
			return context.device.makeTexture(descriptor: d)
		}
		let samples = PinRenderContext.sampleCount
		guard let msaa = target(PinRenderContext.colorFormat, samples: samples, storage: .private, usage: .renderTarget),
		      let depth = target(PinRenderContext.depthFormat, samples: samples, storage: .private, usage: .renderTarget),
		      let output = target(PinRenderContext.colorFormat, samples: 1, storage: .shared, usage: [.renderTarget, .shaderRead])
		else { return nil }

		let pass = MTLRenderPassDescriptor()
		pass.colorAttachments[0].texture = msaa
		pass.colorAttachments[0].resolveTexture = output
		pass.colorAttachments[0].loadAction = .clear
		pass.colorAttachments[0].storeAction = .multisampleResolve
		if let b = r.backdrop {
			let c = b.linear
			pass.colorAttachments[0].clearColor = MTLClearColor(red: Double(c.x), green: Double(c.y), blue: Double(c.z), alpha: 1)
		} else {
			pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
		}
		pass.depthAttachment.texture = depth
		pass.depthAttachment.loadAction = .clear
		pass.depthAttachment.storeAction = .dontCare
		pass.depthAttachment.clearDepth = 1

		guard let cb = context.queue.makeCommandBuffer(), let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { return nil }
		context.draw(enc, pins: pins, uniforms: uniforms)
		enc.endEncoding()
		await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
			cb.addCompletedHandler { _ in done.resume() }
			cb.commit()
		}

		// BGRA in the texture; CoreGraphics gets it as little-endian 32-bit with alpha first.
		let bytesPerRow = r.width * 4
		var bytes = [UInt8](repeating: 0, count: bytesPerRow * r.height)
		output.getBytes(&bytes, bytesPerRow: bytesPerRow, from: MTLRegionMake2D(0, 0, r.width, r.height), mipmapLevel: 0)
		guard let provider = CGDataProvider(data: Data(bytes) as CFData),
		      let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
		let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
		return CGImage(width: r.width, height: r.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow, space: space,
		               bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
	}
}
