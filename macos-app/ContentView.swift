import SwiftUI
import AppKit

private enum G9Theme {
    static let board   = Color(red: 0.043, green: 0.043, blue: 0.043) // #0B0B0B
    static let ground  = Color(red: 0.055, green: 0.055, blue: 0.055) // #0E0E0E
    static let surface = Color(red: 0.082, green: 0.082, blue: 0.082) // #151515
    static let panel   = Color(red: 0.110, green: 0.110, blue: 0.110) // #1C1C1C
    static let border  = Color(red: 0.165, green: 0.165, blue: 0.165) // #2A2A2A
    static let dim     = Color(red: 0.573, green: 0.573, blue: 0.573) // #929292
    static let light   = Color(red: 0.769, green: 0.769, blue: 0.769) // #C4C4C4
    static let needle  = Color(red: 0.937, green: 0.937, blue: 0.937) // #EFEFEF
    static let signal  = Color(red: 0.784, green: 0.137, blue: 0.200) // #C82333
    static let ok      = Color(red: 0.204, green: 0.780, blue: 0.349) // #34C759
}

struct ContentView: View {
    @StateObject private var service = G9Service()
    @StateObject private var stackMerger = FocusStackMerger()
    @StateObject private var lutConverter = CubeToVLTConverter()
    @State private var selectedVolume: URL?
    @State private var showCustomize = false
    @State private var showLutDrawer = false
    @State private var showStackDrawer = false
    @State private var showSDDrawer = false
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
    @State private var automations = false
    @State private var writeLog = false

    private var commands: [String] {
        var result: [String] = []
        for (enabled, command) in [
            (vlog, "vlog on"), (nolimit, "nolimit on"), (hevcVlog, "hevc_vlog on"),
            (lutAllModes, "lut_all on"),
            (allI4K30, "alli_4k30 on"), (allI4K24, "alli_4k24 on"),
            (allIFHD60, "alli_fhd60 on"), (allIFHD30, "alli_fhd30 on"), (allIFHD24, "alli_fhd24 on"),
            (anamorphic, "anamo_6k on")
        ] {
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
        if magicMenu { result.append("magicmenu on") }
        result.append(automations ? "automations on" : "automations off")
        if writeLog { result.append("log on") }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            topHeader
            ScrollView {
                VStack(spacing: 14) {
                    heroBlock
                    if !service.connected {
                        guideCard
                    }
                    primaryActions
                    statusNotices

                    instrumentDrawer("Customize Unlocks & OSD Guides", isExpanded: $showCustomize) {
                        customizeContent
                    }
                    instrumentDrawer("Custom LUT (Send to G9 RAM or Export .VLT)", isExpanded: $showLutDrawer) {
                        lutContent
                    }
                    instrumentDrawer("Merge Focus Stack (20MP / 80MP RAW & JPEG)", isExpanded: $showStackDrawer) {
                        focusStackContent
                    }
                    instrumentDrawer("SD Card (for Focus Stack / .VLT) & Activity Log", isExpanded: $showSDDrawer) {
                        sdAndLogContent
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
            }
        }
        .frame(minWidth: 460, idealWidth: 490, minHeight: 680, idealHeight: 740)
        .background(G9Theme.ground)
        .preferredColorScheme(.dark)
        .onAppear { service.start() }
        .onDisappear { service.stop() }
        .onChange(of: commands) { _ in service.cardWritten = false }
        .onChange(of: selectedVolume) { _ in service.cardWritten = false }
    }

    private var topHeader: some View {
        HStack {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("G9 Unlocker")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(G9Theme.needle)
                Text("v2.7")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(G9Theme.dim)
            }
            Spacer()
            HStack(spacing: 7) {
                Circle()
                    .fill(service.busy ? Color.orange : (service.injectionDone ? G9Theme.signal : (service.connected ? G9Theme.ok : Color.gray)))
                    .frame(width: 8, height: 8)
                Text(service.busy ? "Working…" : (service.injectionDone ? "Unlocked" : (service.connected ? "Connected" : "Waiting for USB")))
                    .font(.system(size: 12.5, weight: service.connected ? .medium : .regular))
                    .foregroundColor(service.connected ? G9Theme.needle : G9Theme.dim)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(G9Theme.panel)
        .overlay(Rectangle().fill(G9Theme.border).frame(height: 1), alignment: .bottom)
    }

    private var heroBlock: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(G9Theme.light.opacity(0.8), lineWidth: 2)
                    .frame(width: 58, height: 38)
                Circle()
                    .stroke(G9Theme.needle, lineWidth: 2)
                    .frame(width: 20, height: 20)
                Circle()
                    .fill(G9Theme.signal)
                    .frame(width: 6, height: 6)
                    .offset(x: 18, y: -10)
            }
            .padding(.top, 4)

            Text(service.injectionDone ? "DC-G9 Unlocked" : (service.connected ? "DC-G9 Ready" : "Unlock your Lumix DC-G9"))
                .font(.system(size: 20, weight: .semibold))
                .foregroundColor(G9Theme.needle)

            Text("100% volatile RAM-only · Zero SD card needed · Zero camera menus · Power off to restore stock.")
                .font(.system(size: 12.5))
                .foregroundColor(G9Theme.dim)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)

            HStack(spacing: 6) {
                ForEach(["V-Log L", "Unlimited Rec", "400M ALL-I", "All-Mode LUT", "Magic Menu"], id: \.self) { tag in
                    Text(tag)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(G9Theme.light)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(G9Theme.surface, in: Capsule())
                        .overlay(Capsule().stroke(G9Theme.border, lineWidth: 1))
                }
            }
            .padding(.top, 2)
        }
    }

    private var guideCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            stepRow(num: "1", title: "Boot into Service Mode",
                    desc: "Mode Dial P, Drive Dial Single. Hold Playback + AF/AE LOCK while turning the G9 ON.")
            stepRow(num: "2", title: "Connect USB to Mac",
                    desc: "Plug in USB-C — the status dot above turns green automatically.")
            stepRow(num: "3", title: "1-Click Auto-Run",
                    desc: "Uploads directly to RAM (~12s) and activates automatically. Just unplug and shoot.")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(G9Theme.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(G9Theme.border, lineWidth: 1))
    }

    private func stepRow(num: String, title: String, desc: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(num)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundColor(G9Theme.needle)
                .frame(width: 24, height: 24)
                .background(G9Theme.panel, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13.5, weight: .medium)).foregroundColor(G9Theme.needle)
                Text(desc).font(.system(size: 12)).foregroundColor(G9Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var primaryActions: some View {
        VStack(spacing: 8) {
            Button {
                service.injectRamOnly(commands: commands)
            } label: {
                HStack(spacing: 8) {
                    if service.busy { ProgressView().controlSize(.small) }
                    Text(service.busy ? "Uploading to G9 RAM…" : "Unlock G9 Now (Auto-Run · ~12s)")
                        .font(.system(size: 14, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .foregroundColor(.white)
                .background(service.connected && !service.busy ? G9Theme.signal : G9Theme.panel, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(service.connected ? G9Theme.signal : G9Theme.border, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(!service.connected || service.busy)

            secondaryButton("Check Camera Status", disabled: !service.connected || service.busy) {
                service.checkStatus()
            }
        }
    }

    private func secondaryButton(_ title: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .foregroundColor(disabled ? G9Theme.dim : G9Theme.needle)
                .background(G9Theme.panel, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(G9Theme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    @ViewBuilder
    private var statusNotices: some View {
        if service.injectionDone {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill").foregroundColor(G9Theme.ok)
                Text("Auto-Activated! Unplug USB and press WB in Live View to open the 2-Page Magic Menu.")
                    .font(.system(size: 12)).foregroundColor(G9Theme.needle)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(G9Theme.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(G9Theme.ok.opacity(0.45), lineWidth: 1))
        }
        if let message = service.message {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundColor(G9Theme.signal)
                Text(message).font(.system(size: 12)).foregroundColor(Color(red: 1, green: 0.55, blue: 0.58))
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(G9Theme.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(G9Theme.signal.opacity(0.6), lineWidth: 1))
        }
        if let st = service.status {
            VStack(alignment: .leading, spacing: 4) {
                Text("Loader:   \(st.loader)")
                Text("Commands: \(st.commands)")
                Text("Script:   \(st.script)")
                Text("V-Log L:  \(st.vlog)")
            }
            .font(.system(size: 11.5, design: .monospaced))
            .foregroundColor(G9Theme.light)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(G9Theme.board, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(G9Theme.border, lineWidth: 1))
        }
    }

    private func instrumentDrawer<Content: View>(_ title: String, isExpanded: Binding<Bool>, @ViewBuilder content: @escaping () -> Content) -> some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.easeOut(duration: 0.15)) { isExpanded.wrappedValue.toggle() }
            } label: {
                HStack {
                    Text(title).font(.system(size: 13, weight: .medium)).foregroundColor(G9Theme.light)
                    Spacer()
                    Text(isExpanded.wrappedValue ? "−" : "+")
                        .font(.system(size: 15, weight: .medium, design: .monospaced))
                        .foregroundColor(G9Theme.dim)
                }
                .padding(.horizontal, 15).padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded.wrappedValue {
                Divider().background(G9Theme.border)
                VStack(alignment: .leading, spacing: 10) {
                    content()
                }
                .padding(15)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(G9Theme.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(G9Theme.border, lineWidth: 1))
    }

    private var customizeContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("CORE UNLOCKS").font(.system(size: 10.5, weight: .semibold)).foregroundColor(G9Theme.dim)
            Toggle("V-Log L + View Assist + Waveform Monitor", isOn: $vlog)
            Toggle("Remove 10-min 4K60 & 29m59s recording limits", isOn: $nolimit)
            Toggle("V-Log L & all Photo Styles in 10-bit HEVC", isOn: $hevcVlog)
            Toggle("Hardware 3D LUT View Assist in all Photo Styles", isOn: $lutAllModes)

            Text("ALL-INTRA 10-BIT 4:2:2").font(.system(size: 10.5, weight: .semibold)).foregroundColor(G9Theme.dim).padding(.top, 4)
            Toggle("UHD 4K 30p 400M ALL-I", isOn: $allI4K30)
            Toggle("UHD 4K 24p 400M ALL-I", isOn: $allI4K24)
            Toggle("FHD 60p 200M ALL-I", isOn: $allIFHD60)
            Toggle("FHD 30p 200M ALL-I", isOn: $allIFHD30)
            Toggle("FHD 24p 200M ALL-I", isOn: $allIFHD24)
            Toggle("6K Open-Gate Anamorphic (Experimental)", isOn: $anamorphic)

            Text("OSD & MAGIC MENU").font(.system(size: 10.5, weight: .semibold)).foregroundColor(G9Theme.dim).padding(.top, 4)
            Picker("Frame Guide", selection: $frameGuide) {
                Text("Off").tag("off")
                Text("2.39:1 CinemaScope").tag("239")
                Text("2.00:1 Univisium").tag("200")
                Text("1.85:1 Flat").tag("185")
                Text("9:16 Vertical").tag("916")
                Text("4:5 Portrait").tag("45")
                Text("1:1 Square").tag("11")
                Text("Rule of Thirds").tag("thirds")
                Text("Crosshair").tag("cross")
            }
            Picker("Guide Color", selection: $guideColor) {
                Text("Crisp White").tag("0xffffffe0")
                Text("Cinema Gold").tag("0xffc000e0")
                Text("Electric Cyan").tag("0x00ffffe0")
                Text("Tally Red").tag("0xff3030e0")
            }.disabled(frameGuide == "off")
            Toggle("Auto-hide guides in Menus & Playback", isOn: $hideInMenu)
            Toggle("2-Page Magic Menu (WB in Live View)", isOn: $magicMenu)
            Toggle("Enable Page 2 Automations (Experimental)", isOn: $automations)
        }
        .font(.system(size: 12.5))
    }

    private var lutContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Send any .cube or .VLT LUT straight to G9 RAM (activates live on LCD/EVF/HDMI in all Photo Styles) or export a Panasonic .VLT.")
                .font(.system(size: 12)).foregroundColor(G9Theme.dim)
            HStack(spacing: 8) {
                secondaryButton("Choose .cube / .vlt…") { lutConverter.chooseCubeFile() }
                Picker("", selection: $lutConverter.ramSlot) {
                    Text("Slot 1").tag(1)
                    Text("Slot 2").tag(2)
                    Text("Slot 3").tag(3)
                    Text("Slot 4").tag(4)
                }
                .labelsHidden()
                .frame(width: 82)
                Picker("", selection: $lutConverter.ramGridSize) {
                    Text("9³ (~5s)").tag(9)
                    Text("17³ (~30s)").tag(17)
                }
                .labelsHidden()
                .frame(width: 96)
            }
            if !lutConverter.recentLUTs.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("RECENT LUTS (CACHED)")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(G9Theme.dim)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(lutConverter.recentLUTs, id: \.path) { url in
                                let active = (lutConverter.sourceURL?.lastPathComponent == url.lastPathComponent)
                                Button {
                                    lutConverter.loadAndConvert(url: url)
                                } label: {
                                    Text(url.deletingPathExtension().lastPathComponent)
                                        .font(.system(size: 11, weight: active ? .semibold : .regular))
                                        .foregroundColor(active ? G9Theme.needle : G9Theme.light)
                                        .padding(.horizontal, 9).padding(.vertical, 4)
                                        .background(active ? G9Theme.signal.opacity(0.22) : G9Theme.panel, in: Capsule())
                                        .overlay(Capsule().stroke(active ? G9Theme.signal : G9Theme.border, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button("Remove from Cache", role: .destructive) {
                                        lutConverter.removeRecentLUT(url)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            Button {
                if let vlt = lutConverter.ramVLTText() {
                    let s = lutConverter.ramSlot
                    lutConverter.loadedSlots[s] = lutConverter.outputName
                    service.sendLutToRam(vltText: vlt, slot: s, commands: commands)
                }
            } label: {
                Text("Send LUT to G9 Slot \(lutConverter.ramSlot) (Auto-Apply)")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .foregroundColor(.white)
                    .background(lutConverter.isReady && service.connected && !service.busy ? G9Theme.signal : G9Theme.panel,
                                in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .disabled(!lutConverter.isReady || !service.connected || service.busy)

            Text("Slots: 1:\(lutConverter.loadedSlots[1] ?? "—") · 2:\(lutConverter.loadedSlots[2] ?? "—") · 3:\(lutConverter.loadedSlots[3] ?? "—") · 4:\(lutConverter.loadedSlots[4] ?? "—")  (switch via WB → P2 → LUT VIEW MODE)")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundColor(G9Theme.dim)

            HStack(spacing: 8) {
                TextField("Name (≤8)", text: $lutConverter.outputName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 96)
                secondaryButton("Save .VLT…", disabled: !lutConverter.isReady) { lutConverter.saveToDisk() }
                if let vol = selectedVolume {
                    secondaryButton("Write SD Root", disabled: !lutConverter.isReady) { lutConverter.writeToSDCard(volume: vol) }
                }
            }
            if !lutConverter.statusText.isEmpty {
                Text(lutConverter.statusText).font(.system(size: 11.5)).foregroundColor(G9Theme.light)
            }
            if let err = lutConverter.errorMessage {
                Text(err).font(.system(size: 11.5)).foregroundColor(G9Theme.signal)
            }
        }
    }

    private var focusStackContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                secondaryButton("Choose Photos…", disabled: stackMerger.isMerging) { stackMerger.pickFiles() }
                if let vol = selectedVolume {
                    secondaryButton("Grab Latest from SD", disabled: stackMerger.isMerging) {
                        stackMerger.loadLatestFromSD(volume: vol)
                    }
                }
            }
            if !stackMerger.selectedFiles.isEmpty {
                Text("\(stackMerger.selectedFiles.count) photos selected").font(.caption).foregroundColor(G9Theme.dim)
            }
            Toggle("Align focus breathing", isOn: $stackMerger.alignFrames).font(.system(size: 12.5))
            Picker("Output", selection: $stackMerger.outputFormat) {
                ForEach(StackOutputFormat.allCases) { fmt in Text(fmt.rawValue).tag(fmt) }
            }.font(.system(size: 12.5))
            HStack(spacing: 8) {
                secondaryButton("Merge into 1 Image", disabled: stackMerger.selectedFiles.count < 2 || stackMerger.isMerging) {
                    stackMerger.startMerge()
                }
                if let outURL = stackMerger.outputURL {
                    secondaryButton("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([outURL]) }
                }
            }
            if stackMerger.isMerging { ProgressView(value: stackMerger.progress) }
            if !stackMerger.statusText.isEmpty { Text(stackMerger.statusText).font(.caption).foregroundColor(G9Theme.dim) }
            if let err = stackMerger.errorMessage { Text(err).font(.caption).foregroundColor(G9Theme.signal) }
        }
    }

    private var sdAndLogContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("SD Card", selection: $selectedVolume) {
                    Text("Select a card").tag(URL?.none)
                    ForEach(service.volumes, id: \.path) { v in Text(v.lastPathComponent).tag(Optional(v)) }
                }
                Button("Refresh") { service.refreshVolumes() }
            }
            Text("ACTIVITY LOG").font(.system(size: 10.5, weight: .semibold)).foregroundColor(G9Theme.dim).padding(.top, 4)
            ScrollView {
                Text(service.log.isEmpty ? "Ready." : service.log.joined(separator: "\n"))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(G9Theme.dim)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 110)
            .padding(8)
            .background(G9Theme.board, in: RoundedRectangle(cornerRadius: 8))
        }
    }
}
