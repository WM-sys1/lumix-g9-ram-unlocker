import Foundation
import CoreGraphics
import UIKit

/// Full Panasonic Lumix DC-G9 (v2.7) Wi-Fi Live View & cam.cgi controller.
/// Handles zero-buffer UDP MJPEG streaming, smooth debounced exposure/WB/style sliders,
/// touch-to-AF, manual focus pull, and photo/video capture.
@MainActor
final class LumixCameraClient: ObservableObject {
    @Published var cameraIP: String = "192.168.54.1"
    @Published var connected = false
    @Published var isRecording = false
    @Published var latestFrame: CGImage?
    @Published var fps: Double = 0
    @Published var frameDeltaMs: Double = 0
    @Published var streamWidth: Int = 0
    @Published var streamHeight: Int = 0
    @Published var streamFrameKB: Int = 0
    @Published var batteryText: String = "--"
    @Published var statusMessage: String = "Connect iPhone Wi-Fi to DC-G9, then tap Connect"
    /// Live-view stream size negotiated with the camera ("uhd"/"fhd"/"vga"/"qvga").
    @Published var liveViewSize: String = "vga"
    @Published var sharpenEnabled: Bool = true
    @Published var sharpenAmount: Float = 0.70
    @Published var debugLog: String = ""

    // Exposure & Cinema Controls (smooth slider indices)
    @Published var isoIndex: Int = 7         // 400 (0=auto, 1=i_iso)
    @Published var shutterIndex: Int = 12    // 1/50 (0=auto)
    @Published var apertureIndex: Int = 6    // f/2.8 (0=auto)
    @Published var evIndex: Int = 15         // 0.0 EV
    @Published var wbModeIndex: Int = 0      // Auto
    @Published var kelvin: Int = 5600        // 2500..10000K
    @Published var styleIndex: Int = 0       // Standard
    @Published var focusModeIndex: Int = 0   // 0=AFS, 1=AFF, 2=AFC
    @Published var afAreaIndex: Int = 0      // 0=1-Area, 1=225-Area, 2=Face/Eye, 3=Track, 4=Pinpoint

    static let focusModes: [(label: String, api: String)] = [
        ("AFS", "afs"), ("AFF", "aff"), ("AFC", "afc")
    ]
    static let afAreas: [(label: String, api: String)] = [
        ("1-Area", "1area"), ("225-Area", "225area"), ("Face/Eye", "facedetection"),
        ("Track", "aftracking"), ("Pinpoint", "pinpoint")
    ]

    // Metal Monitor Tools
    @Published var vlogAssist = false
    @Published var peakingMode: Int = 0      // 0=Off, 1=Red, 2=Green, 3=Cyan, 4=Yellow
    @Published var peakingThresh: Float = 0.18
    @Published var zebraMode: Int = 0        // 0=Off, 1=90%, 2=95%, 3=100%
    @Published var falseColor = false
    @Published var frameGuide: Int = 0       // 0=Off, 1=2.39, 2=2.00, 3=1.85, 4=9:16, 5=4:5, 6=1:1, 7=Thirds

    // Touch-AF reticle feedback
    @Published var focusPoint: CGPoint?

    // G9 Magic Menu RAM-Bridge State
    @Published var modBitrate4K60: Int = 150 // 150..300 Mbps
    @Published var modLastStatus: String = ""

    static let isoValues = [
        "auto", "i_iso", "100", "125", "160", "200", "250", "320", "400", "500", "640",
        "800", "1000", "1250", "1600", "2000", "2500", "3200", "4000", "5000", "6400", "12800", "25600"
    ]
    static let shutterValues: [(label: String, api: String)] = [
        ("AUTO", "auto"),
        ("1/16000", "3584/256"), ("1/8000", "3328/256"), ("1/4000", "3072/256"),
        ("1/2000", "2816/256"), ("1/1000", "2560/256"), ("1/500", "2304/256"),
        ("1/250", "2048/256"), ("1/125", "1792/256"), ("1/100", "1707/256"),
        ("1/80", "1621/256"), ("1/60", "1536/256"), ("1/50", "1451/256"),
        ("1/40", "1365/256"), ("1/30", "1280/256"), ("1/25", "1195/256"),
        ("1/15", "1024/256"), ("1/8", "768/256"), ("1/4", "512/256"),
        ("1/2", "256/256"), ("1\"", "0/256"), ("2\"", "-256/256"), ("4\"", "-512/256")
    ]
    static let apertureValues: [(label: String, api: String)] = [
        ("AUTO", "auto"),
        ("f/1.2", "136/256"), ("f/1.4", "256/256"), ("f/1.7", "392/256"),
        ("f/2.0", "512/256"), ("f/2.5", "683/256"), ("f/2.8", "768/256"),
        ("f/3.5", "939/256"), ("f/4.0", "1024/256"), ("f/4.5", "1109/256"),
        ("f/5.6", "1280/256"), ("f/6.3", "1365/256"), ("f/7.1", "1451/256"),
        ("f/8.0", "1536/256"), ("f/11", "1792/256"), ("f/16", "2048/256"), ("f/22", "2304/256")
    ]
    static let evValues: [(label: String, api: String)] = (-15...15).map { step in
        let ev = Double(step) / 3.0
        let sign = step > 0 ? "+" : ""
        return (String(format: "%@%.1f", sign, ev), "\(step)/3")
    }
    static let wbModes: [(label: String, api: String)] = [
        ("AWB", "auto"), ("Day", "daylight"), ("Cloud", "cloudy"),
        ("Shade", "shade"), ("Tung", "halogen"), ("Kelvin", "color_temp")
    ]
    static let photoStyles: [(label: String, api: String)] = [
        ("STD", "standard"), ("V-Log L", "vlog_gamma"), ("CineD", "cinelike_d"),
        ("CineV", "cinelike_v"), ("NAT", "natural"), ("MONO", "monochrome")
    ]

    private let stream = LumixUDPStream()
    private let session: URLSession
    private var keepAliveTask: Task<Void, Never>?
    private var debounceTasks: [String: Task<Void, Never>] = [:]
    private let udpPort: UInt16 = 49199

    init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 2.5
        cfg.timeoutIntervalForResource = 4.0
        self.session = URLSession(configuration: cfg)

        stream.onFrame = { [weak self] cg, deltaMs, jpegBytes in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.latestFrame = cg
                self.streamWidth = cg.width
                self.streamHeight = cg.height
                self.streamFrameKB = max(1, (jpegBytes + 512) / 1024)
                let clamped = max(1.0, min(500.0, deltaMs))
                self.frameDeltaMs = self.frameDeltaMs == 0 ? clamped : (self.frameDeltaMs * 0.8 + clamped * 0.2)
                self.fps = 1000.0 / max(1.0, self.frameDeltaMs)
            }
        }
        stream.onError = { [weak self] err in
            Task { @MainActor [weak self] in self?.statusMessage = err }
        }
    }

    private func appendLog(_ line: String) {
        if debugLog.count > 2500 { debugLog = String(debugLog.suffix(1500)) }
        debugLog += (debugLog.isEmpty ? "" : "\n") + line
    }

    func connect() {
        statusMessage = "Handshaking with \(cameraIP)..."
        debugLog = ""
        Task {
            do {
                // 1. Panasonic DC-G9 requires accctrl req_acc handshake before remote control is granted!
                let uuid = "4D454930-0100-1000-8001-020000000001"
                let reqAccQuery = "mode=accctrl&type=req_acc&value=\(uuid)&value2=G9Monitor"
                var accReply = try await cgi(reqAccQuery)
                appendLog("req_acc -> \(accReply.prefix(80))")

                // If camera asks for confirmation on its LCD ("ok_under_research"), poll until user taps Yes
                if accReply.contains("ok_under_research") {
                    statusMessage = "Approve 'G9Monitor' on G9 LCD..."
                    for _ in 0..<20 {
                        try await Task.sleep(nanoseconds: 1_000_000_000)
                        accReply = try await cgi(reqAccQuery)
                        appendLog("req_acc poll -> \(accReply.prefix(80))")
                        if !accReply.contains("ok_under_research") { break }
                    }
                }
                if accReply.contains("err_") {
                    throw NSError(domain: "Lumix", code: 1, userInfo: [NSLocalizedDescriptionKey: "Camera rejected access: \(accReply)"])
                }

                // 2. Request capability & curmenu info (initializes G9 remote setting state)
                let cap = try? await cgi("mode=getinfo&type=capability")
                appendLog("capability -> \((cap ?? "nil").prefix(60))")
                let curm = try? await cgi("mode=getinfo&type=curmenu")
                appendLog("curmenu -> \((curm ?? "nil").prefix(300))")

                // 3. Enter Live View Remote Shooting mode ("Under remote control" on G9 LCD)
                let recReply = try await cgi("mode=camcmd&value=recmode")
                appendLog("recmode -> \(recReply.prefix(80))")
                if recReply.contains("err_") {
                    throw NSError(domain: "Lumix", code: 2, userInfo: [NSLocalizedDescriptionKey: "recmode failed: \(recReply)"])
                }

                // 4. Negotiate the best Live View size the camera supports,
                //    then open the UDP socket BEFORE startstream. Unsupported
                //    values only answer err_param and change nothing.
                let best = await bestLiveViewSize(curmenu: curm)
                liveViewSize = best
                let szReply = try? await cgi("mode=setsetting&type=liveviewsize&value=\(best)")
                appendLog("liveviewsize=\(best) -> \((szReply ?? "nil").prefix(60))")
                if let r = szReply, r.contains("err_") {
                    liveViewSize = "vga"
                    let fb = try? await cgi("mode=setsetting&type=liveviewsize&value=vga")
                    appendLog("fallback liveviewsize=vga -> \((fb ?? "nil").prefix(60))")
                }

                stream.start(port: udpPort)
                let stReply = try await cgi("mode=startstream&value=\(udpPort)")
                appendLog("startstream -> \(stReply.prefix(80))")
                if stReply.contains("err_") {
                    throw NSError(domain: "Lumix", code: 3, userInfo: [NSLocalizedDescriptionKey: "startstream failed: \(stReply)"])
                }

                connected = true
                statusMessage = "Live View connected (\(liveViewSize.uppercased()) UDP :\(udpPort))"
                startKeepAlive()
            } catch {
                stream.stop()
                connected = false
                statusMessage = "Connect failed: \(error.localizedDescription)"
                appendLog("ERROR: \(error.localizedDescription)")
            }
        }
    }

    func disconnect() {
        keepAliveTask?.cancel()
        keepAliveTask = nil
        stream.stop()
        if connected {
            Task { _ = try? await cgi("mode=stopstream") }
        }
        connected = false
        statusMessage = "Disconnected"
    }

    private func startKeepAlive() {
        keepAliveTask?.cancel()
        keepAliveTask = Task {
            while !Task.isCancelled && connected {
                if let xml = try? await cgi("mode=getstate") {
                    parseStateXML(xml)
                }
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
    }

    private func parseStateXML(_ xml: String) {
        if let batt = extractTag(xml, "batt") {
            batteryText = batt.replacingOccurrences(of: "/3", with: "/3")
        }
        if let rec = extractTag(xml, "rec") {
            isRecording = (rec == "on")
        }
    }

    private func extractTag(_ xml: String, _ tag: String) -> String? {
        guard let r1 = xml.range(of: "<\(tag)>"),
              let r2 = xml.range(of: "</\(tag)>", range: r1.upperBound..<xml.endIndex) else { return nil }
        return String(xml[r1.upperBound..<r2.lowerBound])
    }

    // --- Smooth Debounced Control Setters ---
    func setISO(index: Int) {
        isoIndex = max(0, min(Self.isoValues.count - 1, index))
        let val = Self.isoValues[isoIndex]
        debouncedSend(key: "iso", queries: [
            "mode=setsetting&type=iso&value=\(val)",
            "mode=setsetting&type=sensitivity&value=\(val)"
        ])
    }

    func setShutter(index: Int) {
        shutterIndex = max(0, min(Self.shutterValues.count - 1, index))
        let val = Self.shutterValues[shutterIndex].api
        debouncedSend(key: "ss", queries: [
            "mode=setsetting&type=shtrspeed&value=\(val)"
        ])
    }

    func setAperture(index: Int) {
        apertureIndex = max(0, min(Self.apertureValues.count - 1, index))
        let val = Self.apertureValues[apertureIndex].api
        debouncedSend(key: "ap", queries: [
            "mode=setsetting&type=focal&value=\(val)",
            "mode=setsetting&type=aperture&value=\(val)"
        ])
    }

    func setEV(index: Int) {
        evIndex = max(0, min(Self.evValues.count - 1, index))
        let val = Self.evValues[evIndex].api
        debouncedSend(key: "ev", queries: [
            "mode=setsetting&type=exposure&value=\(val)"
        ])
    }

    func setWBMode(index: Int) {
        wbModeIndex = max(0, min(Self.wbModes.count - 1, index))
        let api = Self.wbModes[wbModeIndex].api
        if api == "color_temp" {
            debouncedSend(key: "wb", queries: [
                "mode=setsetting&type=whitebalance&value=color_temp&value2=\(kelvin)",
                "mode=setsetting&type=wb_k&value=\(kelvin)"
            ])
        } else {
            debouncedSend(key: "wb", queries: [
                "mode=setsetting&type=whitebalance&value=\(api)"
            ])
        }
    }

    func setKelvin(_ k: Int) {
        kelvin = max(2500, min(10000, (k / 100) * 100))
        wbModeIndex = Self.wbModes.count - 1
        debouncedSend(key: "wb", queries: [
            "mode=setsetting&type=whitebalance&value=color_temp&value2=\(kelvin)",
            "mode=setsetting&type=wb_k&value=\(kelvin)"
        ])
    }

    func setPhotoStyle(index: Int) {
        styleIndex = max(0, min(Self.photoStyles.count - 1, index))
        let api = Self.photoStyles[styleIndex].api
        debouncedSend(key: "style", queries: [
            "mode=setsetting&type=colormode&value=\(api)",
            "mode=setsetting&type=ph_sty&value=\(api)"
        ])
    }

    // --- Focus & Capture ---
    func touchFocus(normalized: CGPoint) {
        guard connected else { return }
        focusPoint = normalized
        let x = max(1, min(999, Int((normalized.x * 1000.0).rounded())))
        let y = max(1, min(999, Int((normalized.y * 1000.0).rounded())))
        Task {
            // DC-G9 advertises <camspec>touch_command_auto</camspec>: send a SINGLE touch command (no value2/oneshot_af spam!)
            let r = try? await cgi("mode=camctrl&type=touch&value=\(x)/\(y)")
            appendLog("touch \(x)/\(y) -> \((r ?? "nil").prefix(60))")
        }
        Task {
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            if focusPoint == normalized { focusPoint = nil }
        }
    }

    func setAFArea(index: Int) {
        afAreaIndex = max(0, min(Self.afAreas.count - 1, index))
        let api = Self.afAreas[afAreaIndex].api
        Task {
            let r = try? await cgi("mode=setsetting&type=afmode&value=\(api)")
            appendLog("afmode=\(api) -> \((r ?? "nil").prefix(60))")
        }
    }

    // --- G9 Magic Menu Wi-Fi RAM Bridge (requires PAYLOAD.BIN injected) ---
    // Note: req_acc pauses the G9's active UDP live view stream, so we always immediately
    // re-assert recmode + startstream afterward so live view never stays frozen!
    func sendG9Mod(_ cmd: String) {
        guard connected else { return }
        modLastStatus = "Sent G9M:\(cmd)"
        Task {
            let r = try? await cgi("mode=accctrl&type=req_acc&value=4D454930-0100-1000-8001-020000000001&value2=G9M:\(cmd)")
            appendLog("G9M:\(cmd) -> \((r ?? "nil").prefix(60))")
            try? await Task.sleep(nanoseconds: 120_000_000)
            _ = try? await cgi("mode=camcmd&value=recmode")
            _ = try? await cgi("mode=startstream&value=\(udpPort)")
        }
    }

    /// Pause UDP Live View and switch the G9 into Wi-Fi Playback mode for fast SD card photo retrieval.
    func enterPlaybackMode() async -> Bool {
        guard connected else { return false }
        keepAliveTask?.cancel()
        stream.stop()
        _ = try? await cgi("mode=stopstream")
        let reply = (try? await cgi("mode=camcmd&value=playmode")) ?? ""
        appendLog("playmode -> \(reply.prefix(60))")
        try? await Task.sleep(nanoseconds: 150_000_000)
        return !reply.contains("err_")
    }

    /// Return the highest-quality liveviewsize the camera offers.
    /// Priority: uhd > fhd > vga > qvga. Sizes advertised in curmenu
    /// (menu_item_id_liveviewsize_<value>) are preferred; otherwise probe
    /// harmlessly - an unsupported value just answers err_param.
    private func bestLiveViewSize(curmenu: String?) async -> String {
        let priority = ["uhd", "fhd", "vga", "qvga", "qvgg"]
        if let menu = curmenu, menu.contains("liveviewsize") {
            let supported = priority.filter { menu.contains("liveviewsize_\($0)") }
            if let best = supported.first {
                appendLog("camera offers liveviewsize: \(supported.joined(separator: ", ")) -> using \(best)")
                return best
            }
        }
        for size in ["uhd", "fhd", "vga"] {
            if let r = try? await cgi("mode=setsetting&type=liveviewsize&value=\(size)"),
               r.contains("ok") {
                appendLog("probe liveviewsize=\(size) -> ok")
                return size
            }
        }
        appendLog("no liveviewsize larger than vga available; using vga")
        return "vga"
    }

    /// Return the G9 from Playback mode back to Live View and restart the UDP stream.
    func resumeLiveView() async {
        guard connected else { return }
        _ = try? await cgi("mode=camcmd&value=recmode")
        _ = try? await cgi("mode=setsetting&type=liveviewsize&value=\(liveViewSize)")
        stream.start(port: udpPort)
        _ = try? await cgi("mode=startstream&value=\(udpPort)")
        keepAliveTask?.cancel()
        keepAliveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard let self, self.connected else { break }
                _ = try? await self.cgi("mode=getstate")
            }
        }
    }

    func setModBitrate4K60(_ mbps: Int) {
        let clamped = max(150, min(300, (mbps / 10) * 10))
        modBitrate4K60 = clamped
        debounceTasks["mod_br60"]?.cancel()
        debounceTasks["mod_br60"] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled, let self else { return }
            self.sendG9Mod("BR60:\(clamped)")
        }
    }

    func setFocusMode(index: Int) {
        focusModeIndex = max(0, min(Self.focusModes.count - 1, index))
        let api = Self.focusModes[focusModeIndex].api
        Task {
            let r1 = try? await cgi("mode=setsetting&type=focusmode2&value=\(api)")
            appendLog("focusmode2=\(api) -> \((r1 ?? "nil").prefix(60))")
            if (r1 ?? "").contains("err_") {
                let r2 = try? await cgi("mode=setsetting&type=focusmode&value=\(api)")
                appendLog("focusmode=\(api) -> \((r2 ?? "nil").prefix(60))")
            }
        }
    }

    func focusStep(_ cmd: String) {
        // Note: On DC-G9, manual focus steps (tele-fast/tele-normal/wide-normal/wide-fast) require the camera's physical lever on MF
        Task {
            let r = try? await cgi("mode=camctrl&type=focus&value=\(cmd)")
            appendLog("focus \(cmd) -> \((r ?? "nil").prefix(60))")
        }
    }

    func oneShotAF() {
        Task {
            let r = try? await cgi("mode=camcmd&value=oneshot_af")
            appendLog("oneshot_af -> \((r ?? "nil").prefix(60))")
        }
    }

    func resetTouchAF() {
        focusPoint = nil
        Task {
            let r = try? await cgi("mode=camctrl&type=touch_release")
            appendLog("touch_release -> \((r ?? "nil").prefix(60))")
        }
    }

    func toggleRecord() {
        let cmd = isRecording ? "video_recstop" : "video_recstart"
        isRecording.toggle()
        Task {
            let r = try? await cgi("mode=camcmd&value=\(cmd)")
            appendLog("\(cmd) -> \((r ?? "nil").prefix(50))")
        }
    }

    func capturePhoto() {
        Task {
            let r = try? await cgi("mode=camcmd&value=capture")
            appendLog("capture -> \((r ?? "nil").prefix(50))")
        }
    }

    private func debouncedSend(key: String, queries: [String]) {
        guard connected else { return }
        debounceTasks[key]?.cancel()
        debounceTasks[key] = Task {
            try? await Task.sleep(nanoseconds: 110_000_000)
            guard !Task.isCancelled else { return }
            for q in queries {
                if let reply = try? await cgi(q) {
                    appendLog("\(q.replacingOccurrences(of: "mode=setsetting&", with: "")) -> \(reply.prefix(50))")
                    if !reply.contains("err_") { break }
                }
            }
        }
    }

    private func cgi(_ query: String) async throws -> String {
        guard let url = URL(string: "http://\(cameraIP)/cam.cgi?\(query)") else {
            throw URLError(.badURL)
        }
        let (data, _) = try await session.data(from: url)
        return String(decoding: data, as: UTF8.self)
    }
}
