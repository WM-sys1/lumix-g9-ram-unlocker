import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum ActiveDial: String, Identifiable {
    case iso = "ISO"
    case shutter = "SS"
    case aperture = "F/"
    case ev = "EV"
    case wb = "WB"
    case style = "STYLE"
    case focus = "FOCUS"
    case mod = "MOD"
    case lut = "LUT"
    var id: String { rawValue }
}

/// High-contrast translucent Apple Liquid Glass surface (uses native iOS 26 `.glassEffect` when
/// available, with a frosted ultra-thin material + dark contrast scrim + specular rim on iOS 16–18
/// so every control stays crisp and legible over both bright skies and dark shadows).
struct LiquidGlassBackground<S: Shape>: ViewModifier {
    let shape: S
    let tint: Color

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content
                .background(tint.opacity(0.22), in: shape)
                .glassEffect(.regular.interactive(), in: shape)
        } else {
            fallbackGlass(content)
        }
        #else
        fallbackGlass(content)
        #endif
    }

    private func fallbackGlass(_ content: Content) -> some View {
        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(tint.opacity(0.32))
                }
            }
            .overlay(
                shape.stroke(
                    LinearGradient(
                        colors: [Color.white.opacity(0.42), Color.white.opacity(0.10)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
            )
            .shadow(color: .black.opacity(0.38), radius: 8, x: 0, y: 3)
    }
}

extension View {
    func liquidGlass<S: Shape>(in shape: S, tint: Color = .black) -> some View {
        modifier(LiquidGlassBackground(shape: shape, tint: tint))
    }
}

struct ContentView: View {
    @StateObject private var cam = LumixCameraClient()
    @StateObject private var lutLib = LUTLibrary()
    @State private var activeDial: ActiveDial?
    @State private var showTools = false
    @State private var showLUTImporter = false
    @State private var showSDBrowser = false
    private let haptic = UISelectionFeedbackGenerator()

    private var uniforms: MonitorUniforms {
        let lutActive = (lutLib.activeLUTData != nil && !lutLib.bypassHeld)
        return MonitorUniforms(
            vlogAssist: cam.vlogAssist ? 1 : 0,
            peakingMode: Int32(cam.peakingMode),
            peakingThresh: cam.peakingThresh,
            zebraMode: Int32(cam.zebraMode),
            falseColor: cam.falseColor ? 1 : 0,
            frameGuide: Int32(cam.frameGuide),
            time: 0,
            videoAspect: 16.0 / 9.0,
            viewAspect: 16.0 / 9.0,
            lutEnabled: lutActive ? 1 : 0,
            lutIntensity: lutLib.intensity,
            lutSize: Float(lutLib.activeLUTData?.size ?? 2),
            sharpen: cam.sharpenEnabled ? cam.sharpenAmount : 0.0
        )
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Live Metal Video Feed with Touch-to-Focus
            GeometryReader { geo in
                ZStack {
                    MonitorMetalView(frameImage: cam.latestFrame, lutData: lutLib.activeLUTData, uniforms: uniforms) { pt in
                        cam.touchFocus(normalized: pt)
                        haptic.selectionChanged()
                    }
                    if let pt = cam.focusPoint {
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.yellow, lineWidth: 2.5)
                            .shadow(color: .black.opacity(0.8), radius: 3)
                            .frame(width: 60, height: 60)
                            .position(x: pt.x * geo.size.width, y: pt.y * geo.size.height)
                    }
                }
            }
            .ignoresSafeArea()

            // Translucent Liquid Glass HUD + Controls
            VStack(spacing: 0) {
                topBar
                Spacer()
                if let dial = activeDial {
                    smoothControlDrawer(dial)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                bottomDock
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .statusBarHidden(true)
        .sheet(isPresented: $showTools) { monitorToolsSheet }
        .fullScreenCover(isPresented: $showSDBrowser) { SDPhotoBrowserView(cam: cam) }
        .fileImporter(
            isPresented: $showLUTImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                lutLib.importLUT(from: url)
            }
        }
    }

    // MARK: - Top Telemetry & Cinema Assist Bar
    private var topBar: some View {
        HStack(spacing: 8) {
            Button(cam.connected ? "\(Int(cam.fps.rounded()))fps" : "Connect G9") {
                haptic.selectionChanged()
                if cam.connected { cam.disconnect() } else { cam.connect() }
            }
            .font(.caption2.bold().monospacedDigit())
            .padding(.horizontal, 10).padding(.vertical, 6)
            .foregroundColor(.white)
            .shadow(color: .black.opacity(0.6), radius: 2)
            .liquidGlass(in: Capsule(), tint: cam.connected ? .green : .blue)

            if cam.connected {
                let resText = cam.streamWidth > 0 ? "\(cam.streamWidth)×\(cam.streamHeight)  ·  \(cam.streamFrameKB)KB" : "Waiting…"
                Text("\(resText)  ·  \(Int(cam.frameDeltaMs.rounded()))ms")
                    .font(.caption.bold().monospacedDigit())
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .foregroundColor(.white)
                    .shadow(color: .black.opacity(0.7), radius: 2)
                    .liquidGlass(in: Capsule())
            } else {
                Text(cam.statusMessage)
                    .font(.caption.bold())
                    .foregroundColor(.white)
                    .shadow(color: .black.opacity(0.8), radius: 2)
                    .lineLimit(1)
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .liquidGlass(in: Capsule())
            }

            Spacer(minLength: 6)

            // Bigger Liquid Glass Metal Shader Toggles
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    if cam.connected {
                        Button {
                            haptic.selectionChanged()
                            showSDBrowser = true
                        } label: {
                            Label("SD", systemImage: "photo.on.rectangle.angled")
                                .font(.caption.bold())
                                .padding(.horizontal, 11).padding(.vertical, 9)
                                .foregroundColor(.white)
                                .shadow(color: .black.opacity(0.6), radius: 2)
                                .liquidGlass(in: Capsule(), tint: .orange)
                        }
                    }
                    toolPill("709", active: cam.vlogAssist) { cam.vlogAssist.toggle() }
                    toolPill(lutLib.selectedID == nil ? "LUT" : "LUT*", active: lutLib.selectedID != nil || activeDial == .lut) {
                        withAnimation(.easeOut(duration: 0.16)) {
                            activeDial = (activeDial == .lut) ? nil : .lut
                        }
                    }
                    toolPill("PEAK", active: cam.peakingMode != 0) { cam.peakingMode = (cam.peakingMode + 1) % 5 }
                    toolPill("ZEB", active: cam.zebraMode != 0) { cam.zebraMode = (cam.zebraMode + 1) % 4 }
                    toolPill("FC", active: cam.falseColor) { cam.falseColor.toggle() }
                    toolPill("GUIDE", active: cam.frameGuide != 0) { cam.frameGuide = (cam.frameGuide + 1) % 8 }

                    Button { haptic.selectionChanged(); showTools = true } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.subheadline.bold())
                            .foregroundColor(.white)
                            .frame(width: 38, height: 38)
                            .liquidGlass(in: Circle())
                    }
                }
            }
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func toolPill(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            haptic.selectionChanged()
            action()
        } label: {
            Text(title)
                .font(.caption.bold())
                .padding(.horizontal, 12).padding(.vertical, 9)
                .foregroundColor(active ? .black : .white)
                .shadow(color: active ? .clear : .black.opacity(0.7), radius: 2)
                .liquidGlass(in: Capsule(), tint: active ? .yellow : .black)
                .background(active ? Color.yellow.opacity(0.82) : Color.clear, in: Capsule())
        }
    }

    // MARK: - Smooth Control Drawer (ISO / Shutter / Aperture / EV / WB / Style / Focus & AF)
    private func smoothControlDrawer(_ dial: ActiveDial) -> some View {
        VStack(spacing: 12) {
            HStack {
                Text(dial.rawValue)
                    .font(.subheadline.bold())
                    .foregroundColor(.yellow)
                    .shadow(color: .black.opacity(0.8), radius: 2)
                Spacer()
                Button("Done") { withAnimation { activeDial = nil } }
                    .font(.subheadline.bold())
                    .foregroundColor(.white)
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .liquidGlass(in: Capsule())
            }

            switch dial {
            case .iso:
                HStack(spacing: 8) {
                    choicePill("AUTO", selected: cam.isoIndex == 0) { cam.setISO(index: 0) }
                    choicePill("i.ISO", selected: cam.isoIndex == 1) { cam.setISO(index: 1) }
                    Spacer()
                }
                smoothSlider(
                    valueLabel: "ISO \(LumixCameraClient.isoValues[cam.isoIndex].uppercased())",
                    value: Binding(
                        get: { Double(cam.isoIndex) },
                        set: { let i = Int($0.rounded()); if i != cam.isoIndex { haptic.selectionChanged(); cam.setISO(index: i) } }
                    ),
                    range: 0...Double(LumixCameraClient.isoValues.count - 1)
                )
            case .shutter:
                HStack(spacing: 8) {
                    choicePill("AUTO", selected: cam.shutterIndex == 0) { cam.setShutter(index: 0) }
                    choicePill("1/50", selected: cam.shutterIndex == 12) { cam.setShutter(index: 12) }
                    choicePill("1/60", selected: cam.shutterIndex == 11) { cam.setShutter(index: 11) }
                    choicePill("1/125", selected: cam.shutterIndex == 8) { cam.setShutter(index: 8) }
                    Spacer()
                }
                smoothSlider(
                    valueLabel: LumixCameraClient.shutterValues[cam.shutterIndex].label,
                    value: Binding(
                        get: { Double(cam.shutterIndex) },
                        set: { let i = Int($0.rounded()); if i != cam.shutterIndex { haptic.selectionChanged(); cam.setShutter(index: i) } }
                    ),
                    range: 0...Double(LumixCameraClient.shutterValues.count - 1)
                )
            case .aperture:
                HStack(spacing: 8) {
                    choicePill("AUTO", selected: cam.apertureIndex == 0) { cam.setAperture(index: 0) }
                    choicePill("f/2.8", selected: cam.apertureIndex == 6) { cam.setAperture(index: 6) }
                    choicePill("f/4.0", selected: cam.apertureIndex == 8) { cam.setAperture(index: 8) }
                    choicePill("f/8.0", selected: cam.apertureIndex == 13) { cam.setAperture(index: 13) }
                    Spacer()
                }
                smoothSlider(
                    valueLabel: LumixCameraClient.apertureValues[cam.apertureIndex].label,
                    value: Binding(
                        get: { Double(cam.apertureIndex) },
                        set: { let i = Int($0.rounded()); if i != cam.apertureIndex { haptic.selectionChanged(); cam.setAperture(index: i) } }
                    ),
                    range: 0...Double(LumixCameraClient.apertureValues.count - 1)
                )
            case .ev:
                HStack(spacing: 8) {
                    choicePill("0.0 EV", selected: cam.evIndex == 15) { cam.setEV(index: 15) }
                    Spacer()
                }
                smoothSlider(
                    valueLabel: "\(LumixCameraClient.evValues[cam.evIndex].label) EV",
                    value: Binding(
                        get: { Double(cam.evIndex) },
                        set: { let i = Int($0.rounded()); if i != cam.evIndex { haptic.selectionChanged(); cam.setEV(index: i) } }
                    ),
                    range: 0...Double(LumixCameraClient.evValues.count - 1)
                )
            case .wb:
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(0..<LumixCameraClient.wbModes.count, id: \.self) { idx in
                            choicePill(LumixCameraClient.wbModes[idx].label, selected: cam.wbModeIndex == idx) {
                                cam.setWBMode(index: idx)
                            }
                        }
                    }
                }
                smoothSlider(
                    valueLabel: "\(cam.kelvin)K",
                    value: Binding(
                        get: { Double(cam.kelvin) },
                        set: { let k = Int(($0 / 100.0).rounded()) * 100; if k != cam.kelvin { cam.setKelvin(k) } }
                    ),
                    range: 2500...10000
                )
            case .style:
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(0..<LumixCameraClient.photoStyles.count, id: \.self) { idx in
                            choicePill(LumixCameraClient.photoStyles[idx].label, selected: cam.styleIndex == idx) {
                                cam.setPhotoStyle(index: idx)
                            }
                        }
                    }
                }
            case .focus:
                // Row 1: AF Area Mode (1-Area / 225-Area / Face/Eye / Track / Pinpoint) + Reset AF
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(0..<LumixCameraClient.afAreas.count, id: \.self) { idx in
                            choicePill(LumixCameraClient.afAreas[idx].label, selected: cam.afAreaIndex == idx) {
                                cam.setAFArea(index: idx)
                            }
                        }
                        ForEach(0..<LumixCameraClient.focusModes.count, id: \.self) { idx in
                            choicePill(LumixCameraClient.focusModes[idx].label, selected: cam.focusModeIndex == idx) {
                                cam.setFocusMode(index: idx)
                            }
                        }
                        Button {
                            haptic.selectionChanged()
                            cam.resetTouchAF()
                        } label: {
                            Text("RESET AF")
                                .font(.caption.bold())
                                .padding(.horizontal, 12).padding(.vertical, 10)
                                .foregroundColor(.white)
                                .liquidGlass(in: Capsule(), tint: .blue)
                        }
                    }
                }
                // Row 2: Big Thumb-Friendly Manual Focus Pull + AF-ON Trigger
                HStack(spacing: 10) {
                    focusBtn("<< NEAR", "wide-fast")
                    focusBtn("< FINE", "wide-normal")
                    Button {
                        haptic.selectionChanged()
                        cam.oneShotAF()
                    } label: {
                        Text("AF-ON")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .foregroundColor(.white)
                            .shadow(color: .black.opacity(0.6), radius: 2)
                            .liquidGlass(in: RoundedRectangle(cornerRadius: 12), tint: .green)
                    }
                    focusBtn("FINE >", "tele-normal")
                    focusBtn("FAR >>", "tele-fast")
                }
            case .mod:
                VStack(spacing: 10) {
                    // Row 1: G9 RAM-Bridge Quick Unlocks
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Text("UNLOCK")
                                .font(.caption2.bold())
                                .foregroundColor(.white.opacity(0.75))
                            choicePill("V-Log L", selected: false) { cam.sendG9Mod("VLOG") }
                            choicePill("No-Limit", selected: false) { cam.sendG9Mod("NLM") }
                            choicePill("HEVC V-Log", selected: false) { cam.sendG9Mod("HEVC") }
                        }
                    }
                    // Row 2: 4K60 Bitrate + Tier 3 Automation Quick Triggers
                    HStack(spacing: 10) {
                        smoothSlider(
                            valueLabel: "4K60 \(cam.modBitrate4K60)M",
                            value: Binding(
                                get: { Double(cam.modBitrate4K60) },
                                set: { let m = Int(($0 / 10.0).rounded()) * 10; if m != cam.modBitrate4K60 { haptic.selectionChanged(); cam.setModBitrate4K60(m) } }
                            ),
                            range: 150...300
                        )
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Text("AUTO")
                                .font(.caption2.bold())
                                .foregroundColor(.white.opacity(0.75))
                            choicePill("80MP F-Stack", selected: false) { cam.sendG9Mod("AUTO:3:2:1") }
                            choicePill("1-Click Auto-Stk", selected: false) { cam.sendG9Mod("AUTO:5:0:0") }
                            choicePill("T-Lapse 5s", selected: false) { cam.sendG9Mod("AUTO:1:1:2") }
                            Button {
                                haptic.selectionChanged()
                                cam.sendG9Mod("STOP")
                            } label: {
                                Text("STOP AUTO")
                                    .font(.caption.bold())
                                    .padding(.horizontal, 12).padding(.vertical, 10)
                                    .foregroundColor(.white)
                                    .liquidGlass(in: Capsule(), tint: .red)
                            }
                            if !cam.modLastStatus.isEmpty {
                                Text(cam.modLastStatus)
                                    .font(.caption2.monospaced())
                                    .foregroundColor(.yellow)
                                    .padding(.leading, 4)
                            }
                        }
                    }
                }
            case .lut:
                VStack(spacing: 10) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Button {
                                haptic.selectionChanged()
                                showLUTImporter = true
                            } label: {
                                Label("Import .cube/.vlt", systemImage: "plus.circle.fill")
                                    .font(.subheadline.bold())
                                    .padding(.horizontal, 12).padding(.vertical, 10)
                                    .foregroundColor(.white)
                                    .liquidGlass(in: Capsule(), tint: .blue)
                            }
                            choicePill("OFF", selected: lutLib.selectedID == nil) {
                                lutLib.select(nil)
                            }
                            ForEach(lutLib.items) { item in
                                choicePill(item.name, selected: lutLib.selectedID == item.id) {
                                    lutLib.select(item.id)
                                }
                                .contextMenu {
                                    if !item.isBuiltIn {
                                        Button(role: .destructive) {
                                            lutLib.deleteCustomLUT(item)
                                        } label: {
                                            Label("Delete LUT", systemImage: "trash")
                                        }
                                    }
                                }
                            }
                        }
                    }

                    HStack(spacing: 12) {
                        smoothSlider(
                            valueLabel: "LUT \(Int((lutLib.intensity * 100).rounded()))%",
                            value: Binding(
                                get: { Double(lutLib.intensity) },
                                set: { lutLib.intensity = Float($0) }
                            ),
                            range: 0.0...1.0
                        )
                        Text(lutLib.bypassHeld ? "ORIG" : "HOLD ORIG")
                            .font(.caption.bold())
                            .padding(.horizontal, 12).padding(.vertical, 10)
                            .foregroundColor(lutLib.bypassHeld ? .black : .white)
                            .liquidGlass(in: Capsule(), tint: lutLib.bypassHeld ? .yellow : .black)
                            .background(lutLib.bypassHeld ? Color.yellow.opacity(0.85) : Color.clear, in: Capsule())
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { _ in if !lutLib.bypassHeld { lutLib.bypassHeld = true } }
                                    .onEnded { _ in lutLib.bypassHeld = false }
                            )
                    }

                    if let err = lutLib.lastError {
                        Text(err)
                            .font(.caption2.bold())
                            .foregroundColor(.red)
                    }
                }
            }
        }
        .padding(14)
        .liquidGlass(in: RoundedRectangle(cornerRadius: 18))
        .padding(.bottom, 10)
    }

    private func choicePill(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            haptic.selectionChanged()
            action()
        } label: {
            Text(title)
                .font(.subheadline.bold())
                .padding(.horizontal, 14).padding(.vertical, 10)
                .foregroundColor(selected ? .black : .white)
                .shadow(color: selected ? .clear : .black.opacity(0.7), radius: 2)
                .liquidGlass(in: Capsule(), tint: selected ? .yellow : .black)
                .background(selected ? Color.yellow.opacity(0.85) : Color.clear, in: Capsule())
        }
    }

    private func smoothSlider(valueLabel: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 14) {
            Text(valueLabel)
                .font(.title3.bold().monospacedDigit())
                .foregroundColor(.white)
                .shadow(color: .black.opacity(0.8), radius: 2)
                .frame(width: 112, alignment: .leading)
            Slider(value: value, in: range)
                .tint(.yellow)
        }
    }

    private func focusBtn(_ title: String, _ cmd: String) -> some View {
        Button {
            haptic.selectionChanged()
            cam.focusStep(cmd)
        } label: {
            Text(title)
                .font(.caption.bold())
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundColor(.white)
                .shadow(color: .black.opacity(0.7), radius: 2)
                .liquidGlass(in: RoundedRectangle(cornerRadius: 12))
        }
    }

    // MARK: - Bottom Cinema Control Dock (Bigger Thumb Targets + Liquid Glass)
    private var bottomDock: some View {
        HStack(spacing: 10) {
            // Always-visible pinned G9 MOD button on the left
            dockButton(.mod, value: "G9")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    dockButton(.iso, value: LumixCameraClient.isoValues[cam.isoIndex].uppercased())
                    dockButton(.shutter, value: LumixCameraClient.shutterValues[cam.shutterIndex].label)
                    dockButton(.aperture, value: LumixCameraClient.apertureValues[cam.apertureIndex].label)
                    dockButton(.ev, value: LumixCameraClient.evValues[cam.evIndex].label)
                    dockButton(.wb, value: cam.wbModeIndex == LumixCameraClient.wbModes.count - 1 ? "\(cam.kelvin)K" : LumixCameraClient.wbModes[cam.wbModeIndex].label)
                    dockButton(.style, value: LumixCameraClient.photoStyles[cam.styleIndex].label)
                    dockButton(.focus, value: LumixCameraClient.afAreas[cam.afAreaIndex].label)
                }
            }

            // Big Tactile Photo Shutter
            Button { haptic.selectionChanged(); cam.capturePhoto() } label: {
                Circle()
                    .stroke(Color.white, lineWidth: 3)
                    .frame(width: 48, height: 48)
                    .overlay(Circle().fill(Color.white.opacity(0.9)).frame(width: 36, height: 36))
                    .shadow(color: .black.opacity(0.6), radius: 4)
            }

            // Big Tactile Video Record
            Button { haptic.selectionChanged(); cam.toggleRecord() } label: {
                Circle()
                    .stroke(Color.white, lineWidth: 3)
                    .frame(width: 52, height: 52)
                    .overlay(
                        RoundedRectangle(cornerRadius: cam.isRecording ? 6 : 19)
                            .fill(Color.red)
                            .frame(width: cam.isRecording ? 22 : 38, height: cam.isRecording ? 22 : 38)
                    )
                    .shadow(color: .black.opacity(0.6), radius: 4)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .liquidGlass(in: RoundedRectangle(cornerRadius: 22))
    }

    private func dockButton(_ dial: ActiveDial, value: String) -> some View {
        let sel = (activeDial == dial)
        return Button {
            haptic.selectionChanged()
            withAnimation(.easeOut(duration: 0.16)) {
                activeDial = sel ? nil : dial
            }
        } label: {
            VStack(spacing: 2) {
                Text(dial.rawValue)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(sel ? .black.opacity(0.75) : .white.opacity(0.75))
                Text(value)
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                    .foregroundColor(sel ? .black : .white)
                    .shadow(color: sel ? .clear : .black.opacity(0.7), radius: 2)
            }
            .frame(minWidth: 64, minHeight: 48)
            .padding(.horizontal, 10)
            .liquidGlass(in: RoundedRectangle(cornerRadius: 12), tint: sel ? .yellow : .black)
            .background(sel ? Color.yellow.opacity(0.85) : Color.clear, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    // MARK: - Settings Sheet
    private var monitorToolsSheet: some View {
        NavigationView {
            Form {
                Section("Camera Connection") {
                    TextField("Camera IP (default 192.168.54.1)", text: $cam.cameraIP)
                        .keyboardType(.decimalPad)
                    Text("Turn on Wi-Fi on your DC-G9 (New Connection -> Remote Shooting & View), join the G9's Wi-Fi network in iPhone Settings, then tap Connect.")
                        .font(.caption).foregroundColor(.secondary)
                }
                Section("Focus Mode Note") {
                    Text("Use the FOCUS drawer to switch between AFS, AFC, AFF, and MF, or tap RESET AF to clear Touch-AF. Note: if the physical AFS/AFC/MF lever on the back of the G9 is set to MF, flip it to AFS/AFC to allow full autofocus.")
                        .font(.caption).foregroundColor(.secondary)
                }
                Section("VGA Sharpness (G9 streams 640x480 only)") {
                    Toggle("Sharpness Enhancement", isOn: $cam.sharpenEnabled)
                    VStack(alignment: .leading) {
                        Text("Amount: \(String(format: "%.2f", cam.sharpenAmount))")
                        Slider(value: $cam.sharpenAmount, in: 0...1.0)
                    }
                    Text("The camera's Wi-Fi live view is limited to VGA. This Metal sharpening filter makes the upscaled image look crisper; it cannot create detail that is not in the stream.")
                        .font(.caption).foregroundColor(.secondary)
                }
                Section("Metal Cinema Monitor Assists") {
                    Toggle("V-Log L -> Rec.709 View Assist", isOn: $cam.vlogAssist)
                    Toggle("IRE False Color", isOn: $cam.falseColor)
                    VStack(alignment: .leading) {
                        Text("Focus Peaking Threshold: \(String(format: "%.2f", cam.peakingThresh))")
                        Slider(value: $cam.peakingThresh, in: 0.08...0.35)
                    }
                }
                if !cam.debugLog.isEmpty {
                    Section("Connection Log") {
                        Text(cam.debugLog)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle("G9 Monitor Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showTools = false }
                }
            }
        }
    }
}
