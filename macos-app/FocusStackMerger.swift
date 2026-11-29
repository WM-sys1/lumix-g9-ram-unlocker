import Foundation
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UniformTypeIdentifiers
import Vision
import Accelerate

enum StackOutputFormat: String, CaseIterable, Identifiable {
    case jpeg = "JPEG (95%)"
    case tiff16 = "16-bit TIFF (Lossless)"
    var id: String { rawValue }
    var fileExtension: String { self == .jpeg ? "jpg" : "tif" }
}

@MainActor
final class FocusStackMerger: ObservableObject {
    @Published var selectedFiles: [URL] = []
    @Published var alignFrames = true
    @Published var outputFormat: StackOutputFormat = .jpeg
    @Published var isMerging = false
    @Published var progress: Double = 0
    @Published var statusText: String = ""
    @Published var errorMessage: String?
    @Published var outputURL: URL?

    private static let supportedExts: Set<String> = [
        "rw2", "jpg", "jpeg", "tif", "tiff", "png", "heic", "dng"
    ]

    func pickFiles() {
        let panel = NSOpenPanel()
        panel.title = "Select Focus Stack Photos (20MP / 80MP RAW or JPEG)"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image, .rawImage, .folder]
        guard panel.runModal() == .OK else { return }

        var urls: [URL] = []
        let fm = FileManager.default
        for url in panel.urls {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                if let items = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                    urls.append(contentsOf: items.filter { Self.supportedExts.contains($0.pathExtension.lowercased()) })
                }
            } else if Self.supportedExts.contains(url.pathExtension.lowercased()) {
                urls.append(url)
            }
        }
        selectedFiles = urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        errorMessage = selectedFiles.count < 2 ? "Select at least 2 photos to merge." : nil
        outputURL = nil
    }

    func loadLatestFromSD(volume: URL, maxCount: Int = 20) {
        let dcim = volume.appendingPathComponent("DCIM")
        let fm = FileManager.default
        guard let folders = try? fm.contentsOfDirectory(at: dcim, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else {
            errorMessage = "No DCIM folder found on \(volume.lastPathComponent)."
            return
        }
        var allImages: [(URL, Date)] = []
        for folder in folders {
            if let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) {
                for f in files where Self.supportedExts.contains(f.pathExtension.lowercased()) {
                    let dt = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    allImages.append((f, dt))
                }
            }
        }
        // Prefer RW2 if both RW2 and JPG exist with same stem, or take newest sequence within 3 minutes of newest photo
        allImages.sort { $0.1 > $1.1 }
        guard let newestDate = allImages.first?.1 else {
            errorMessage = "No photos found on \(volume.lastPathComponent)."
            return
        }
        let recent = allImages.filter { newestDate.timeIntervalSince($0.1) <= 300 }.prefix(maxCount).map { $0.0 }
        // Deduplicate RAW+JPEG pairs (prefer RW2 for quality)
        var byStem: [String: URL] = [:]
        for u in recent {
            let stem = u.deletingPathExtension().path
            if let existing = byStem[stem] {
                if u.pathExtension.lowercased() == "rw2" && existing.pathExtension.lowercased() != "rw2" {
                    byStem[stem] = u
                }
            } else {
                byStem[stem] = u
            }
        }
        selectedFiles = byStem.values.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        errorMessage = selectedFiles.count < 2 ? "Found fewer than 2 recent photos on SD card. Use 'Choose Photos...' to pick manually." : nil
        outputURL = nil
    }

    func startMerge() {
        guard selectedFiles.count >= 2, !isMerging else { return }
        let files = selectedFiles
        let doAlign = alignFrames
        let fmt = outputFormat
        isMerging = true
        progress = 0.02
        errorMessage = nil
        outputURL = nil
        statusText = "Preparing \(files.count) frames..."

        Task.detached(priority: .userInitiated) {
            do {
                let result = try FocusStackEngine.merge(
                    urls: files,
                    align: doAlign,
                    format: fmt
                ) { frac, msg in
                    Task { @MainActor in
                        self.progress = frac
                        self.statusText = msg
                    }
                }
                await MainActor.run {
                    self.outputURL = result
                    self.progress = 1.0
                    self.statusText = "Saved \(result.lastPathComponent)"
                    self.isMerging = false
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                    self.statusText = ""
                    self.isMerging = false
                }
            }
        }
    }
}

enum FocusStackError: LocalizedError {
    case tooFewFrames
    case decodeFailed(String)
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .tooFewFrames: return "Select at least 2 photos to merge."
        case .decodeFailed(let name): return "Failed to decode \(name)."
        case .writeFailed(let msg): return "Failed to save merged image: \(msg)"
        }
    }
}

enum FocusStackEngine {
    static func merge(
        urls: [URL],
        align: Bool,
        format: StackOutputFormat,
        onProgress: @escaping (Double, String) -> Void
    ) throws -> URL {
        guard urls.count >= 2 else { throw FocusStackError.tooFewFrames }

        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let ciCtx = CIContext(options: [
            .workingColorSpace: srgb,
            .outputColorSpace: srgb,
            .useSoftwareRenderer: false
        ])

        // Decode middle frame first as alignment reference to minimize focus-breathing distortion across the stack
        let refIdx = urls.count / 2
        guard let refCI = loadCIImage(url: urls[refIdx]) else {
            throw FocusStackError.decodeFailed(urls[refIdx].lastPathComponent)
        }
        let width = Int(refCI.extent.width.rounded())
        let height = Int(refCI.extent.height.rounded())
        let pixelCount = width * height
        guard width > 0 && height > 0 else {
            throw FocusStackError.decodeFailed(urls[refIdx].lastPathComponent)
        }

        // Downscaled proxy for fast Vision homography alignment (~1024px wide)
        let proxyScale = min(1.0, 1024.0 / Double(width))
        let refProxyCG: CGImage? = align ? makeProxyCGImage(ci: refCI, scale: proxyScale, ctx: ciCtx) : nil

        // Constant-memory streaming accumulators (fits 80MP 10368x7776 comfortably on Apple Silicon!)
        var accR = [Float](repeating: 0, count: pixelCount)
        var accG = [Float](repeating: 0, count: pixelCount)
        var accB = [Float](repeating: 0, count: pixelCount)
        var accW = [Float](repeating: 0, count: pixelCount)

        // Reusable per-frame scratch buffers
        var rgba = [UInt8](repeating: 0, count: pixelCount * 4)
        var planeR = [Float](repeating: 0, count: pixelCount)
        var planeG = [Float](repeating: 0, count: pixelCount)
        var planeB = [Float](repeating: 0, count: pixelCount)
        var luma   = [Float](repeating: 0, count: pixelCount)
        var lap    = [Float](repeating: 0, count: pixelCount)
        var smooth = [Float](repeating: 0, count: pixelCount)
        var w2     = [Float](repeating: 0, count: pixelCount)

        // Adaptive 1D separable tent kernel: 15px for 20MP, 23px for 80MP
        let kSize = width >= 8000 ? 23 : 15
        let half = kSize / 2
        let rawTent = (0..<kSize).map { Float(half + 1 - abs($0 - half)) }
        let tentSum = rawTent.reduce(0, +)
        let tent1D = rawTent.map { $0 / tentSum }
        let lapKernel: [Float] = [
            -1, -1, -1,
            -1,  8, -1,
            -1, -1, -1
        ]

        for (i, url) in urls.enumerated() {
            let stepBase = Double(i) / Double(urls.count + 1)
            onProgress(stepBase, "Processing \(i + 1)/\(urls.count): \(url.lastPathComponent) (\(width)×\(height))...")

            try autoreleasepool {
                guard var ci = loadCIImage(url: url) else {
                    throw FocusStackError.decodeFailed(url.lastPathComponent)
                }
                // Normalize origin to (0,0) and match reference dimensions
                ci = ci.transformed(by: CGAffineTransform(translationX: -ci.extent.origin.x, y: -ci.extent.origin.y))
                if Int(ci.extent.width.rounded()) != width || Int(ci.extent.height.rounded()) != height {
                    let sx = CGFloat(width) / ci.extent.width
                    let sy = CGFloat(height) / ci.extent.height
                    ci = ci.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
                }

                // Focus-breathing alignment via Vision homography
                if align, i != refIdx, let refProxy = refProxyCG,
                   let curProxy = makeProxyCGImage(ci: ci, scale: proxyScale, ctx: ciCtx) {
                    if let warped = alignCIImage(ci, floatingProxy: curProxy, refProxy: refProxy,
                                                 fullW: CGFloat(width), fullH: CGFloat(height),
                                                 proxyScale: CGFloat(proxyScale)) {
                        ci = warped
                    }
                }

                // Render aligned full-resolution frame into RGBA8 buffer
                rgba.withUnsafeMutableBytes { rawBuf in
                    ciCtx.render(
                        ci,
                        toBitmap: rawBuf.baseAddress!,
                        rowBytes: width * 4,
                        bounds: CGRect(x: 0, y: 0, width: width, height: height),
                        format: .RGBA8,
                        colorSpace: srgb
                    )
                }

                // Extract R, G, B float planes [0..1] via Accelerate vDSP
                let n = vDSP_Length(pixelCount)
                var inv255: Float = 1.0 / 255.0
                rgba.withUnsafeBufferPointer { buf in
                    let base = buf.baseAddress!
                    vDSP_vfltu8(base,     4, &planeR, 1, n)
                    vDSP_vfltu8(base + 1, 4, &planeG, 1, n)
                    vDSP_vfltu8(base + 2, 4, &planeB, 1, n)
                }
                vDSP_vsmul(planeR, 1, &inv255, &planeR, 1, n)
                vDSP_vsmul(planeG, 1, &inv255, &planeG, 1, n)
                vDSP_vsmul(planeB, 1, &inv255, &planeB, 1, n)

                // Luma Y = 0.299*R + 0.587*G + 0.114*B
                var kr: Float = 0.299, kg: Float = 0.587, kb: Float = 0.114
                vDSP_vsmul(planeR, 1, &kr, &luma, 1, n)
                vDSP_vsma(planeG, 1, &kg, luma, 1, &luma, 1, n)
                vDSP_vsma(planeB, 1, &kb, luma, 1, &luma, 1, n)

                // Laplacian sharpness map -> |L| -> smooth tent blur (halo-free focus transitions)
                luma.withUnsafeMutableBufferPointer { srcPtr in
                    lap.withUnsafeMutableBufferPointer { dstPtr in
                        var srcBuf = vImage_Buffer(data: srcPtr.baseAddress!, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width * MemoryLayout<Float>.size)
                        var dstBuf = vImage_Buffer(data: dstPtr.baseAddress!, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width * MemoryLayout<Float>.size)
                        lapKernel.withUnsafeBufferPointer { kPtr in
                            _ = vImageConvolve_PlanarF(&srcBuf, &dstBuf, nil, 0, 0, kPtr.baseAddress!, 3, 3, 0, vImage_Flags(kvImageEdgeExtend))
                        }
                    }
                }
                vDSP_vabs(lap, 1, &lap, 1, n)
                lap.withUnsafeMutableBufferPointer { srcPtr in
                    smooth.withUnsafeMutableBufferPointer { dstPtr in
                        var srcBuf = vImage_Buffer(data: srcPtr.baseAddress!, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width * MemoryLayout<Float>.size)
                        var dstBuf = vImage_Buffer(data: dstPtr.baseAddress!, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width * MemoryLayout<Float>.size)
                        tent1D.withUnsafeBufferPointer { kPtr in
                            _ = vImageSepConvolve_PlanarF(&srcBuf, &dstBuf, nil, 0, 0, kPtr.baseAddress!, UInt32(kSize), kPtr.baseAddress!, UInt32(kSize), 0, 0, vImage_Flags(kvImageEdgeExtend))
                        }
                    }
                }

                // Soft winner-take-most weight: w = (smooth + 1e-4)^4
                var eps: Float = 1e-4
                vDSP_vsadd(smooth, 1, &eps, &smooth, 1, n)
                vDSP_vmul(smooth, 1, smooth, 1, &w2, 1, n)
                vDSP_vmul(w2, 1, w2, 1, &smooth, 1, n) // smooth now holds w = (score + eps)^4

                // Accumulate accC += w * planeC, accW += w
                vDSP_vma(planeR, 1, smooth, 1, accR, 1, &accR, 1, n)
                vDSP_vma(planeG, 1, smooth, 1, accG, 1, &accG, 1, n)
                vDSP_vma(planeB, 1, smooth, 1, accB, 1, &accB, 1, n)
                vDSP_vadd(accW, 1, smooth, 1, &accW, 1, n)
            }
        }

        onProgress(0.94, "Normalizing & encoding \(width)×\(height) \(format.rawValue)...")
        let n = vDSP_Length(pixelCount)
        vDSP_vdiv(accW, 1, accR, 1, &accR, 1, n)
        vDSP_vdiv(accW, 1, accG, 1, &accG, 1, n)
        vDSP_vdiv(accW, 1, accB, 1, &accB, 1, n)

        var lo: Float = 0, hi: Float = 1
        vDSP_vclip(accR, 1, &lo, &hi, &accR, 1, n)
        vDSP_vclip(accG, 1, &lo, &hi, &accG, 1, n)
        vDSP_vclip(accB, 1, &lo, &hi, &accB, 1, n)

        let outCG: CGImage
        if format == .tiff16 {
            // 16-bit RGBA TIFF for lossless 80MP/20MP archival quality
            var scale16: Float = 65535.0
            vDSP_vsmul(accR, 1, &scale16, &accR, 1, n)
            vDSP_vsmul(accG, 1, &scale16, &accG, 1, n)
            vDSP_vsmul(accB, 1, &scale16, &accB, 1, n)
            var out16 = [UInt16](repeating: 65535, count: pixelCount * 4)
            out16.withUnsafeMutableBufferPointer { buf in
                let base = buf.baseAddress!
                vDSP_vfixu16(accR, 1, base,     4, n)
                vDSP_vfixu16(accG, 1, base + 1, 4, n)
                vDSP_vfixu16(accB, 1, base + 2, 4, n)
            }
            let data = Data(bytes: out16, count: out16.count * 2)
            guard let provider = CGDataProvider(data: data as CFData),
                  let cg = CGImage(
                    width: width, height: height,
                    bitsPerComponent: 16, bitsPerPixel: 64, bytesPerRow: width * 8,
                    space: srgb,
                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue),
                    provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
                  ) else {
                throw FocusStackError.writeFailed("Could not create 16-bit CGImage.")
            }
            outCG = cg
        } else {
            var scale8: Float = 255.0
            vDSP_vsmul(accR, 1, &scale8, &accR, 1, n)
            vDSP_vsmul(accG, 1, &scale8, &accG, 1, n)
            vDSP_vsmul(accB, 1, &scale8, &accB, 1, n)
            rgba.withUnsafeMutableBufferPointer { buf in
                let base = buf.baseAddress!
                vDSP_vfixu8(accR, 1, base,     4, n)
                vDSP_vfixu8(accG, 1, base + 1, 4, n)
                vDSP_vfixu8(accB, 1, base + 2, 4, n)
            }
            let data = Data(bytes: rgba, count: rgba.count)
            guard let provider = CGDataProvider(data: data as CFData),
                  let cg = CGImage(
                    width: width, height: height,
                    bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                    space: srgb,
                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                    provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
                  ) else {
                throw FocusStackError.writeFailed("Could not create 8-bit CGImage.")
            }
            outCG = cg
        }

        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd_HHmmss"
        let mp = Int((Double(pixelCount) / 1_000_000.0).rounded())
        let outName = "G9_FocusStack_\(mp)MP_\(df.string(from: Date())).\(format.fileExtension)"
        let outDir = urls[0].deletingLastPathComponent()
        let outURL = outDir.appendingPathComponent(outName)

        let utType: CFString = (format == .tiff16 ? UTType.tiff.identifier : UTType.jpeg.identifier) as CFString
        guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, utType, 1, nil) else {
            throw FocusStackError.writeFailed("Could not open \(outURL.path) for writing.")
        }
        let props: [CFString: Any] = format == .jpeg ? [kCGImageDestinationLossyCompressionQuality: 0.95] : [:]
        CGImageDestinationAddImage(dest, outCG, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw FocusStackError.writeFailed("CGImageDestinationFinalize failed.")
        }
        return outURL
    }

    private static func loadCIImage(url: URL) -> CIImage? {
        if let ci = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) {
            return ci
        }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        return CIImage(cgImage: cg)
    }

    private static func makeProxyCGImage(ci: CIImage, scale: Double, ctx: CIContext) -> CGImage? {
        let norm = ci.transformed(by: CGAffineTransform(translationX: -ci.extent.origin.x, y: -ci.extent.origin.y))
        let scaled = norm.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return ctx.createCGImage(scaled, from: scaled.extent)
    }

    private static func alignCIImage(
        _ ci: CIImage,
        floatingProxy: CGImage,
        refProxy: CGImage,
        fullW: CGFloat,
        fullH: CGFloat,
        proxyScale: CGFloat
    ) -> CIImage? {
        let req = VNHomographicImageRegistrationRequest(targetedCGImage: refProxy, options: [:])
        let handler = VNImageRequestHandler(cgImage: floatingProxy, options: [:])
        guard (try? handler.perform([req])) != nil,
              let obs = req.results?.first as? VNImageHomographicAlignmentObservation else {
            return nil
        }
        let m = obs.warpTransform
        let pw = Float(floatingProxy.width)
        let ph = Float(floatingProxy.height)
        let invScale = 1.0 / proxyScale

        func mapPt(_ x: Float, _ y: Float) -> CGPoint {
            let v = m * SIMD3<Float>(x, y, 1.0)
            guard abs(v.z) > 1e-5 else { return CGPoint(x: CGFloat(x) * invScale, y: CGFloat(y) * invScale) }
            return CGPoint(x: CGFloat(v.x / v.z) * invScale, y: CGFloat(v.y / v.z) * invScale)
        }

        let bl = mapPt(0, 0)
        let br = mapPt(pw, 0)
        let tr = mapPt(pw, ph)
        let tl = mapPt(0, ph)

        // Sanity guard against degenerate homography (>15% corner drift)
        let maxDrift = max(fullW, fullH) * 0.15
        if hypot(bl.x, bl.y) > maxDrift || hypot(tr.x - fullW, tr.y - fullH) > maxDrift {
            return nil
        }

        let filter = CIFilter.perspectiveTransform()
        filter.inputImage = ci.clampedToExtent()
        filter.bottomLeft = bl
        filter.bottomRight = br
        filter.topRight = tr
        filter.topLeft = tl
        return filter.outputImage?.cropped(to: CGRect(x: 0, y: 0, width: fullW, height: fullH))
    }
}
