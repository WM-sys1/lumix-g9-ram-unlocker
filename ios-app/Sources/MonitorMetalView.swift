import SwiftUI
import MetalKit

struct MonitorUniforms {
    var vlogAssist: Int32 = 0
    var peakingMode: Int32 = 0
    var peakingThresh: Float = 0.18
    var zebraMode: Int32 = 0
    var falseColor: Int32 = 0
    var frameGuide: Int32 = 0
    var time: Float = 0
    var videoAspect: Float = 16.0 / 9.0
    var viewAspect: Float = 16.0 / 9.0
}

struct MonitorMetalView: UIViewRepresentable {
    let frameImage: CGImage?
    let uniforms: MonitorUniforms
    let onTapNormalized: (CGPoint) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onTap: onTapNormalized) }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        view.device = MTLCreateSystemDefaultDevice()
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0.03, green: 0.04, blue: 0.06, alpha: 1.0)
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.framebufferOnly = true
        view.delegate = context.coordinator
        context.coordinator.setup(device: view.device)

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        context.coordinator.uniforms = uniforms
        context.coordinator.onTap = onTapNormalized
        if let img = frameImage {
            context.coordinator.updateTexture(from: img)
        }
        uiView.setNeedsDisplay()
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        private var device: MTLDevice?
        private var commandQueue: MTLCommandQueue?
        private var pipeline: MTLRenderPipelineState?
        private var currentTexture: MTLTexture?
        private var texWidth = 0
        private var texHeight = 0
        private var rgbaBuffer: [UInt8] = []
        private var lastCG: CGImage?
        private let colorSpace = CGColorSpaceCreateDeviceRGB()
        private let startTime = CFAbsoluteTimeGetCurrent()
        var uniforms = MonitorUniforms()
        var onTap: (CGPoint) -> Void

        init(onTap: @escaping (CGPoint) -> Void) {
            self.onTap = onTap
        }

        func setup(device: MTLDevice?) {
            guard let device else { return }
            self.device = device
            self.commandQueue = device.makeCommandQueue()

            guard let lib = device.makeDefaultLibrary(),
                  let vfn = lib.makeFunction(name: "monitor_vertex"),
                  let ffn = lib.makeFunction(name: "monitor_fragment") else { return }

            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = vfn
            desc.fragmentFunction = ffn
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try? device.makeRenderPipelineState(descriptor: desc)
        }

        func updateTexture(from cg: CGImage) {
            guard cg !== lastCG, let device else { return }
            let w = cg.width
            let h = cg.height
            guard w > 0, h > 0 else { return }
            lastCG = cg

            if currentTexture == nil || texWidth != w || texHeight != h {
                let desc = MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false
                )
                desc.usage = [.shaderRead]
                currentTexture = device.makeTexture(descriptor: desc)
                texWidth = w
                texHeight = h
                rgbaBuffer = [UInt8](repeating: 0, count: w * h * 4)
            }
            guard let tex = currentTexture else { return }

            let bytesPerRow = w * 4
            rgbaBuffer.withUnsafeMutableBytes { ptr in
                guard let base = ptr.baseAddress,
                      let ctx = CGContext(
                        data: base,
                        width: w,
                        height: h,
                        bitsPerComponent: 8,
                        bytesPerRow: bytesPerRow,
                        space: colorSpace,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
                      ) else { return }
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
                tex.replace(
                    region: MTLRegionMake2D(0, 0, w, h),
                    mipmapLevel: 0,
                    withBytes: base,
                    bytesPerRow: bytesPerRow
                )
            }
        }

        @objc func handleTap(_ gr: UITapGestureRecognizer) {
            guard let v = gr.view, v.bounds.width > 0, v.bounds.height > 0 else { return }
            let pt = gr.location(in: v)
            let viewAsp = v.bounds.width / v.bounds.height
            let vidAsp = texHeight > 0 ? CGFloat(texWidth) / CGFloat(texHeight) : viewAsp
            var rect = v.bounds
            if vidAsp > viewAsp {
                let h = v.bounds.width / vidAsp
                rect = CGRect(x: 0, y: (v.bounds.height - h) * 0.5, width: v.bounds.width, height: h)
            } else {
                let w = v.bounds.height * vidAsp
                rect = CGRect(x: (v.bounds.width - w) * 0.5, y: 0, width: w, height: v.bounds.height)
            }
            guard rect.contains(pt) else { return }
            let nx = max(0, min(1, (pt.x - rect.minX) / rect.width))
            let ny = max(0, min(1, (pt.y - rect.minY) / rect.height))
            onTap(CGPoint(x: nx, y: ny))
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let drawable = view.currentDrawable,
                  let rpd = view.currentRenderPassDescriptor,
                  let cmd = commandQueue?.makeCommandBuffer(),
                  let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return }

            if let pipeline, let tex = currentTexture {
                var u = uniforms
                u.time = Float(CFAbsoluteTimeGetCurrent() - startTime)
                u.videoAspect = Float(tex.width) / max(1.0, Float(tex.height))
                u.viewAspect = Float(view.drawableSize.width) / max(1.0, Float(view.drawableSize.height))
                enc.setRenderPipelineState(pipeline)
                enc.setVertexBytes(&u, length: MemoryLayout<MonitorUniforms>.stride, index: 0)
                enc.setFragmentTexture(tex, index: 0)
                enc.setFragmentBytes(&u, length: MemoryLayout<MonitorUniforms>.stride, index: 0)
                enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            }

            enc.endEncoding()
            cmd.present(drawable)
            cmd.commit()
        }
    }
}
