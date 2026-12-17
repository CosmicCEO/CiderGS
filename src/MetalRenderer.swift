//	Metal renderer for the KEGS Mac front end.
//	This code is covered by the GNU GPL v3
//	See the file COPYING.txt or https://www.gnu.org/licenses/
//
// Takes the RGBX frame buffer that video.c fills in and draws it to an
//  MTKView.  Each frame is copied into one of a few textures, so the GPU can
//  still be reading frame N while the CPU hands over frame N+1.

import MetalKit

@MainActor
final class MetalRenderer {
	private let queue : MTLCommandQueue
	private let pipeline : MTLRenderPipelineState
	private let sampler : MTLSamplerState
	private let inflight = DispatchSemaphore(value: 3)
	private var textures : [MTLTexture] = []
	private var next = 0
	private var width = 0
	private var height = 0
	private var lastSize = CGSize.zero

	struct Params {
		var tex_size : SIMD2<Float>
		var scale : SIMD2<Float>
	}

	init?(view: MTKView) {
		guard let device = view.device,
			let queue = device.makeCommandQueue(),
			let lib = device.makeDefaultLibrary() else {
			return nil
		}
		let desc = MTLRenderPipelineDescriptor()
		desc.vertexFunction = lib.makeFunction(name: "kegs_vertex")
		desc.fragmentFunction = lib.makeFunction(name: "kegs_fragment")
		desc.colorAttachments[0].pixelFormat = view.colorPixelFormat
		let samp = MTLSamplerDescriptor()
		samp.minFilter = .linear
		samp.magFilter = .linear
		guard let pipeline = try? device.makeRenderPipelineState(
							descriptor: desc),
			let sampler = device.makeSamplerState(descriptor: samp)
		else {
			return nil
		}
		self.queue = queue
		self.pipeline = pipeline
		self.sampler = sampler
	}

	// Call whenever the Apple II frame buffer size changes
	func resize(device: MTLDevice, width: Int, height: Int) {
		let desc = MTLTextureDescriptor.texture2DDescriptor(
			pixelFormat: .rgba8Unorm, width: width, height: height,
			mipmapped: false)
		desc.usage = .shaderRead
		desc.storageMode = .shared
		textures = (0..<3).compactMap { _ in
			device.makeTexture(descriptor: desc)
		}
		self.width = width
		self.height = height
	}

	// Called on every display refresh; presents only if the emulator has
	//  produced a new frame (or the drawable was resized and needs refilling)
	func draw(frame: FrameBuffer, view: MTKView) {
		frame.lock.lock()
		let needed = frame.dirty || view.drawableSize != lastSize
		frame.lock.unlock()
		guard needed,
			let device = view.device,
			let drawable = view.currentDrawable,
			let pass = view.currentRenderPassDescriptor,
			let cb = queue.makeCommandBuffer(),
			let enc = cb.makeRenderCommandEncoder(descriptor: pass)
		else {
			return
		}
		inflight.wait()
		frame.lock.lock()
		guard let pixels = frame.pixels else {
			frame.lock.unlock()
			inflight.signal()
			enc.endEncoding()
			return
		}
		if(frame.width != width || frame.height != height ||
							textures.count != 3) {
			resize(device: device, width: frame.width,
							height: frame.height)
		}
		let tex = textures[next]
		next = (next + 1) % textures.count
		tex.replace(region: MTLRegionMake2D(0, 0, width, height),
			mipmapLevel: 0, withBytes: pixels,
			bytesPerRow: width * 4)
		frame.dirty = false
		lastSize = view.drawableSize
		frame.lock.unlock()

		var params = Params(
			tex_size: SIMD2(Float(width), Float(height)),
			scale: SIMD2(Float(view.drawableSize.width) /
								Float(width),
				Float(view.drawableSize.height) /
								Float(height)))
		enc.setRenderPipelineState(pipeline)
		enc.setFragmentTexture(tex, index: 0)
		enc.setFragmentSamplerState(sampler, index: 0)
		enc.setFragmentBytes(&params,
			length: MemoryLayout<Params>.stride, index: 0)
		enc.drawPrimitives(type: .triangle, vertexStart: 0,
							vertexCount: 3)
		enc.endEncoding()
		cb.addCompletedHandler { [inflight] _ in
			inflight.signal()
		}
		cb.present(drawable)
		cb.commit()
	}
}
