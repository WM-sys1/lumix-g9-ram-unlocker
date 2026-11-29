import Foundation
import AppKit
import simd

/// Universal .cube (17³/33³/65³ 3D or 1D) -> Panasonic 17×17×17 12-bit .VLT converter
/// for native DC-G9 V-Log L View Assist.
@MainActor
final class CubeToVLTConverter: ObservableObject {
    @Published var sourceURL: URL?
    @Published var outputName: String = "CUSTOM01"
    @Published var ramSlot: Int = 1     // 1..4 hardware LUT slots
    @Published var ramGridSize: Int = 9 // 9 = Fast (~5s), 17 = Full (~30s)
    @Published var loadedSlots: [Int: String] = [:]
    @Published var recentLUTs: [URL] = []
    @Published var statusText: String = ""
    @Published var errorMessage: String?
    @Published var lastSavedURL: URL?

    private var rawSourceText: String?
    private var convertedVLTText: String?

    private var cacheDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("LumixG9RAMUnlocker/RecentLUTs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    init() {
        reloadRecentLUTs()
    }

    func reloadRecentLUTs() {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: cacheDir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            recentLUTs = []
            return
        }
        recentLUTs = urls
            .filter { ["cube", "vlt"].contains($0.pathExtension.lowercased()) }
            .sorted { a, b in
                let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return da > db
            }
    }

    func removeRecentLUT(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        reloadRecentLUTs()
    }

    private func cacheSourceFile(_ url: URL) {
        let dest = cacheDir.appendingPathComponent(url.lastPathComponent)
        if url.standardizedFileURL != dest.standardizedFileURL {
            if FileManager.default.fileExists(atPath: dest.path) { try? FileManager.default.removeItem(at: dest) }
            try? FileManager.default.copyItem(at: url, to: dest)
        }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: dest.path)
        reloadRecentLUTs()
        if recentLUTs.count > 8 {
            for old in recentLUTs.dropFirst(8) { try? FileManager.default.removeItem(at: old) }
            reloadRecentLUTs()
        }
    }

    var isReady: Bool { convertedVLTText != nil }

    func ramVLTText() -> String? {
        guard let raw = rawSourceText, let url = sourceURL else { return nil }
        return try? Self.convert(cubeText: raw, sourceName: url.lastPathComponent, targetSize: ramGridSize).0
    }

    var sanitizedFileName: String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_")
        let upper = outputName.uppercased()
        let filtered = String(upper.unicodeScalars.filter { allowed.contains($0) }).prefix(8)
        let stem = filtered.isEmpty ? "CUSTOM01" : String(filtered)
        return stem + ".VLT"
    }

    func chooseCubeFile() {
        let panel = NSOpenPanel()
        panel.title = "Select .cube LUT File"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.item]
        if panel.runModal() == .OK, let url = panel.url {
            loadAndConvert(url: url)
        }
    }

    func loadAndConvert(url: URL) {
        errorMessage = nil
        lastSavedURL = nil
        do {
            let text: String
            if let u = try? String(contentsOf: url, encoding: .utf8) {
                text = u
            } else if let a = try? String(contentsOf: url, encoding: .ascii) {
                text = a
            } else {
                throw NSError(domain: "CubeToVLT", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not read file as text."])
            }
            let stem = url.deletingPathExtension().lastPathComponent
            let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_")
            let clean = String(stem.uppercased().unicodeScalars.filter { allowed.contains($0) }).prefix(8)
            outputName = clean.isEmpty ? "CUSTOM01" : String(clean)
            let (vlt, info) = try Self.convert(cubeText: text, sourceName: url.lastPathComponent, targetSize: 17)
            sourceURL = url
            rawSourceText = text
            convertedVLTText = vlt
            cacheSourceFile(url)
            statusText = "Ready (cached): \(info)"
        } catch {
            sourceURL = nil
            rawSourceText = nil
            convertedVLTText = nil
            statusText = ""
            errorMessage = error.localizedDescription
        }
    }

    func writeToSDCard(volume: URL) {
        guard let vlt = convertedVLTText else { return }
        errorMessage = nil
        do {
            let dest = volume.appendingPathComponent(sanitizedFileName)
            try vlt.write(to: dest, atomically: true, encoding: .ascii)
            lastSavedURL = dest
            statusText = "Wrote \(sanitizedFileName) to \(volume.lastPathComponent)/ (SD card root)"
        } catch {
            errorMessage = "SD write failed: \(error.localizedDescription)"
        }
    }

    func saveToDisk() {
        guard let vlt = convertedVLTText else { return }
        let panel = NSSavePanel()
        panel.title = "Save Panasonic .VLT File"
        panel.nameFieldStringValue = sanitizedFileName
        if panel.runModal() == .OK, let url = panel.url {
            errorMessage = nil
            do {
                try vlt.write(to: url, atomically: true, encoding: .ascii)
                lastSavedURL = url
                statusText = "Saved \(url.lastPathComponent)"
            } catch {
                errorMessage = "Save failed: \(error.localizedDescription)"
            }
        }
    }

    static func convert(cubeText: String, sourceName: String, targetSize: Int = 17) throws -> (String, String) {
        var size3D = 0
        var size1D = 0
        var dMin = SIMD3<Float>(0, 0, 0)
        var dMax = SIMD3<Float>(1, 1, 1)
        var entries: [SIMD3<Float>] = []
        entries.reserveCapacity(33 * 33 * 33)

        for rawLine in cubeText.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("TITLE") || line.hasPrefix("LUT_3D_INPUT_RANGE") || line.hasPrefix("LUT_1D_INPUT_RANGE") { continue }
            let parts = line.split(whereSeparator: \.isWhitespace)
            if parts.first == "LUT_3D_SIZE", parts.count >= 2, let n = Int(parts[1]) { size3D = n; continue }
            if parts.first == "LUT_1D_SIZE", parts.count >= 2, let n = Int(parts[1]) { size1D = n; continue }
            if parts.first == "DOMAIN_MIN", parts.count >= 4,
               let r = Float(parts[1]), let g = Float(parts[2]), let b = Float(parts[3]) {
                dMin = SIMD3<Float>(r, g, b); continue
            }
            if parts.first == "DOMAIN_MAX", parts.count >= 4,
               let r = Float(parts[1]), let g = Float(parts[2]), let b = Float(parts[3]) {
                dMax = SIMD3<Float>(r, g, b); continue
            }
            if parts.count >= 3, let r = Float(parts[0]), let g = Float(parts[1]), let b = Float(parts[2]) {
                entries.append(SIMD3<Float>(r, g, b))
            }
        }

        if let first = entries.first, (first.x > 1.5 || first.y > 1.5 || first.z > 1.5 || sourceName.lowercased().hasSuffix(".vlt")) {
            let scale: Float = 1.0 / 4095.0
            for i in entries.indices { entries[i] *= scale }
        }

        let nOut = (targetSize == 9) ? 9 : 17
        let denom = Float(nOut - 1)
        var lines: [String] = []
        lines.reserveCapacity(nOut * nOut * nOut + 8)

        if size3D == 0 && size1D > 1 && entries.count >= size1D {
            lines.append("#Panasonic VLT File")
            lines.append("#Converted from \(sourceName) (1D \(size1D))")
            lines.append("LUT_3D_SIZE \(nOut)")
            func sample1D(_ v: Float, _ ch: Int) -> Int {
                let pos = max(0, min(Float(size1D - 1), v * Float(size1D - 1)))
                let i0 = Int(pos), i1 = min(size1D - 1, i0 + 1), t = pos - Float(i0)
                let val = entries[i0][ch] + (entries[i1][ch] - entries[i0][ch]) * t
                return max(0, min(4095, Int((val * 4095.0).rounded())))
            }
            for bi in 0..<nOut {
                let bo = sample1D(Float(bi) / denom, 2)
                for gi in 0..<nOut {
                    let go = sample1D(Float(gi) / denom, 1)
                    for ri in 0..<nOut {
                        let ro = sample1D(Float(ri) / denom, 0)
                        lines.append("\(ro) \(go) \(bo)")
                    }
                }
            }
            return (lines.joined(separator: "\r\n") + "\r\n", "1D (\(size1D)) → \(nOut)×\(nOut)×\(nOut) .VLT")
        }

        if size3D == 0 {
            let root = Int(round(cbrt(Double(entries.count))))
            if root >= 2 && root <= 65 && root * root * root == entries.count { size3D = root }
        }
        guard size3D >= 2 && size3D <= 65 && entries.count >= size3D * size3D * size3D else {
            throw NSError(domain: "CubeToVLT", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Invalid LUT (size=\(size3D), entries=\(entries.count))."
            ])
        }

        let span = max(dMax - dMin, SIMD3<Float>(repeating: 1e-5))
        func at(_ r: Int, _ g: Int, _ b: Int) -> SIMD3<Float> {
            entries[r + size3D * (g + size3D * b)]
        }
        func trilinear(_ rf: Float, _ gf: Float, _ bf: Float) -> SIMD3<Float> {
            let maxIdx = Float(size3D - 1)
            let x = max(0, min(maxIdx, ((rf - dMin.x) / span.x) * maxIdx))
            let y = max(0, min(maxIdx, ((gf - dMin.y) / span.y) * maxIdx))
            let z = max(0, min(maxIdx, ((bf - dMin.z) / span.z) * maxIdx))
            let x0 = Int(x), x1 = min(size3D - 1, x0 + 1), dx = x - Float(x0)
            let y0 = Int(y), y1 = min(size3D - 1, y0 + 1), dy = y - Float(y0)
            let z0 = Int(z), z1 = min(size3D - 1, z0 + 1), dz = z - Float(z0)
            let c00 = mix(at(x0, y0, z0), at(x1, y0, z0), t: dx)
            let c10 = mix(at(x0, y1, z0), at(x1, y1, z0), t: dx)
            let c01 = mix(at(x0, y0, z1), at(x1, y0, z1), t: dx)
            let c11 = mix(at(x0, y1, z1), at(x1, y1, z1), t: dx)
            let c0 = mix(c00, c10, t: dy)
            let c1 = mix(c01, c11, t: dy)
            return mix(c0, c1, t: dz)
        }

        lines.append("#Panasonic VLT File")
        lines.append("#Converted from \(sourceName) (\(size3D)x\(size3D)x\(size3D))")
        lines.append("LUT_3D_SIZE \(nOut)")
        for bi in 0..<nOut {
            for gi in 0..<nOut {
                for ri in 0..<nOut {
                    let c = trilinear(Float(ri) / denom, Float(gi) / denom, Float(bi) / denom)
                    let ro = max(0, min(4095, Int((c.x * 4095.0).rounded())))
                    let go = max(0, min(4095, Int((c.y * 4095.0).rounded())))
                    let bo = max(0, min(4095, Int((c.z * 4095.0).rounded())))
                    lines.append("\(ro) \(go) \(bo)")
                }
            }
        }
        return (lines.joined(separator: "\r\n") + "\r\n", "\(size3D)×\(size3D)×\(size3D) → \(nOut)×\(nOut)×\(nOut) .VLT")
    }
}
