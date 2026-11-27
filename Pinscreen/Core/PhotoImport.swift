import CoreGraphics
import Foundation
import ImageIO
import simd

/// Turns a photo into paint: its colours on the cubes and, if asked, brighter parts standing taller.
nonisolated enum PhotoImport {
	/// Decodes image data the right way up, no bigger than `maxPixel` on its long side.
	static func image(from data: Data, maxPixel: Int = 1600) -> CGImage? {
		guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
		let options: [CFString: Any] = [
			kCGImageSourceCreateThumbnailFromImageAlways: true,
			kCGImageSourceCreateThumbnailWithTransform: true,
			kCGImageSourceThumbnailMaxPixelSize: maxPixel,
		]
		return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
	}

	/// The board shape that fits a photo best.
	static func aspect(for image: CGImage) -> BoardAspect {
		let ratio = Double(image.width) / Double(max(image.height, 1))
		if ratio > 1.2 { return .landscape }
		if ratio < 0.84 { return .portrait }
		return .square
	}

	/// The photo, cropped to fill the canvas, as packed texels (alpha 0 where the photo is see-through).
	static func pixels(of image: CGImage, width: Int, height: Int) -> [UInt32]? {
		var out = [UInt32](repeating: 0, count: width * height)
		let ok = out.withUnsafeMutableBytes { raw -> Bool in
			guard let ctx = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
			                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
			                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
			else { return false }
			ctx.interpolationQuality = .high
			// Aspect-fill: crop whatever overhangs, keeping the middle.
			let iw = CGFloat(image.width), ih = CGFloat(image.height)
			let scale = max(CGFloat(width) / iw, CGFloat(height) / ih)
			let w = iw * scale, h = ih * scale
			ctx.draw(image, in: CGRect(x: (CGFloat(width) - w) / 2, y: (CGFloat(height) - h) / 2, width: w, height: h))
			return true
		}
		return ok ? out : nil
	}

	/// Paints `image` over the whole canvas as one edit. Returns false if it couldn't be read.
	@discardableResult
	static func paint(_ image: CGImage, into canvas: PaintCanvas, heights: Bool) -> Bool {
		let w = canvas.width, h = canvas.height
		guard let px = pixels(of: image, width: w, height: h) else { return false }
		canvas.beginStroke()
		canvas.fill { u, v in
			let x = min(w - 1, Int(u * Float(w))), y = min(h - 1, Int(v * Float(h)))
			// Bytes are R, G, B, A in memory, which reads as a little-endian UInt32 of A B G R: a canvas texel.
			let p = px[y * w + x]
			let a = p >> 24
			guard a >= 128 else { return (0, 0) }
			// Undo premultiplication for half-transparent edges.
			let un: (UInt32) -> UInt32 = { min(255, $0 * 255 / max(a, 1)) }
			let r = un(p & 0xFF), g = un((p >> 8) & 0xFF), b = un((p >> 16) & 0xFF)
			let packed = 0xFF00_0000 | b << 16 | g << 8 | r
			guard heights else { return (packed, 0) }
			let lum = (0.2126 * ColorMath.linearTable[Int(r)] + 0.7152 * ColorMath.linearTable[Int(g)] + 0.0722 * ColorMath.linearTable[Int(b)])
			// Perceptual brightness, so mid-greys sit mid-height.
			return (packed, ColorMath.toSRGB(lum))
		}
		return canvas.endStroke()
	}
}
