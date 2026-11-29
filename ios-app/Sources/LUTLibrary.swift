import Foundation
import simd

/// Decoded 3D LUT ready for direct upload into a Metal `MTLTextureType.type3D` (`.rgba16Float`).
struct LUT3DData: Equatable {
    let id: String
    let name: String
    let size: Int
    let rgba16Bytes: Data
}

/// Entry in the iOS monitor LUT library (built-in preset or user-imported `.cube`/`.vlt`).
struct LUTItem: Identifiable, Equatable {
    let id: String
    let name: String
    let isBuiltIn: Bool
    let fileURL: URL?
}

enum LUTParseError: LocalizedError {
    case unreadableFile
    case invalidSize
    case insufficientEntries(expected: Int, found: Int)

    var errorDescription: String? {
        switch self {
        case .unreadableFile: return "Could not read LUT file as text."
        case .invalidSize: return "Unsupported LUT size (expected 2–65)."
        case .insufficientEntries(let exp, let found):
            return "LUT data incomplete (expected \(exp) RGB entries, found \(found))."
        }
    }
}

/// Portable IEEE-754 float32 -> float16 bit-packer (works identically on arm64 & x86_64 Simulator).
private func floatToHalfBits(_ value: Float) -> UInt16 {
    let f = value.bitPattern
    let sign = UInt16((f >> 16) & 0x8000)
    let exp = Int((f >> 23) & 0xFF) - 127 + 15
    let frac = f & 0x007FFFFF

    if exp <= 0 {
        if exp < -10 { return sign }
        let mant = (frac | 0x00800000) >> UInt32(1 - exp + 13)
        return sign | UInt16(mant)
    } else if exp >= 31 {
        return sign | 0x7C00
    }
    return sign | UInt16(exp << 10) | UInt16(frac >> 13)
}

enum LUTParser {
    /// Parses standard `.cube` (17³/33³/65³ 3D or 1D) and Panasonic `.vlt` (17³ 12-bit 0..4095) files.
    static func parse(url: URL, id: String? = nil) throws -> LUT3DData {
        guard let text = try? String(contentsOf: url, encoding: .utf8)
                ?? (try? String(contentsOf: url, encoding: .ascii)) else {
            throw LUTParseError.unreadableFile
        }
        let fallbackName = url.deletingPathExtension().lastPathComponent
        let isVLT = url.pathExtension.lowercased() == "vlt"
        return try parse(text: text, defaultName: fallbackName, id: id ?? url.lastPathComponent, isVLT: isVLT)
    }

    static func parse(text: String, defaultName: String, id: String, isVLT: Bool) throws -> LUT3DData {
        var title = defaultName
        var size3D = 0
        var size1D = 0
        var domainMin = SIMD3<Float>(0, 0, 0)
        var domainMax = SIMD3<Float>(1, 1, 1)
        var triplets: [SIMD3<Float>] = []
        triplets.reserveCapacity(33 * 33 * 33)

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }

            if line.hasPrefix("TITLE") {
                let rest = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                if !rest.isEmpty { title = rest }
                continue
            }
            if line.hasPrefix("LUT_3D_SIZE") {
                let parts = line.split(whereSeparator: \.isWhitespace)
                if parts.count >= 2, let n = Int(parts[1]) { size3D = n }
                continue
            }
            if line.hasPrefix("LUT_1D_SIZE") {
                let parts = line.split(whereSeparator: \.isWhitespace)
                if parts.count >= 2, let n = Int(parts[1]) { size1D = n }
                continue
            }
            if line.hasPrefix("DOMAIN_MIN") {
                let parts = line.split(whereSeparator: \.isWhitespace)
                if parts.count >= 4, let r = Float(parts[1]), let g = Float(parts[2]), let b = Float(parts[3]) {
                    domainMin = SIMD3<Float>(r, g, b)
                }
                continue
            }
            if line.hasPrefix("DOMAIN_MAX") {
                let parts = line.split(whereSeparator: \.isWhitespace)
                if parts.count >= 4, let r = Float(parts[1]), let g = Float(parts[2]), let b = Float(parts[3]) {
                    domainMax = SIMD3<Float>(r, g, b)
                }
                continue
            }
            if line.hasPrefix("LUT_3D_INPUT_RANGE") || line.hasPrefix("LUT_1D_INPUT_RANGE") {
                continue
            }

            let parts = line.split(whereSeparator: \.isWhitespace)
            if parts.count >= 3,
               let r = Float(parts[0]),
               let g = Float(parts[1]),
               let b = Float(parts[2]) {
                triplets.append(SIMD3<Float>(r, g, b))
            }
        }

        // Panasonic .vlt files use 12-bit integer values (0..4095) and default 17^3 size
        let looksLikeVLT = isVLT || (triplets.first.map { $0.x > 1.5 || $0.y > 1.5 || $0.z > 1.5 } ?? false)
        if looksLikeVLT {
            if size3D == 0 {
                let cubeRoot = Int(round(cbrt(Double(triplets.count))))
                size3D = (cubeRoot * cubeRoot * cubeRoot == triplets.count) ? cubeRoot : 17
            }
            let scale: Float = 1.0 / 4095.0
            for i in triplets.indices {
                triplets[i] *= scale
            }
        } else if domainMin != SIMD3<Float>(0, 0, 0) || domainMax != SIMD3<Float>(1, 1, 1) {
            let span = max(domainMax - domainMin, SIMD3<Float>(repeating: 1e-5))
            for i in triplets.indices {
                triplets[i] = (triplets[i] - domainMin) / span
            }
        }

        // Expand 1D .cube LUTs into a 33x33x33 3D LUT so the same GPU shader handles everything
        if size3D == 0 && size1D > 1 && triplets.count >= size1D {
            let n = 33
            var expanded: [SIMD3<Float>] = []
            expanded.reserveCapacity(n * n * n)
            let maxIdx = Float(size1D - 1)
            func sample1D(_ v: Float, _ ch: Int) -> Float {
                let pos = max(0, min(maxIdx, v * maxIdx))
                let i0 = Int(pos)
                let i1 = min(size1D - 1, i0 + 1)
                let t = pos - Float(i0)
                let a = triplets[i0][ch]
                let b = triplets[i1][ch]
                return a + (b - a) * t
            }
            for bi in 0..<n {
                let bf = Float(bi) / Float(n - 1)
                let bo = sample1D(bf, 2)
                for gi in 0..<n {
                    let gf = Float(gi) / Float(n - 1)
                    let go = sample1D(gf, 1)
                    for ri in 0..<n {
                        let rf = Float(ri) / Float(n - 1)
                        let ro = sample1D(rf, 0)
                        expanded.append(SIMD3<Float>(ro, go, bo))
                    }
                }
            }
            size3D = n
            triplets = expanded
        }

        if size3D == 0 {
            let cubeRoot = Int(round(cbrt(Double(triplets.count))))
            if cubeRoot >= 2 && cubeRoot <= 65 && cubeRoot * cubeRoot * cubeRoot == triplets.count {
                size3D = cubeRoot
            }
        }

        guard size3D >= 2 && size3D <= 65 else {
            throw LUTParseError.invalidSize
        }
        let expected = size3D * size3D * size3D
        guard triplets.count >= expected else {
            throw LUTParseError.insufficientEntries(expected: expected, found: triplets.count)
        }

        return packHalfFloatRGBA(id: id, name: title, size: size3D, triplets: triplets)
    }

    static func packHalfFloatRGBA(id: String, name: String, size: Int, triplets: [SIMD3<Float>]) -> LUT3DData {
        let count = size * size * size
        var halfs = [UInt16](repeating: 0, count: count * 4)
        let oneHalf = floatToHalfBits(1.0)
        for i in 0..<count {
            let c = triplets[i]
            let base = i * 4
            halfs[base]     = floatToHalfBits(max(0.0, min(1.0, c.x)))
            halfs[base + 1] = floatToHalfBits(max(0.0, min(1.0, c.y)))
            halfs[base + 2] = floatToHalfBits(max(0.0, min(1.0, c.z)))
            halfs[base + 3] = oneHalf
        }
        let data = halfs.withUnsafeBytes { Data($0) }
        return LUT3DData(id: id, name: name, size: size, rgba16Bytes: data)
    }

    /// Generates built-in procedural 17x17x17 cinema LUTs so users can test immediately without importing files.
    static func makeBuiltInLUT(id: String) -> LUT3DData? {
        let n = 17
        var triplets: [SIMD3<Float>] = []
        triplets.reserveCapacity(n * n * n)

        func sCurve(_ x: Float, strength: Float) -> Float {
            let t = max(0, min(1, x))
            let s = t * t * (3.0 - 2.0 * t)
            return t + (s - t) * strength
        }

        let name: String
        switch id {
        case "builtin_2383":
            name = "2383 Print"
            for bi in 0..<n {
                let b = Float(bi) / Float(n - 1)
                for gi in 0..<n {
                    let g = Float(gi) / Float(n - 1)
                    for ri in 0..<n {
                        let r = Float(ri) / Float(n - 1)
                        let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
                        // Classic film print: teal-cool shadows, warm golden highlights, gentle toe/shoulder
                        var ro = sCurve(r, strength: 0.45)
                        var go = sCurve(g, strength: 0.42)
                        var bo = sCurve(b, strength: 0.48)
                        let shadow = max(0, 1.0 - y * 2.2)
                        let hi = max(0, (y - 0.45) * 1.4)
                        ro = ro - shadow * 0.03 + hi * 0.05
                        go = go + shadow * 0.015 + hi * 0.02
                        bo = bo + shadow * 0.055 - hi * 0.05
                        // Subtle filmic saturation boost
                        let y2 = 0.2126 * ro + 0.7152 * go + 0.0722 * bo
                        let sat: Float = 1.12
                        ro = y2 + (ro - y2) * sat
                        go = y2 + (go - y2) * sat
                        bo = y2 + (bo - y2) * sat
                        triplets.append(SIMD3<Float>(ro, go, bo))
                    }
                }
            }
        case "builtin_teal_orange":
            name = "Teal & Orange"
            for bi in 0..<n {
                let b = Float(bi) / Float(n - 1)
                for gi in 0..<n {
                    let g = Float(gi) / Float(n - 1)
                    for ri in 0..<n {
                        let r = Float(ri) / Float(n - 1)
                        let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
                        let shadow = max(0, 1.0 - y * 1.8)
                        let midHi = max(0, min(1, (y - 0.25) * 1.35))
                        var ro = sCurve(r, strength: 0.35) - shadow * 0.07 + midHi * 0.08
                        var go = sCurve(g, strength: 0.35) + shadow * 0.02 + midHi * 0.01
                        var bo = sCurve(b, strength: 0.35) + shadow * 0.09 - midHi * 0.08
                        let y2 = 0.2126 * ro + 0.7152 * go + 0.0722 * bo
                        ro = y2 + (ro - y2) * 1.15
                        go = y2 + (go - y2) * 1.08
                        bo = y2 + (bo - y2) * 1.15
                        triplets.append(SIMD3<Float>(ro, go, bo))
                    }
                }
            }
        case "builtin_classic_chrome":
            name = "Classic Chrome"
            for bi in 0..<n {
                let b = Float(bi) / Float(n - 1)
                for gi in 0..<n {
                    let g = Float(gi) / Float(n - 1)
                    for ri in 0..<n {
                        let r = Float(ri) / Float(n - 1)
                        var ro = sCurve(r, strength: 0.55)
                        var go = sCurve(g, strength: 0.52)
                        var bo = sCurve(b, strength: 0.50)
                        let y = 0.2126 * ro + 0.7152 * go + 0.0722 * bo
                        // Desaturated documentary palette with deep shadows & subtle cyan-blue sky shift
                        ro = y + (ro - y) * 0.80 + 0.015 * y
                        go = y + (go - y) * 0.76
                        bo = y + (bo - y) * 0.86 + (1.0 - y) * 0.02
                        triplets.append(SIMD3<Float>(ro, go, bo))
                    }
                }
            }
        case "builtin_noir":
            name = "Noir B&W"
            for bi in 0..<n {
                let b = Float(bi) / Float(n - 1)
                for gi in 0..<n {
                    let g = Float(gi) / Float(n - 1)
                    for ri in 0..<n {
                        let r = Float(ri) / Float(n - 1)
                        // Red-filtered panchromatic B&W with punchy contrast
                        let mono = sCurve(0.42 * r + 0.46 * g + 0.12 * b, strength: 0.75)
                        triplets.append(SIMD3<Float>(mono, mono, mono))
                    }
                }
            }
        default:
            return nil
        }

        return packHalfFloatRGBA(id: id, name: name, size: n, triplets: triplets)
    }
}

@MainActor
final class LUTLibrary: ObservableObject {
    @Published var items: [LUTItem] = []
    @Published var selectedID: String? = nil
    @Published var activeLUTData: LUT3DData? = nil
    @Published var intensity: Float = 1.0
    @Published var bypassHeld: Bool = false
    @Published var lastError: String? = nil

    private let builtInItems: [LUTItem] = [
        LUTItem(id: "builtin_2383", name: "2383 Print", isBuiltIn: true, fileURL: nil),
        LUTItem(id: "builtin_teal_orange", name: "Teal & Orange", isBuiltIn: true, fileURL: nil),
        LUTItem(id: "builtin_classic_chrome", name: "Classic Chrome", isBuiltIn: true, fileURL: nil),
        LUTItem(id: "builtin_noir", name: "Noir B&W", isBuiltIn: true, fileURL: nil),
    ]

    private var customDir: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("CustomLUTs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    init() {
        reloadLibrary()
    }

    var activeDisplayName: String {
        guard let id = selectedID, let item = items.first(where: { $0.id == id }) else {
            return "OFF"
        }
        return item.name
    }

    func reloadLibrary() {
        var custom: [LUTItem] = []
        if let urls = try? FileManager.default.contentsOfDirectory(
            at: customDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) {
            for u in urls.sorted(by: { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }) {
                let ext = u.pathExtension.lowercased()
                guard ext == "cube" || ext == "vlt" else { continue }
                let name = u.deletingPathExtension().lastPathComponent
                custom.append(LUTItem(id: "file_\(u.lastPathComponent)", name: name, isBuiltIn: false, fileURL: u))
            }
        }
        items = custom + builtInItems
    }

    func select(_ id: String?) {
        lastError = nil
        selectedID = id
        guard let id else {
            activeLUTData = nil
            return
        }
        if let builtIn = LUTParser.makeBuiltInLUT(id: id) {
            activeLUTData = builtIn
            return
        }
        if let item = items.first(where: { $0.id == id }), let url = item.fileURL {
            do {
                activeLUTData = try LUTParser.parse(url: url, id: id)
            } catch {
                lastError = error.localizedDescription
                selectedID = nil
                activeLUTData = nil
            }
        }
    }

    func importLUT(from sourceURL: URL) {
        lastError = nil
        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer { if didAccess { sourceURL.stopAccessingSecurityScopedResource() } }

        do {
            // Validate parse first before copying into Documents/CustomLUTs
            let parsed = try LUTParser.parse(url: sourceURL)
            let dest = customDir.appendingPathComponent(sourceURL.lastPathComponent)
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: sourceURL, to: dest)
            reloadLibrary()
            let newID = "file_\(dest.lastPathComponent)"
            selectedID = newID
            activeLUTData = LUT3DData(id: newID, name: parsed.name, size: parsed.size, rgba16Bytes: parsed.rgba16Bytes)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func deleteCustomLUT(_ item: LUTItem) {
        guard !item.isBuiltIn, let url = item.fileURL else { return }
        try? FileManager.default.removeItem(at: url)
        if selectedID == item.id {
            selectedID = nil
            activeLUTData = nil
        }
        reloadLibrary()
    }
}
