import SwiftUI

struct ContentView: View {
    @StateObject private var service = G9Service()
    @StateObject private var stackMerger = FocusStackMerger()
    @StateObject private var lutConverter = CubeToVLTConverter()
    @State private var selectedVolume: URL?
    @State private var showHelp = false
    @State private var showLog = false

    @State private var vlog = true
    @State private var nolimit = true
    @State private var hevcVlog = true
    @State private var lutAllModes = true
    @State private var allI4K30 = true
    @State private var allI4K24 = true
    @State private var allIFHD60 = true
    @State private var allIFHD30 = true
    @State private var allIFHD24 = true
    @State private var anamorphic = false
    @State private var boost60 = false
    @State private var boost30 = false
    @State private var boostHEVC = false
    @State private var bitrate60 = 150
    @State private var bitrate30 = 150
    @State private var bitrateHEVC = 72
    @State private var frameGuide = "off"
    @State private var guideColor = "0xffffffe0"
    @State private var hideInMenu = true
    @State private var magicMenu = true
    @State private var writeLog = true
    @State private var btnHook = false

    private var commands: [String] {
        var result: [String] = []
        for (enabled, command) in [(vlog, "vlog on"), (nolimit, "nolimit on"), (hevcVlog, "hevc_vlog on"),
            (lutAllModes, "lut_all on"),
            (allI4K30, "alli_4k30 on"), (allI4K24, "alli_4k24 on"), (allIFHD60, "alli_fhd60 on"),
            (allIFHD30, "alli_fhd30 on"), (allIFHD24, "alli_fhd24 on"), (anamorphic, "anamo_6k on")] {
            if enabled { result.append(command) }
        }
        if boost60 { result.append("br_4k60 \(bitrate60)") }
        if boost30 { result.append("br_4k30_10b \(bitrate30)") }
        if boostHEVC { result.append("br_hevc \(bitrateHEVC)") }
        result.append(hideInMenu ? "hide_in_menu on" : "hide_in_menu off")
        if frameGuide != "off" {
            result.append("guide_color \(guideColor)")
            result.append("guide \(frameGuide)")
        } else {
            result.append("guide off")
        }
        if magicMenu {
            result.append("magicmenu on")
        } else if btnHook {
            result.append("btnhook on")
        }
        if writeLog { result.append("log on") }
        return result
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                section(title: "1  Prepare SD Card", subtitle: "One-time setup: copy the script kit to a removable card") {
                    HStack {
                        Picker("SD card", selection: $selectedVolume) {
                            Text("Select a card").tag(URL?.none)
                            ForEach(service.volumes, id: \.path) { volume in
                                Text(volume.lastPathComponent).tag(Optional(volume))
                            }
                        }
                        Button("Refresh") {
                            service.refreshVolumes()
                            if let selectedVolume, !service.volumes.contains(selectedVolume) { self.selectedVolume = nil }
                        }
                    }
                    if service.volumes.isEmpty {
                        Text("No mounted removable volumes found. Insert your SD card, then refresh.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    GroupBox("Core") {
                        VStack(alignment: .leading, spacing: 7) {
                            Toggle("V-Log L + View Assist + Waveform Monitor", isOn: $vlog)
                            Toggle("Remove 10-min 4K60 & 29m59s recording time limits", isOn: $nolimit)
                            Toggle("V-Log L & all Photo Styles in 10-bit HEVC", isOn: $hevcVlog)
                            Toggle("Unlock Hardware 3D LUT View Assist in all Photo Styles", isOn: $lutAllModes)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
                    }
                    GroupBox("ALL-Intra 10-bit 4:2:2 Modes") {
                        VStack(alignment: .leading, spacing: 7) {
                            Toggle("UHD 4K 30p 400 Mbps ALL-I", isOn: $allI4K30)
                            Toggle("UHD 4K 24p 400 Mbps ALL-I", isOn: $allI4K24)
                            Toggle("FHD 60p 200 Mbps ALL-I", isOn: $allIFHD60)
                            Toggle("FHD 30p 200 Mbps ALL-I", isOn: $allIFHD30)
                            Toggle("FHD 24p 200 Mbps ALL-I", isOn: $allIFHD24)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
                    }
                    GroupBox("Experimental") {
                        Toggle("6K Open-Gate Anamorphic 4992×3744 30p 200M 10-bit HEVC", isOn: $anamorphic)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(4)
                    }
                    GroupBox("Live-View OSD Frame Guides (Tier 4)") {
                        VStack(alignment: .leading, spacing: 8) {
                            Picker("Aspect Guide", selection: $frameGuide) {
                                Text("Off").tag("off")
                                Text("2.39:1 CinemaScope").tag("239")
                                Text("2.00:1 Univisium").tag("200")
                                Text("1.85:1 Theatrical Flat").tag("185")
                                Text("9:16 Vertical (Reels / TikTok)").tag("916")
                                Text("4:5 Instagram Portrait").tag("45")
                                Text("1:1 Square").tag("11")
                                Text("Rule of Thirds (3×3)").tag("thirds")
                                Text("Center Crosshair").tag("cross")
                            }
                            Picker("Guide Color", selection: $guideColor) {
                                Text("Crisp White").tag("0xffffffe0")
                                Text("Cinema Gold").tag("0xffc000e0")
                                Text("Electric Cyan").tag("0x00ffffe0")
                                Text("Tally Red").tag("0xff3030e0")
                            }.disabled(frameGuide == "off")
                            Toggle("Auto-hide frame guides in Menus & Playback", isOn: $hideInMenu)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
                    }
                    GroupBox("G9 Magic Menu & Scripting (Tier 2 + 4)") {
                        VStack(alignment: .leading, spacing: 7) {
                            Toggle("Enable On-Camera Magic Menu (press WB to open/close)", isOn: $magicMenu)
                            Toggle("Write status & key log to \\PRIVATE\\G9_MOD\\LOG.TXT", isOn: $writeLog)
                            Toggle("Live-View Button Hook only (press Q.MENU 3× to reload)", isOn: $btnHook)
                                .disabled(magicMenu)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
                    }
                    GroupBox("Optional Bitrate Boost") {
                        VStack(spacing: 9) {
                            bitrateRow("4K 60p", enabled: $boost60, value: $bitrate60, range: 150...400)
                            bitrateRow("4K 30p/24p 10-bit LongGOP", enabled: $boost30, value: $bitrate30, range: 150...400)
                            bitrateRow("4K 30p HEVC", enabled: $boostHEVC, value: $bitrateHEVC, range: 72...250)
                        }.padding(4)
                    }
                    HStack {
                        Button("Write Files to SD Card") {
                            if let selectedVolume { service.writeCard(volume: selectedVolume, commands: commands) }
                        }.buttonStyle(.borderedProminent).disabled(selectedVolume == nil)
                        if service.cardWritten {
                            Label("SD card ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        }
                    }
                }
                section(title: "2  Inject Loader into Camera RAM", subtitle: "Repeat after each cold boot — Auto-Run (No SD Card, ~15s) or SD-Card (3s)") {
                    HStack(spacing: 10) {
                        Button("Auto-Run Direct to RAM (No SD Card)") { service.injectRamOnly(commands: commands) }
                            .buttonStyle(.borderedProminent).disabled(!service.connected || service.busy)
                        Button("Inject via SD Card (3s)") { service.inject() }
                            .disabled(!service.connected || service.busy)
                        Button("Check Status") { service.checkStatus() }
                            .disabled(!service.connected || service.busy)
                        if service.busy { ProgressView().controlSize(.small) }
                    }
                    if service.injectionDone {
                        Label("Done! If you used Auto-Run, the G9 is already unlocked (just unplug USB!). If you used SD-Card mode, open Menu → Setup → Activate → Import Activation Code → Yes.", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green).fixedSize(horizontal: false, vertical: true)
                    }
                    if let status = service.status {
                        VStack(alignment: .leading, spacing: 5) {
                            Label(status.loader, systemImage: "cpu")
                            Label(status.commands, systemImage: "number")
                            Label(status.script, systemImage: "doc.text")
                            Label(status.vlog, systemImage: "camera")
                        }.font(.callout).padding(.top, 5)
                    }
                }
                section(title: "3  Merge Focus Stack (20MP / 80MP RAW & JPEG)",
                        subtitle: "Align focus breathing & blend F-STACK slices into 1 tack-sharp 20MP or 80MP image") {
                    HStack(spacing: 10) {
                        Button("Choose Photos / Folder...") { stackMerger.pickFiles() }
                            .disabled(stackMerger.isMerging)
                        if let selectedVolume {
                            Button("Grab Latest from SD Card") { stackMerger.loadLatestFromSD(volume: selectedVolume) }
                                .disabled(stackMerger.isMerging)
                        }
                        Spacer()
                        if !stackMerger.selectedFiles.isEmpty {
                            Text("\(stackMerger.selectedFiles.count) photos selected")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 16) {
                        Toggle("Align focus breathing", isOn: $stackMerger.alignFrames)
                            .disabled(stackMerger.isMerging)
                        Picker("Output", selection: $stackMerger.outputFormat) {
                            ForEach(StackOutputFormat.allCases) { fmt in
                                Text(fmt.rawValue).tag(fmt)
                            }
                        }.frame(width: 240).disabled(stackMerger.isMerging)
                    }
                    HStack(spacing: 12) {
                        Button("Merge into 1 Image") { stackMerger.startMerge() }
                            .buttonStyle(.borderedProminent)
                            .disabled(stackMerger.selectedFiles.count < 2 || stackMerger.isMerging)
                        if stackMerger.isMerging {
                            ProgressView(value: stackMerger.progress).frame(width: 160)
                        }
                        if let outURL = stackMerger.outputURL {
                            Button("Reveal in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([outURL])
                            }
                        }
                    }
                    if !stackMerger.statusText.isEmpty {
                        Text(stackMerger.statusText).font(.caption).foregroundStyle(.secondary)
                    }
                    if let err = stackMerger.errorMessage {
                        Label(err, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.red)
                    }
                }
                section(title: "5  Custom LUT Converter (.cube → Panasonic .VLT)", subtitle: "Resample any 17³ / 33³ / 65³ .cube LUT to Panasonic 17×17×17 12-bit .VLT for native G9 V-Log L View Assist") {
                    HStack(spacing: 12) {
                        Button("Choose .cube LUT…") { lutConverter.chooseCubeFile() }
                        TextField("Name (≤8)", text: $lutConverter.outputName)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 110)
                        Text(".VLT → \(lutConverter.sanitizedFileName)")
                            .font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 12) {
                        if let selectedVolume {
                            Button("Write .VLT to SD Card Root") { lutConverter.writeToSDCard(volume: selectedVolume) }
                                .buttonStyle(.borderedProminent)
                                .disabled(!lutConverter.isReady)
                        }
                        Button("Save .VLT…") { lutConverter.saveToDisk() }
                            .disabled(!lutConverter.isReady)
                        if let saved = lutConverter.lastSavedURL {
                            Button("Reveal in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([saved])
                            }
                        }
                    }
                    if !lutConverter.statusText.isEmpty {
                        Text(lutConverter.statusText).font(.caption).foregroundStyle(.secondary)
                    }
                    if let err = lutConverter.errorMessage {
                        Label(err, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.red)
                    }
                }
                if let message = service.message {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
                DisclosureGroup("Activity Log", isExpanded: $showLog) {
                    ScrollView {
                        Text(service.log.isEmpty ? "No activity yet." : service.log.joined(separator: "\n"))
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(height: 125).padding(8).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
                }
            }.padding(22).frame(maxWidth: 760)
        }
        .onAppear { service.start() }
        .onDisappear { service.stop() }
        .onChange(of: commands) { _ in service.cardWritten = false }
        .onChange(of: selectedVolume) { _ in service.cardWritten = false }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Lumix G9 RAM Unlocker").font(.title2.bold())
            Label("100% volatile RAM-only — powering the camera OFF restores stock firmware. Never flashes NAND/EEPROM.", systemImage: "shield.lefthalf.filled")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack {
                Label(service.connected ? "DC-G9 Connected (Service USB)" : "Waiting for DC-G9 in Service Mode",
                      systemImage: service.connected ? "checkmark.circle.fill" : "circle.dotted")
                    .foregroundStyle(service.connected ? .green : .secondary)
                Button("? How to enter service mode") { showHelp = true }
                    .buttonStyle(.link).popover(isPresented: $showHelp) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Original DC-G9 service mode").font(.headline)
                            Text("1. Insert a card in slot 1 and use a charged battery. Set mode dial to P and drive dial to Single.")
                            Text("2. Hold Playback and AF/AE LOCK while switching the camera on.")
                            Text("3. Connect USB to the Mac.")
                            Text("Power off to leave this mode.").foregroundStyle(.secondary)
                        }.frame(width: 340).padding(18)
                    }
            }.font(.callout)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func section<Content: View>(title: String, subtitle: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
            content()
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private func bitrateRow(_ title: String, enabled: Binding<Bool>, value: Binding<Int>, range: ClosedRange<Int>) -> some View {
        HStack {
            Toggle(title, isOn: enabled).frame(maxWidth: .infinity, alignment: .leading)
            Stepper(value: value, in: range, step: 1) {
                Text("\(value.wrappedValue) Mbps").monospacedDigit().frame(width: 85, alignment: .trailing)
            }.disabled(!enabled.wrappedValue)
        }
    }
}
