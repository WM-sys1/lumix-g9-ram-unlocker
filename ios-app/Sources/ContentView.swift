import SwiftUI
import UIKit

enum ActiveDial: String, Identifiable {
    case iso = "ISO"
    case shutter = "SS"
    case aperture = "F/"
    case ev = "EV"
    case wb = "WB"
    case style = "STYLE"
    case focus = "FOCUS"
    var id: String { rawValue }
}

struct ContentView: View {
    @StateObject private var cam = LumixCameraClient()
    @State private var activeDial: ActiveDial?
    @State private var showTools = false
    private let haptic = UISelectionFeedbackGenerator()

    private var uniforms: MonitorUniforms {
        MonitorUniforms(
            vlogAssist: cam.vlogAssist ? 1 : 0,
            peakingMode: Int32(cam.peakingMode),
            peakingThresh: cam.peakingThresh,
            zebraMode: Int32(cam.zebraMode),
            falseColor: cam.falseColor ? 1 : 0,
            frameGuide: Int32(cam.frameGuide),
            time: 0,
            videoAspect: 16.0 / 9.0
        )
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Live Metal Video Feed with Touch-to-Focus
            GeometryReader { geo in
                ZStack {
                    MonitorMetalView(frameImage: cam.latestFrame, uniforms: uniforms) { pt in
                        cam.touchFocus(normalized: pt)
                        haptic.selectionChanged()
                    }
                    if let pt = cam.focusPoint {
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(Color.yellow, lineWidth: 2)
                            .frame(width: 54, height: 54)
                            .position(x: pt.x * geo.size.width, y: pt.y * geo.size.height)
                    }
                }
            }
            .ignoresSafeArea()

            // Clean Overlay HUD + Controls
            VStack(spacing: 0) {
                topBar
                Spacer()
                if let dial = activeDial {
                    smoothControlDrawer(dial)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                bottomDock
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .statusBarHidden(true)
        .sheet(isPresented: $showTools) { monitorToolsSheet }
    }

    // MARK: - Top Telemetry & Cinema Assist Bar
    private var topBar: some View {
        HStack(spacing: 8) {
            Button(cam.connected ? "LIVE \(Int(cam.fps.rounded()))fps" : "Connect G9") {
                if cam.connected { cam.disconnect() } else { cam.connect() }
            }
            .font(.caption.bold())
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(cam.connected ? Color.green.opacity(0.85) : Color.blue)
            .foregroundColor(.white)
            .clipShape(Capsule())

            if cam.connected {
                Text("\(Int(cam.frameDeltaMs.rounded()))ms")
                    .font(.caption2.monospacedDigit())
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(.ultraThinMaterial, in: Capsule())
                Text("BAT \(cam.batteryText)")
                    .font(.caption2.monospacedDigit())
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(.ultraThinMaterial, in: Capsule())
            } else {
                Text(cam.statusMessage)
                    .font(.caption2)
                    .foregroundColor(.white.opacity(0.8))
                    .lineLimit(1)
            }

            Spacer()

            // Quick Metal Shader Toggles
            toolPill("709", active: cam.vlogAssist) { cam.vlogAssist.toggle() }
            toolPill("PEAK", active: cam.peakingMode != 0) { cam.peakingMode = (cam.peakingMode + 1) % 5 }
            toolPill("ZEB", active: cam.zebraMode != 0) { cam.zebraMode = (cam.zebraMode + 1) % 4 }
            toolPill("FC", active: cam.falseColor) { cam.falseColor.toggle() }
            toolPill("GUIDE", active: cam.frameGuide != 0) { cam.frameGuide = (cam.frameGuide + 1) % 8 }

            Button { showTools = true } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.caption.bold())
                    .padding(7)
                    .background(.ultraThinMaterial, in: Circle())
            }
        }
        .foregroundColor(.white)
    }

    private func toolPill(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.caption2.bold())
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(active ? Color.yellow : Color.black.opacity(0.55))
            .foregroundColor(active ? .black : .white)
            .clipShape(Capsule())
    }

    // MARK: - Smooth Control Drawer (ISO / Shutter / Aperture / EV / WB / Style / Focus Pull)
    private func smoothControlDrawer(_ dial: ActiveDial) -> some View {
        VStack(spacing: 8) {
            HStack {
                Text(dial.rawValue).font(.caption.bold()).foregroundColor(.yellow)
                Spacer()
                Button("Done") { withAnimation { activeDial = nil } }
                    .font(.caption.bold()).foregroundColor(.white.opacity(0.8))
            }

            switch dial {
            case .iso:
                smoothSlider(
                    valueLabel: "ISO \(LumixCameraClient.isoValues[cam.isoIndex].uppercased())",
                    value: Binding(
                        get: { Double(cam.isoIndex) },
                        set: { let i = Int($0.rounded()); if i != cam.isoIndex { haptic.selectionChanged(); cam.setISO(index: i) } }
                    ),
                    range: 0...Double(LumixCameraClient.isoValues.count - 1)
                )
            case .shutter:
                smoothSlider(
                    valueLabel: LumixCameraClient.shutterValues[cam.shutterIndex].label,
                    value: Binding(
                        get: { Double(cam.shutterIndex) },
                        set: { let i = Int($0.rounded()); if i != cam.shutterIndex { haptic.selectionChanged(); cam.setShutter(index: i) } }
                    ),
                    range: 0...Double(LumixCameraClient.shutterValues.count - 1)
                )
            case .aperture:
                smoothSlider(
                    valueLabel: LumixCameraClient.apertureValues[cam.apertureIndex].label,
                    value: Binding(
                        get: { Double(cam.apertureIndex) },
                        set: { let i = Int($0.rounded()); if i != cam.apertureIndex { haptic.selectionChanged(); cam.setAperture(index: i) } }
                    ),
                    range: 0...Double(LumixCameraClient.apertureValues.count - 1)
                )
            case .ev:
                smoothSlider(
                    valueLabel: "\(LumixCameraClient.evValues[cam.evIndex].label) EV",
                    value: Binding(
                        get: { Double(cam.evIndex) },
                        set: { let i = Int($0.rounded()); if i != cam.evIndex { haptic.selectionChanged(); cam.setEV(index: i) } }
                    ),
                    range: 0...Double(LumixCameraClient.evValues.count - 1)
                )
            case .wb:
                HStack(spacing: 6) {
                    ForEach(0..<LumixCameraClient.wbModes.count, id: \.self) { idx in
                        Button(LumixCameraClient.wbModes[idx].label) {
                            haptic.selectionChanged()
                            cam.setWBMode(index: idx)
                        }
                        .font(.caption2.bold())
                        .padding(.horizontal, 9).padding(.vertical, 6)
                        .background(cam.wbModeIndex == idx ? Color.yellow : Color.white.opacity(0.12))
                        .foregroundColor(cam.wbModeIndex == idx ? .black : .white)
                        .clipShape(Capsule())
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
                HStack(spacing: 8) {
                    ForEach(0..<LumixCameraClient.photoStyles.count, id: \.self) { idx in
                        Button(LumixCameraClient.photoStyles[idx].label) {
                            haptic.selectionChanged()
                            cam.setPhotoStyle(index: idx)
                        }
                        .font(.caption.bold())
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(cam.styleIndex == idx ? Color.yellow : Color.white.opacity(0.14))
                        .foregroundColor(cam.styleIndex == idx ? .black : .white)
                        .clipShape(Capsule())
                    }
                }
            case .focus:
                HStack(spacing: 12) {
                    focusBtn("<< NEAR", "wide-fast")
                    focusBtn("< FINE", "wide-normal")
                    Button("AF") { haptic.selectionChanged(); cam.oneShotAF() }
                        .font(.caption.bold())
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(Color.green.opacity(0.85))
                        .foregroundColor(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    focusBtn("FINE >", "tele-normal")
                    focusBtn("FAR >>", "tele-fast")
                }
            }
        }
        .padding(12)
        .background(Color.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.15), lineWidth: 1))
        .padding(.bottom, 8)
    }

    private func smoothSlider(valueLabel: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 12) {
            Text(valueLabel)
                .font(.headline.monospacedDigit())
                .foregroundColor(.white)
                .frame(width: 96, alignment: .leading)
            Slider(value: value, in: range)
                .tint(.yellow)
        }
    }

    private func focusBtn(_ title: String, _ cmd: String) -> some View {
        Button(title) {
            haptic.selectionChanged()
            cam.focusStep(cmd)
        }
        .font(.caption.bold())
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Color.white.opacity(0.16))
        .foregroundColor(.white)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Bottom Cinema Control Dock
    private var bottomDock: some View {
        HStack(spacing: 8) {
            dockButton(.iso, value: LumixCameraClient.isoValues[cam.isoIndex].uppercased())
            dockButton(.shutter, value: LumixCameraClient.shutterValues[cam.shutterIndex].label)
            dockButton(.aperture, value: LumixCameraClient.apertureValues[cam.apertureIndex].label)
            dockButton(.ev, value: LumixCameraClient.evValues[cam.evIndex].label)
            dockButton(.wb, value: cam.wbModeIndex == LumixCameraClient.wbModes.count - 1 ? "\(cam.kelvin)K" : LumixCameraClient.wbModes[cam.wbModeIndex].label)
            dockButton(.style, value: LumixCameraClient.photoStyles[cam.styleIndex].label)
            dockButton(.focus, value: "MF")

            Spacer()

            // Photo Shutter
            Button { haptic.selectionChanged(); cam.capturePhoto() } label: {
                Circle()
                    .stroke(Color.white, lineWidth: 2.5)
                    .frame(width: 38, height: 38)
                    .overlay(Circle().fill(Color.white.opacity(0.85)).frame(width: 28, height: 28))
            }

            // Video Record
            Button { haptic.selectionChanged(); cam.toggleRecord() } label: {
                Circle()
                    .stroke(Color.white, lineWidth: 2.5)
                    .frame(width: 42, height: 42)
                    .overlay(
                        RoundedRectangle(cornerRadius: cam.isRecording ? 4 : 15)
                            .fill(Color.red)
                            .frame(width: cam.isRecording ? 18 : 30, height: cam.isRecording ? 18 : 30)
                    )
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 16))
    }

    private func dockButton(_ dial: ActiveDial, value: String) -> some View {
        let sel = (activeDial == dial)
        return Button {
            withAnimation(.easeOut(duration: 0.16)) {
                activeDial = sel ? nil : dial
            }
        } label: {
            VStack(spacing: 1) {
                Text(dial.rawValue).font(.system(size: 9, weight: .bold))
                    .foregroundColor(sel ? .black.opacity(0.7) : .white.opacity(0.6))
                Text(value).font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundColor(sel ? .black : .white)
            }
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(sel ? Color.yellow : Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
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
                Section("Metal Cinema Monitor Assists") {
                    Toggle("V-Log L -> Rec.709 View Assist", isOn: $cam.vlogAssist)
                    Toggle("IRE False Color", isOn: $cam.falseColor)
                    VStack(alignment: .leading) {
                        Text("Focus Peaking Threshold: \(String(format: "%.2f", cam.peakingThresh))")
                        Slider(value: $cam.peakingThresh, in: 0.08...0.35)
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
