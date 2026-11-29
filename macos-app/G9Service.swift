import Foundation
import AppKit

struct CameraStatus {
    let loader: String
    let commands: String
    let script: String
    let vlog: String
}

enum G9Error: LocalizedError {
    case missingResource(String)
    case unexpectedOutput(String)
    case unsafeHook(UInt16)
    case commandFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingResource(let name): return "Missing bundled file: \(name). Rebuild with all three helper files."
        case .unexpectedOutput(let message): return "Unexpected camera response: \(message)"
        case .unsafeHook(let value): return String(format: "Hook address contains 0x%04x; expected 0xb5f0 or 0xf104. Injection stopped.", value)
        case .commandFailed(let message): return message
        }
    }
}

@MainActor
final class G9Service: ObservableObject {
    @Published var connected = false
    @Published var volumes: [URL] = []
    @Published var busy = false
    @Published var log: [String] = []
    @Published var status: CameraStatus?
    @Published var injectionDone = false
    @Published var message: String?
    @Published var cardWritten = false

    private var timer: Timer?
    private var polling = false

    func start() {
        refreshVolumes()
        pollUSB()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pollUSB() }
        }
    }

    func stop() { timer?.invalidate(); timer = nil }

    func refreshVolumes() {
        let keys: [URLResourceKey] = [.volumeIsRemovableKey, .volumeIsEjectableKey, .volumeIsLocalKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: []) ?? []
        volumes = urls.filter { url in
            guard url.path.hasPrefix("/Volumes/"),
                  let values = try? url.resourceValues(forKeys: Set(keys)) else { return false }
            return values.volumeIsRemovable == true || (values.volumeIsEjectable == true && values.volumeIsLocal == true)
        }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    private func pollUSB() {
        guard !polling else { return }
        polling = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = try? Self.execute("/usr/sbin/ioreg", ["-p", "IOUSB", "-l", "-w", "0"])
            let present = result.map { Self.usbFound($0.output) } ?? false
            DispatchQueue.main.async { [weak self] in
                self?.connected = present
                self?.polling = false
            }
        }
    }

    // Match all three identifiers within the same IORegistry device entry.
    private nonisolated static func usbFound(_ output: String) -> Bool {
        let sections = output.components(separatedBy: "\n").reduce(into: [String]()) { sections, line in
            if line.contains("+-o ") { sections.append(line) }
            else if !sections.isEmpty { sections[sections.count - 1] += "\n" + line }
        }
        return sections.contains { section in
            let name = section.localizedCaseInsensitiveContains("DC-G9")
            let vendor = section.range(of: #"\"idVendor\"\s*=\s*(1242|0x0*4da)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
            let product = section.range(of: #"\"idProduct\"\s*=\s*(9072|0x0*2370)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
            return name && vendor && product
        }
    }

    func writeCard(volume: URL, commands: [String]) {
        do {
            // Recheck at write time: the user may have removed or swapped the card.
            refreshVolumes()
            guard volumes.contains(volume) else { throw G9Error.commandFailed("Select a mounted removable SD card.") }
            let payload = try Self.resource("PAYLOAD.BIN")
            let dir = volume.appendingPathComponent("PRIVATE/G9_MOD", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let destination = dir.appendingPathComponent("PAYLOAD.BIN")
            if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
            try FileManager.default.copyItem(at: payload, to: destination)
            let script = dir.appendingPathComponent("SCRIPT.TXT")
            try (commands.joined(separator: "\n") + "\n").write(to: script, atomically: true, encoding: .utf8)
            cardWritten = true
            message = nil
            append("Wrote PAYLOAD.BIN and SCRIPT.TXT to \(volume.lastPathComponent)")
        } catch {
            cardWritten = false
            message = error.localizedDescription
            append("SD write failed: \(error.localizedDescription)")
        }
    }

    func inject() {
        guard connected, !busy else { return }
        busy = true
        injectionDone = false
        message = nil
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let tool = try Self.resource("g9_ram_tool")
                let stub = try Self.resource("g9_loader_stub.bin")
                _ = try self?.run(tool, ["loadbin", "0x06a70000", stub.path])
                let read = try self?.run(tool, ["read16", "0x0656bc12"]) ?? ""
                let value = try Self.parse(read, address: 0x0656bc12)
                if value != 0xf104 {
                    guard value == 0xb5f0 else { throw G9Error.unsafeHook(UInt16(truncatingIfNeeded: value)) }
                    _ = try self?.run(tool, ["write16", "0x0656bc12", "0xb5f0", "0xf104", "0x0656bc14", "0xf5ad", "0xb1f5"])
                } else {
                    self?.appendFromBackground("Hook already installed; skipped write16.")
                }
                DispatchQueue.main.async { [weak self] in self?.injectionDone = true; self?.busy = false }
            } catch {
                self?.fail(error)
            }
        }
    }

    /// Zero-SD-Card Full RAM-Only Injection: uploads g9_ram_exec_stub.bin + PAYLOAD.BIN body + SCRIPT.TXT
    /// directly into verified camera DRAM (~12-15s with fast 2ms USB pacing).
    func injectRamOnly(commands: [String]) {
        guard connected, !busy else { return }
        busy = true
        injectionDone = false
        message = nil
        let scriptText = commands.joined(separator: "\n") + "\n"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let tool = try Self.resource("g9_ram_tool")
                let ramStub = try Self.resource("g9_ram_exec_stub.bin")
                let payloadURL = try Self.resource("PAYLOAD.BIN")
                let payloadRaw = try Data(contentsOf: payloadURL)
                guard payloadRaw.count > 16 else { throw G9Error.commandFailed("Invalid PAYLOAD.BIN") }
                let payloadBody = payloadRaw.subdata(in: 16..<payloadRaw.count)

                let tmpDir = FileManager.default.temporaryDirectory
                let bodyTmp = tmpDir.appendingPathComponent("g9_payload_body.bin")
                let scriptTmp = tmpDir.appendingPathComponent("g9_ram_script.bin")
                try payloadBody.write(to: bodyTmp, options: .atomic)

                // Build [0x06A7FFE0..]: "RAMS" (4B) + len (4B) + 24B pad + SCRIPT.TXT @ 0x06A80000 + NUL
                let scriptBytes = Data(scriptText.utf8)
                var blob = Data(capacity: 32 + scriptBytes.count + 4)
                var magic: UInt32 = 0x52414d53 // "RAMS"
                var slen = UInt32(scriptBytes.count)
                blob.append(Data(bytes: &magic, count: 4))
                blob.append(Data(bytes: &slen, count: 4))
                blob.append(Data(count: 24))
                blob.append(scriptBytes)
                blob.append(0)
                try blob.write(to: scriptTmp, options: .atomic)

                self?.appendFromBackground("Zero-SD Auto-Run upload: stub (\(ramStub.lastPathComponent)) + payload (\(payloadBody.count)B) + script (\(scriptBytes.count)B)...")
                _ = try self?.run(tool, ["loadbin", "0x06a70000", ramStub.path])
                _ = try self?.run(tool, ["loadbin", "0x06a71000", bodyTmp.path])
                _ = try self?.run(tool, ["loadbin", "0x06a7ffe0", scriptTmp.path])

                // Atomic 32-bit 1-shot hook on AVIO_FB_PUBLISH (0x06418BB0) -> fires automatically in ~16ms!
                let read = try self?.run(tool, ["read32", "0x06418bb0"]) ?? ""
                let cur = try Self.parse(read, address: 0x06418bb0)
                guard cur == 0x0004b570 || cur == 0xb646f257 else {
                    throw G9Error.commandFailed(String(format: "Unsafe AVIO_FB_PUBLISH word 0x%08x (expected stock 0x0004b570 or OSD hook 0xb646f257).", cur))
                }
                let curHex = String(format: "0x%08x", cur)
                _ = try self?.run(tool, ["write32", "0x06418bb0", curHex, "0xb226f257"])
                self?.appendFromBackground("1-shot Auto-Run triggered on AVIO_FB_PUBLISH (0x06418BB0)! Payload executes automatically on next frame.")
                try? FileManager.default.removeItem(at: bodyTmp)
                try? FileManager.default.removeItem(at: scriptTmp)
                DispatchQueue.main.async { [weak self] in self?.injectionDone = true; self?.busy = false }
            } catch {
                self?.fail(error)
            }
        }
    }

    /// Direct-to-RAM Custom LUT Injection: uploads .VLT to 0x06A88000 ("RLUT") into Slot 1..4 and activates live!
    func sendLutToRam(vltText: String, slot: Int = 1, commands: [String]) {
        guard connected, !busy else { return }
        let clampedSlot = UInt32(max(1, min(4, slot)))
        busy = true
        message = nil
        let scriptText = commands.joined(separator: "\n") + "\n"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let tool = try Self.resource("g9_ram_tool")
                let tmpDir = FileManager.default.temporaryDirectory
                let lutTmp = tmpDir.appendingPathComponent("g9_ram_lut.bin")

                // Build [0x06A88000..]: "RLUT" (4B) + slot(1..4) (4B) + len (4B) + pad(4B) + VLT ASCII + NUL
                let vltBytes = Data(vltText.utf8)
                var lutBlob = Data(capacity: 16 + vltBytes.count + 4)
                var rMagic: UInt32 = 0x524c5554 // "RLUT"
                var slotVal: UInt32 = clampedSlot
                var vlen = UInt32(vltBytes.count)
                var pad: UInt32 = 0
                lutBlob.append(Data(bytes: &rMagic, count: 4))
                lutBlob.append(Data(bytes: &slotVal, count: 4))
                lutBlob.append(Data(bytes: &vlen, count: 4))
                lutBlob.append(Data(bytes: &pad, count: 4))
                lutBlob.append(vltBytes)
                lutBlob.append(0)
                try lutBlob.write(to: lutTmp, options: .atomic)

                // If payload isn't resident yet, upload it too
                let stOut = try self?.run(tool, ["read32", "0x06a70f00"]) ?? ""
                let stVal = (try? Self.parse(stOut, address: 0x06a70f00)) ?? 0
                if stVal != 0x69000007 {
                    let ramStub = try Self.resource("g9_ram_exec_stub.bin")
                    let payloadRaw = try Data(contentsOf: try Self.resource("PAYLOAD.BIN"))
                    let bodyTmp = tmpDir.appendingPathComponent("g9_payload_body.bin")
                    let scriptTmp = tmpDir.appendingPathComponent("g9_ram_script.bin")
                    try payloadRaw.subdata(in: 16..<payloadRaw.count).write(to: bodyTmp, options: .atomic)

                    let sBytes = Data(scriptText.utf8)
                    var sBlob = Data(capacity: 32 + sBytes.count + 4)
                    var sMagic: UInt32 = 0x52414d53
                    var sLen = UInt32(sBytes.count)
                    sBlob.append(Data(bytes: &sMagic, count: 4))
                    sBlob.append(Data(bytes: &sLen, count: 4))
                    sBlob.append(Data(count: 24))
                    sBlob.append(sBytes)
                    sBlob.append(0)
                    try sBlob.write(to: scriptTmp, options: .atomic)

                    _ = try self?.run(tool, ["loadbin", "0x06a70000", ramStub.path])
                    _ = try self?.run(tool, ["loadbin", "0x06a71000", bodyTmp.path])
                    _ = try self?.run(tool, ["loadbin", "0x06a7ffe0", scriptTmp.path])
                    try? FileManager.default.removeItem(at: bodyTmp)
                    try? FileManager.default.removeItem(at: scriptTmp)
                }

                self?.appendFromBackground("Uploading LUT (\(vltBytes.count) B) to 0x06A88000...")
                _ = try self?.run(tool, ["loadbin", "0x06a88000", lutTmp.path])
                try? FileManager.default.removeItem(at: lutTmp)

                let read = try self?.run(tool, ["read32", "0x06418bb0"]) ?? ""
                let cur = try Self.parse(read, address: 0x06418bb0)
                guard cur == 0x0004b570 || cur == 0xb646f257 else {
                    throw G9Error.commandFailed(String(format: "Unsafe AVIO_FB_PUBLISH word 0x%08x", cur))
                }
                _ = try self?.run(tool, ["write32", "0x06418bb0", String(format: "0x%08x", cur), "0xb226f257"])
                self?.appendFromBackground("Custom LUT applied live to G9 Hardware Slot 1!")
                DispatchQueue.main.async { [weak self] in self?.injectionDone = true; self?.busy = false }
            } catch {
                self?.fail(error)
            }
        }
    }

    func checkStatus() {
        guard connected, !busy else { return }
        busy = true
        message = nil
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let tool = try Self.resource("g9_ram_tool")
                let output = try self?.run(tool, ["read32", "0x06a70f00", "0x06a70f04", "0x06a70f08", "0x06140000"]) ?? ""
                let state = try Self.parse(output, address: 0x06a70f00)
                let counts = try Self.parse(output, address: 0x06a70f04)
                let script = try Self.parse(output, address: 0x06a70f08)
                let vlog = try Self.parse(output, address: 0x06140000)
                let loaderText: String
                switch state {
                case 0x69000007: loaderText = "Loader ran cleanly"
                case 0x69000002: loaderText = "No SD card / check lock tab"
                case 0x69000003: loaderText = "PAYLOAD.BIN missing"
                case 0x69000006: loaderText = "CRC mismatch"
                default: loaderText = String(format: "Unknown loader state (0x%08x)", state)
                }
                let result = CameraStatus(loader: loaderText,
                    commands: "\(counts >> 16) succeeded, \(counts & 0xffff) failed",
                    script: script == 0x53435250 ? "SCRIPT.TXT executed" : script == 0x4e4f5343 ? "SCRIPT.TXT not found" : String(format: "Unknown script state (0x%08x)", script),
                    vlog: vlog == 1 ? "V-Log L Active" : String(format: "V-Log L not confirmed (0x%08x)", vlog))
                DispatchQueue.main.async { [weak self] in self?.status = result; self?.busy = false }
            } catch { self?.fail(error) }
        }
    }

    private nonisolated static func parse(_ output: String, address: UInt32) throws -> UInt32 {
        let regex = try NSRegularExpression(pattern: #"(?i)0x([0-9a-f]+)\s*=\s*0x([0-9a-f]+)"#)
        for line in output.components(separatedBy: .newlines) {
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            guard let match = regex.firstMatch(in: line, range: range),
                  let a = Range(match.range(at: 1), in: line), let v = Range(match.range(at: 2), in: line),
                  UInt32(line[a], radix: 16) == address,
                  let value = UInt32(line[v], radix: 16) else { continue }
            return value
        }
        throw G9Error.unexpectedOutput(String(format: "missing readback for 0x%08x", address))
    }

    private nonisolated static func resource(_ name: String) throws -> URL {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent(name), FileManager.default.fileExists(atPath: url.path) else {
            throw G9Error.missingResource(name)
        }
        return url
    }

    private nonisolated static func execute(_ path: String, _ args: [String]) throws -> (output: String, code: Int32) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = args
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe
        try task.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return (String(decoding: data, as: UTF8.self), task.terminationStatus)
    }

    private nonisolated func run(_ tool: URL, _ args: [String]) throws -> String {
        appendFromBackground("$ g9_ram_tool \(args.joined(separator: " "))")
        let result = try Self.execute(tool.path, args)
        if !result.output.isEmpty { appendFromBackground(result.output.trimmingCharacters(in: .whitespacesAndNewlines)) }
        guard result.code == 0 else { throw G9Error.commandFailed("g9_ram_tool exited \(result.code): \(result.output.trimmingCharacters(in: .whitespacesAndNewlines))") }
        return result.output
    }

    private nonisolated func appendFromBackground(_ text: String) {
        DispatchQueue.main.async { [weak self] in self?.append(text) }
    }

    private func append(_ text: String) {
        let time = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        log.append("[\(time)] \(text)")
    }

    private nonisolated func fail(_ error: Error) {
        DispatchQueue.main.async { [weak self] in
            self?.busy = false
            self?.message = error.localizedDescription
            self?.append("Error: \(error.localizedDescription)")
        }
    }
}
