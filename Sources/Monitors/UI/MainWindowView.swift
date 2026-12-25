import CoreGraphics
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct MainWindowView: View {
    @Bindable var appState: AppState
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var selectedDisplayID: CGDirectDisplayID?
    @State private var showAllResolutions = false
    @State private var virtualHiDPIPresetWidth = 1920
    @State private var virtualHiDPIPresetHeight = 1080
    @State private var openAtLogin = (SMAppService.mainApp.status == .enabled)

    // Virtual Screen creation state
    @State private var newVirtualName = "Virtual Display"
    @State private var newVirtualWidth = 1920
    @State private var newVirtualHeight = 1080
    @State private var newVirtualHiDPI = true

    // PiP / Stream state
    @State private var selectedStreamTargetID: String?
    @State private var streamPresentationDisplayID: CGDirectDisplayID?
    @State private var showingLUTImporter = false

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(SidebarTab.allCases, selection: $appState.selectedTab) { tab in
                Label(tab.rawValue, systemImage: tab.systemImage)
                    .tag(tab)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 220)
        } detail: {
            Group {
                switch appState.selectedTab ?? .displays {
                case .displays:
                    displaysDetail
                case .arrangement:
                    arrangementDetail
                case .virtualScreens:
                    virtualScreensDetail
                case .streaming:
                    streamingDetail
                case .ambient:
                    ambientAndThemeDetail
                }
            }
            .frame(minWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle((appState.selectedTab ?? .displays).rawValue)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        appState.displayManager.refreshDisplays()
                        Task { await appState.streamManager.refreshTargets() }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .keyboardShortcut("r", modifiers: .command)
                    .help("Refresh Displays (⌘R)")
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 780, minHeight: 580)
        .onAppear {
            if selectedDisplayID == nil {
                selectedDisplayID = appState.displayManager.displays.first?.id
            }
        }
        .onChange(of: allDisplays.map(\.id)) { _, ids in
            if let current = selectedDisplayID, ids.contains(current) { return }
            selectedDisplayID = ids.first
        }
        .fileImporter(
            isPresented: $showingLUTImporter,
            allowedContentTypes: [UTType(filenameExtension: "cube") ?? .data],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                let accessed = url.startAccessingSecurityScopedResource()
                appState.streamManager.loadLUT(from: url)
                if accessed { url.stopAccessingSecurityScopedResource() }
            }
        }
    }

    private var allDisplays: [DisplayInfo] {
        (appState.displayManager.displays + appState.displayManager.disconnectedDisplays)
            .sorted { lhs, rhs in
                if lhs.isBuiltIn != rhs.isBuiltIn { return lhs.isBuiltIn }
                return lhs.id < rhs.id
            }
    }

    private func isDisplayDisconnected(_ id: CGDirectDisplayID) -> Bool {
        appState.displayManager.disconnectedDisplays.contains { $0.id == id }
    }

    private var selectedDisplay: DisplayInfo? {
        allDisplays.first(where: { $0.id == selectedDisplayID })
            ?? allDisplays.first
    }

    // MARK: - Displays Pane (Apple System Settings Style)

    private var displaysDetail: some View {
        VStack(spacing: 0) {
            if appState.displayManager.displays.isEmpty {
                ContentUnavailableView(
                    "No Displays Detected",
                    systemImage: "display.trianglebadge.exclamationmark",
                    description: Text("Connect a display or click Refresh to scan.")
                )
            } else {
                displaySelectorStrip
                Divider()
                if let display = selectedDisplay {
                    displaySettingsForm(for: display)
                }
            }
        }
    }

    private var displaySelectorStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 16) {
                ForEach(allDisplays) { display in
                    let isSelected = display.id == selectedDisplay?.id
                    let disconnected = isDisplayDisconnected(display.id)
                    Button {
                        selectedDisplayID = display.id
                    } label: {
                        VStack(spacing: 8) {
                            Image(systemName: display.symbolName)
                                .font(.system(size: 32, weight: .light))
                                .symbolRenderingMode(.hierarchical)
                                .foregroundStyle(disconnected ? AnyShapeStyle(.tertiary) : (isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary)))
                                .frame(width: 84, height: 50)

                            Text(display.name)
                                .font(.caption.weight(isSelected ? .semibold : .regular))
                                .foregroundStyle(disconnected ? .tertiary : (isSelected ? .primary : .secondary))
                                .lineLimit(1)

                            if disconnected {
                                Text("Disconnected")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            } else if let mode = display.currentMode {
                                Text(mode.resolutionLabel)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(isSelected ? Color.accentColor.opacity(0.1) : Color.clear)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(display.name)
                    .accessibilityValue(disconnected ? "Disconnected" : (display.currentMode?.resolutionLabel ?? ""))
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
    }

    private func displaySettingsForm(for display: DisplayInfo) -> some View {
        let disconnected = isDisplayDisconnected(display.id)
        return Form {
            if !display.isBuiltIn && (disconnected || appState.displayManager.displays.count > 1) {
                Section("Connection") {
                    Toggle("Display Connected", isOn: Binding(
                        get: { !disconnected },
                        set: { enabled in
                            appState.displayManager.setDisplayEnabled(enabled, for: display.id)
                        }
                    ))
                }
            }

            if !disconnected && appState.displayManager.displays.count > 1 {
                Section {
                    LabeledContent("Use as") {
                        Picker("Use as", selection: Binding(
                            get: { display.isMain ? "main" : "extended" },
                            set: { role in
                                if role == "main" {
                                    appState.displayManager.setMainDisplay(display.id)
                                }
                            }
                        )) {
                            Text("Main display").tag("main")
                            Text("Extended display").tag("extended")
                        }
                        .labelsHidden()
                        .frame(width: 180)
                    }
                }
            }

            Section {
                resolutionThumbnailStrip(for: display)

                Toggle("Show all resolutions", isOn: $showAllResolutions)

                let allUnique = appState.displayManager.uniqueResolutionModes(for: display)
                let combinedModes = allUnique.hidpi + allUnique.lodpi
                if showAllResolutions, let current = display.currentMode {
                    let selectedMode = combinedModes.first(where: {
                        $0.width == current.width && $0.height == current.height && $0.isHiDPI == current.isHiDPI
                    }) ?? current
                    Picker("Resolution", selection: Binding(
                        get: { selectedMode },
                        set: { appState.displayManager.applyDisplayMode($0, for: display.id) }
                    )) {
                        ForEach(combinedModes) { mode in
                            let isDefaultMode = appState.displayManager.isDefaultDisplayMode(mode, in: display)
                            let suffix = [
                                isDefaultMode ? "Default" : nil,
                                appState.displayManager.isNoNotchVariant(mode, in: display) ? "No Notch" : nil,
                                mode.isHiDPI ? nil : "LoDPI"
                            ].compactMap { $0 }.joined(separator: " · ")
                            Text(suffix.isEmpty ? mode.resolutionLabel : "\(mode.resolutionLabel) (\(suffix))")
                                .tag(mode)
                        }
                    }
                }

                let rateModes = appState.displayManager.refreshRateModes(for: display)
                if rateModes.count > 1, let current = display.currentMode {
                    Picker("Refresh rate", selection: Binding(
                        get: { current },
                        set: { appState.displayManager.applyDisplayMode($0, for: display.id) }
                    )) {
                        ForEach(rateModes) { mode in
                            Text(DisplayModeDescriptor.formatRefreshRate(mode.refreshRate, isBuiltIn: display.isBuiltIn))
                                .tag(mode)
                        }
                    }
                }

                if !display.isBuiltIn {
                    Picker("Rotation", selection: Binding(
                        get: { display.rotation },
                        set: { appState.displayManager.setRotation($0, for: display.id) }
                    )) {
                        Text("Standard").tag(0)
                        Text("90°").tag(90)
                        Text("180°").tag(180)
                        Text("270°").tag(270)
                    }
                }
            } header: {
                Text("Resolution")
            }

            let activeMirror = appState.activeHiDPIMirror(for: display.id)
            if activeMirror != nil || appState.canEnableExternalHiDPI(for: display) {
                Section {
                    if let activeMirror {
                        LabeledContent("Subpixel HiDPI Active") {
                            HStack(spacing: 10) {
                                Text("\(activeMirror.width)×\(activeMirror.height) HiDPI")
                                    .foregroundStyle(.secondary)
                                Button("Disable") {
                                    if let physicalID = appState.disableExternalHiDPI(for: activeMirror) {
                                        selectedDisplayID = physicalID
                                    }
                                }
                            }
                        }
                    } else {
                        let native = appState.nativePixelDimensions(for: display)
                        let presets = appState.virtualDisplayService.scaledHiDPIResolutions(
                            forPhysicalWidth: native.width,
                            physicalHeight: native.height
                        )
                        let activePreset = presets.first(where: { $0.width == virtualHiDPIPresetWidth }) ?? presets.first

                        LabeledContent("Target HiDPI Scale") {
                            HStack(spacing: 10) {
                                Picker("HiDPI Scale", selection: $virtualHiDPIPresetWidth) {
                                    ForEach(presets, id: \.width) { preset in
                                        Text("\(preset.width) × \(preset.height) HiDPI")
                                            .tag(preset.width)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 195)
                                .onAppear {
                                    if let activePreset {
                                        virtualHiDPIPresetWidth = activePreset.width
                                        virtualHiDPIPresetHeight = activePreset.height
                                    }
                                }
                                .onChange(of: virtualHiDPIPresetWidth) { _, newW in
                                    if let match = presets.first(where: { $0.width == newW }) {
                                        virtualHiDPIPresetHeight = match.height
                                    }
                                }

                                Button(appState.isTogglingExternalHiDPI ? "Enabling…" : "Enable Subpixel HiDPI") {
                                    let targetW = activePreset?.width ?? virtualHiDPIPresetWidth
                                    let targetH = activePreset?.height ?? virtualHiDPIPresetHeight
                                    Task {
                                        if let virtualID = await appState.enableExternalHiDPI(
                                            for: display,
                                            targetWidth: targetW,
                                            targetHeight: targetH
                                        ) {
                                            selectedDisplayID = virtualID
                                        }
                                        try? await Task.sleep(for: .milliseconds(150))
                                        NSApp.activate(ignoringOtherApps: true)
                                    }
                                }
                                .disabled(appState.isTogglingExternalHiDPI)
                                .buttonStyle(.borderedProminent)
                            }
                        }
                        if let error = appState.lastHiDPIError {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                } header: {
                    Text("External Subpixel HiDPI")
                } footer: {
                    Text("Creates a 2× Retina virtual framebuffer with aspect-matched fractional HiDPI modes and mirrors it onto this external monitor.")
                }
            }

            Section("Brightness & Dimming") {
                LabeledContent("Brightness") {
                    HStack(spacing: 10) {
                        Image(systemName: "sun.min")
                            .foregroundStyle(.secondary)
                        Slider(
                            value: Binding(
                                get: { display.brightness },
                                set: { appState.displayManager.setBrightness($0, for: display.id) }
                            ),
                            in: 0.05...1.0
                        )
                        Image(systemName: "sun.max.fill")
                            .foregroundStyle(.secondary)
                        Text("\(Int((display.brightness * 100).rounded()))%")
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 42, alignment: .trailing)
                    }
                    .frame(maxWidth: 320)
                }

                if !display.isBuiltIn {
                    Toggle("Software Gamma Dimming", isOn: Binding(
                        get: { display.usesSoftwareDimming },
                        set: { appState.displayManager.setSoftwareDimming($0, for: display.id) }
                    ))
                    .help("Dims the display via CoreGraphics gamma tables instead of hardware DDC/CI.")
                }

                if appState.edrOverlayService.supportsEDR(displayID: display.id) {
                    Toggle("XDR / EDR Brightness Boost", isOn: Binding(
                        get: { appState.edrOverlayService.enabledDisplayIDs.contains(display.id) },
                        set: { appState.edrOverlayService.setEnabled($0, for: display.id) }
                    ))
                    if appState.edrOverlayService.enabledDisplayIDs.contains(display.id) {
                        let maxHeadroom = appState.edrOverlayService.maxHeadroom(for: display.id)
                        LabeledContent("EDR Headroom") {
                            sliderRow(
                                value: $appState.edrOverlayService.headroomMultiplier,
                                range: 1.0...max(1.2, maxHeadroom),
                                suffix: "×",
                                scale: 1.0,
                                decimals: 1
                            )
                        }
                    }
                }
            }

            if !display.isBuiltIn {
                let volumeSupported = display.supportsDDC && display.supportsDDCVolume
                Section("Display Audio & Input (DDC/CI)") {
                    LabeledContent("Volume") {
                        HStack(spacing: 10) {
                            Button {
                                appState.displayManager.toggleMute(for: display.id)
                            } label: {
                                Image(systemName: !volumeSupported ? "speaker.slash" : (display.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill"))
                                    .foregroundStyle(volumeSupported && display.isMuted ? Color.red : Color.secondary)
                            }
                            .buttonStyle(.plain)
                            .disabled(!volumeSupported)
                            .help(volumeSupported ? (display.isMuted ? "Unmute \(display.name)" : "Mute \(display.name)") : "Volume control is not supported by this display")
                            .accessibilityLabel(display.isMuted ? "Unmute \(display.name)" : "Mute \(display.name)")

                            Slider(
                                value: Binding(
                                    get: { volumeSupported ? Double(display.ddcVolume) : 0 },
                                    set: { appState.displayManager.setDDCVolume(Int($0.rounded()), for: display.id) }
                                ),
                                in: 0...100
                            )
                            .disabled(!volumeSupported || display.isMuted)

                            Text(volumeSupported ? "\(display.ddcVolume)%" : "--")
                                .font(.callout.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 42, alignment: .trailing)
                        }
                        .frame(maxWidth: 320)
                        .opacity(volumeSupported ? 1.0 : 0.45)
                    }

                    if display.supportsDDC {
                        LabeledContent("Input Source") {
                            Menu("Switch Input…") {
                                ForEach(DisplayManager.commonInputSources, id: \.code) { source in
                                    Button(source.name) {
                                        appState.displayManager.setInputSource(source.code, for: display.id)
                                    }
                                }
                            }
                            .frame(maxWidth: 160, alignment: .trailing)
                        }
                    }
                }
            }

            Section("Color Profile") {
                let currentURL = appState.colorProfileService.currentProfileURL(for: display.id)
                Picker("ColorSync Profile", selection: Binding(
                    get: { currentURL },
                    set: { appState.colorProfileService.setProfile($0, for: display.id) }
                )) {
                    Text("Display Default").tag(URL?.none)
                    ForEach(appState.colorProfileService.installedProfiles) { profile in
                        Text(profile.name).tag(Optional(profile.url))
                    }
                }
            }

            Section("Hardware Details") {
                LabeledContent("Control Protocol", value: display.isBuiltIn ? "Apple DisplayServices" : (display.supportsDDC ? "DDC/CI (IOAVService)" : "Software Dimming (DDC/CI Unavailable)"))
                if !display.isBuiltIn && !display.supportsDDC {
                    Text("DDC/CI did not respond on this monitor/cable. Brightness uses a software overlay, and hardware monitor volume/input controls are unavailable unless DDC/CI is enabled in the monitor's OSD.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Display ID", value: "\(display.id)")
                LabeledContent("Vendor / Model", value: String(format: "0x%04X / 0x%04X", display.vendorNumber, display.modelNumber))
            }
        }
        .formStyle(.grouped)
    }

    private func resolutionThumbnailStrip(for display: DisplayInfo) -> some View {
        let presets = representativeResolutionModes(for: display)
        return HStack(spacing: 12) {
            ForEach(Array(presets.enumerated()), id: \.element.id) { index, mode in
                let isCurrent = display.currentMode?.width == mode.width
                    && display.currentMode?.height == mode.height
                    && display.currentMode?.isHiDPI == mode.isHiDPI
                let t = presets.count > 1 ? Double(index) / Double(presets.count - 1) : 0.5
                let fontSize = 20.0 - (t * 10.0) // 20pt (Larger Text) -> 10pt (More Space)

                Button {
                    appState.displayManager.applyDisplayMode(mode, for: display.id)
                } label: {
                    VStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.secondary.opacity(0.12))
                            .frame(width: 84, height: 52)
                            .overlay(
                                Text("Aa")
                                    .font(.system(size: fontSize, weight: .medium))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(isCurrent ? Color.accentColor : Color.primary.opacity(0.18), lineWidth: isCurrent ? 2 : 1)
                            )

                        Text(presetCaption(index: index, count: presets.count, mode: mode))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(isCurrent ? .primary : .secondary)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.vertical, 4)
    }

    private func presetCaption(index: Int, count: Int, mode: DisplayModeDescriptor) -> String {
        if count >= 3 && index == 0 { return "Larger Text" }
        if count >= 3 && index == count - 1 { return "More Space" }
        if mode.isDefault { return "Default" }
        return mode.resolutionLabel
    }

    private func representativeResolutionModes(for display: DisplayInfo) -> [DisplayModeDescriptor] {
        let grouped = appState.displayManager.uniqueResolutionModes(for: display)
        var candidates: [DisplayModeDescriptor] = grouped.hidpi.isEmpty
            ? grouped.lodpi.reversed()
            : grouped.hidpi.reversed()

        if display.hasNotch,
           let referenceMode = display.availableModes.first(where: \.isDefault) ?? candidates.max(by: { $0.height < $1.height }),
           referenceMode.height > 0 {
            let nativeAspect = Double(referenceMode.width) / Double(referenceMode.height)
            let nativeAspectModes = candidates.filter {
                $0.height > 0 && abs((Double($0.width) / Double($0.height)) - nativeAspect) < 0.015
            }
            if !nativeAspectModes.isEmpty {
                candidates = nativeAspectModes
            }
        }

        guard candidates.count > 5 else { return candidates }

        // Pick 5 evenly-spaced presets from Larger Text to More Space.
        return (0..<5).map { i in
            let idx = Int((Double(i) / 4.0 * Double(candidates.count - 1)).rounded())
            return candidates[idx]
        }
    }

    // MARK: - Arrangement Pane

    private var arrangementDetail: some View {
        ArrangementCanvasView(
            displays: appState.displayManager.displays,
            onApplyOrigins: { origins in
                appState.displayManager.applyOrigins(origins)
            }
        )
        .padding(20)
    }

    // MARK: - Virtual Screens Pane

    private var virtualScreensDetail: some View {
        Form {
            Section {
                TextField("Name", text: $newVirtualName)
                LabeledContent("Width") {
                    TextField("Width", value: $newVirtualWidth, format: .number)
                        .frame(width: 100)
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("Height") {
                    TextField("Height", value: $newVirtualHeight, format: .number)
                        .frame(width: 100)
                        .multilineTextAlignment(.trailing)
                }
                Toggle("HiDPI (Retina 2×)", isOn: $newVirtualHiDPI)

                HStack {
                    Menu("Presets") {
                        ForEach(VirtualDisplayConfig.presets, id: \.label) { preset in
                            Button(preset.label) {
                                newVirtualWidth = preset.width
                                newVirtualHeight = preset.height
                                newVirtualHiDPI = preset.hiDPI
                            }
                        }
                    }
                    Spacer()
                    Button("Create Virtual Screen") {
                        if let created = appState.virtualDisplayService.createVirtualDisplay(
                            name: newVirtualName.isEmpty ? "Virtual Display" : newVirtualName,
                            width: max(640, newVirtualWidth),
                            height: max(480, newVirtualHeight),
                            hiDPI: newVirtualHiDPI
                        ) {
                            Task {
                                try? await Task.sleep(for: .milliseconds(300))
                                appState.displayManager.refreshDisplays()
                                if appState.streamManager.checkPermission() {
                                    await appState.streamManager.startStreamingDisplay(displayID: created.displayID)
                                }
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!appState.virtualDisplayService.isSupported)
                }
            } header: {
                Text("New Virtual Display")
            } footer: {
                Text("Creates a native macOS virtual display for headless setups, Sidecar, or PiP streaming.")
            }

            Section("Active Virtual Displays") {
                if !appState.streamManager.hasScreenRecordingPermission && !appState.virtualDisplayService.activeDisplays.isEmpty {
                    HStack {
                        Label("Grant Screen Recording to view live virtual screen windows.", systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Grant Access…") {
                            appState.streamManager.requestPermission()
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .controlSize(.small)
                    }
                }
                if appState.virtualDisplayService.activeDisplays.isEmpty {
                    Text("No active virtual displays.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(appState.virtualDisplayService.activeDisplays) { vDisplay in
                        LabeledContent(vDisplay.name) {
                            HStack(spacing: 12) {
                                Text("\(vDisplay.width)×\(vDisplay.height)\(vDisplay.hiDPI ? " HiDPI" : "")")
                                    .font(.callout.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Button("Open Window") {
                                    Task { await appState.streamManager.startStreamingDisplay(displayID: vDisplay.displayID) }
                                }
                                .controlSize(.small)
                                Button(role: .destructive) {
                                    if let mirrorTarget = vDisplay.mirroredToDisplayID {
                                        appState.displayManager.setMirror(displayID: mirrorTarget, mirrorOf: kCGNullDirectDisplay)
                                    }
                                    appState.virtualDisplayService.removeVirtualDisplay(id: vDisplay.id)
                                    appState.displayManager.refreshDisplays()
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .help("Remove Virtual Display")
                                .accessibilityLabel("Remove \(vDisplay.name)")
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - PiP & Filters Pane

    private var streamingDetail: some View {
        Form {
            Section {
                Picker("Target", selection: $selectedStreamTargetID) {
                    Text("Select a display or window…").tag(String?.none)
                    ForEach(appState.streamManager.availableTargets) { target in
                        Text("\(target.title) (\(target.subtitle))").tag(Optional(target.id))
                    }
                }

                Picker("Frame Rate", selection: $appState.streamManager.targetFPS) {
                    Text("30 fps").tag(30)
                    Text("60 fps").tag(60)
                    Text("120 fps").tag(120)
                }

                Picker("Presentation", selection: $streamPresentationDisplayID) {
                    Text("Floating PiP Window").tag(CGDirectDisplayID?.none)
                    ForEach(appState.displayManager.displays) { display in
                        Text("Full-Screen on \(display.name)").tag(Optional(display.id))
                    }
                }

                HStack {
                    if !appState.streamManager.hasScreenRecordingPermission {
                        Button("Grant Screen Recording…") {
                            appState.streamManager.requestPermission()
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    } else {
                        Button("Refresh Targets") {
                            Task { await appState.streamManager.refreshTargets(allowPrompt: true) }
                        }
                    }
                    Spacer()
                    if appState.streamManager.isStreaming {
                        Button("Stop Stream") {
                            Task { await appState.streamManager.stopStreaming() }
                        }
                    } else {
                        Button(streamPresentationDisplayID == nil ? "Start PiP Stream" : "Stream Full-Screen") {
                            if let id = selectedStreamTargetID,
                               let target = appState.streamManager.availableTargets.first(where: { $0.id == id }) {
                                Task {
                                    await appState.streamManager.startStreaming(
                                        target: target,
                                        fullscreenOnDisplayID: streamPresentationDisplayID
                                    )
                                }
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(selectedStreamTargetID == nil)
                    }
                }

                if let error = appState.streamManager.lastError {
                    HStack {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                        Spacer()
                        Button("Open Privacy & Security…") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .controlSize(.small)
                    }
                }
            } header: {
                Text("Picture-in-Picture Stream (ScreenCaptureKit)")
            } footer: {
                Text("Streams any display, virtual screen, or window into a floating Metal-accelerated PiP window.")
            }

            Section("Real-Time Metal Image Adjustments") {
                LabeledContent("Brightness") {
                    sliderRow(value: $appState.streamManager.filterSettings.brightness, range: -0.5...0.5, suffix: "", scale: 1.0, decimals: 2)
                }
                LabeledContent("Contrast") {
                    sliderRow(value: $appState.streamManager.filterSettings.contrast, range: 0.5...1.8, suffix: "×", scale: 1.0, decimals: 2)
                }
                LabeledContent("Saturation") {
                    sliderRow(value: $appState.streamManager.filterSettings.saturation, range: 0.0...2.0, suffix: "×", scale: 1.0, decimals: 2)
                }
                LabeledContent("Sharpness") {
                    sliderRow(value: $appState.streamManager.filterSettings.sharpness, range: 0.0...2.0, suffix: "", scale: 1.0, decimals: 2)
                }

                HStack {
                    LabeledContent("3D LUT (.cube)") {
                        Text(appState.streamManager.activeLUTName ?? "None")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if appState.streamManager.activeLUTName != nil {
                        Button("Clear") {
                            appState.streamManager.clearLUT()
                        }
                    }
                    Button("Import .cube…") {
                        showingLUTImporter = true
                    }
                }
            }
        }
        .formStyle(.grouped)
        .task {
            await appState.streamManager.refreshTargets()
        }
    }

    // MARK: - Ambient & Theme Pane

    private var ambientAndThemeDetail: some View {
        Form {
            Section("Ambient Light Sensor") {
                LabeledContent("Status") {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(appState.ambientLightService.sensorAvailable ? Color.green : Color.orange)
                            .frame(width: 8, height: 8)
                        Text(appState.ambientLightService.sensorAvailable ? "Active" : "Unavailable")
                    }
                }
                if let rawLux = appState.ambientLightService.currentLux {
                    LabeledContent("Perceived Illuminance") {
                        Text("\(String(format: "%.1f", rawLux)) lux (smoothed \(String(format: "%.1f", appState.ambientLightService.smoothedLux)) lux)")
                            .monospacedDigit()
                    }
                }
            }

            Section {
                Toggle("Sync External Brightness with Built-in Display", isOn: $appState.settings.syncBrightnessWithBuiltIn)
                Toggle("Dim External Monitors Automatically", isOn: $appState.settings.ambientDimmingEnabled)

                LabeledContent("Minimum Brightness") {
                    sliderRow(value: $appState.settings.ambientMinBrightness, range: 0.05...0.8, suffix: "%", scale: 100)
                }
                LabeledContent("Maximum Brightness") {
                    sliderRow(value: $appState.settings.ambientMaxBrightness, range: 0.2...1.0, suffix: "%", scale: 100)
                }
                LabeledContent("Dark Room Lux") {
                    sliderRow(value: $appState.settings.ambientMinLux, range: 0...100, suffix: " lx", scale: 1)
                }
                LabeledContent("Bright Room Lux") {
                    sliderRow(value: $appState.settings.ambientMaxLux, range: 50...1000, suffix: " lx", scale: 1)
                }

                let externals = appState.displayManager.displays.filter { !$0.isBuiltIn }
                ForEach(externals) { display in
                    HStack {
                        Toggle("Control \(display.name)", isOn: Binding(
                            get: { !appState.settings.excludedExternalDisplayIDs.contains(display.id) },
                            set: { included in
                                if included {
                                    appState.settings.excludedExternalDisplayIDs.remove(display.id)
                                } else {
                                    appState.settings.excludedExternalDisplayIDs.insert(display.id)
                                }
                            }
                        ))
                        if let delta = appState.externalBrightnessDelta(for: display), abs(delta) >= 0.01 {
                            Spacer()
                            let pct = Int((delta * 100).rounded())
                            Text(pct >= 0 ? "+\(pct)% offset" : "\(pct)% offset")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("External Monitor Auto-Dimming")
            } footer: {
                Text("Maps the Mac's perceived ambient light or built-in display to external monitors using DDC/CI or software dimming. Per-display brightness offsets (deltas) are preserved so external monitors can always be tuned independently.")
            }

            Section {
                Toggle("Sync External Brightness with Sunrise–Sunset", isOn: $appState.settings.sunriseSunsetSyncEnabled)
                    .onChange(of: appState.settings.sunriseSunsetSyncEnabled) { _, enabled in
                        if enabled && !appState.settings.solarUseCustomSchedule {
                            appState.locationService.requestLocationIfNeeded()
                        }
                    }

                let solar = appState.currentSolarStatus()
                LabeledContent("Solar Phase") {
                    Text("\(solar.phase.rawValue) (\(Int((solar.target * 100).rounded()))% base)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Sunrise / Sunset") {
                    Text("\(solar.times.sunrise.formatted(date: .omitted, time: .shortened)) / \(solar.times.sunset.formatted(date: .omitted, time: .shortened))")
                        .monospacedDigit()
                }

                Toggle("Use Custom Schedule", isOn: $appState.settings.solarUseCustomSchedule)

                if appState.settings.solarUseCustomSchedule {
                    DatePicker("Sunrise Time", selection: solarMinutesBinding(\.solarCustomSunriseMinutes), displayedComponents: .hourAndMinute)
                    DatePicker("Sunset Time", selection: solarMinutesBinding(\.solarCustomSunsetMinutes), displayedComponents: .hourAndMinute)
                } else {
                    LabeledContent("Location") {
                        HStack(spacing: 8) {
                            if let lat = appState.settings.solarLatitude, let lon = appState.settings.solarLongitude {
                                Text(String(format: "%.2f°, %.2f°", lat, lon))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("Estimated from Time Zone")
                                    .foregroundStyle(.secondary)
                            }
                            Button("Update") {
                                appState.locationService.refreshLocation()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }

                LabeledContent("Night Brightness") {
                    sliderRow(value: $appState.settings.solarMinBrightness, range: 0.05...0.8, suffix: "%", scale: 100)
                }
                LabeledContent("Day Brightness") {
                    sliderRow(value: $appState.settings.solarMaxBrightness, range: 0.2...1.0, suffix: "%", scale: 100)
                }
                LabeledContent("Transition Window") {
                    sliderRow(value: $appState.settings.solarTransitionMinutes, range: 15...120, suffix: " min", scale: 1)
                }
            } header: {
                Text("Sunrise–Sunset Sync")
            } footer: {
                Text("Smoothly ramps external DDC/CI display brightness around local sunrise and sunset while preserving each monitor's manual brightness delta.")
            }

            Section {
                Toggle("Switch Dark & Light Mode Automatically", isOn: $appState.settings.autoAppearanceEnabled)

                LabeledContent("Current Appearance") {
                    Picker("Appearance", selection: Binding(
                        get: { appState.appearanceService.currentAppearance },
                        set: { appState.appearanceService.setAppearance($0) }
                    )) {
                        Text("Light").tag(AppearanceService.SystemAppearance.light)
                        Text("Dark").tag(AppearanceService.SystemAppearance.dark)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 160)
                }

                LabeledContent("Switch Threshold") {
                    sliderRow(value: $appState.settings.appearanceDarkThresholdLux, range: 5...200, suffix: " lx", scale: 1)
                }
                LabeledContent("Hysteresis Band") {
                    sliderRow(value: $appState.settings.appearanceHysteresisLux, range: 2...60, suffix: " lx", scale: 1)
                }
                LabeledContent("Switch Delay") {
                    sliderRow(value: $appState.settings.appearanceDebounceSeconds, range: 1...15, suffix: " s", scale: 1)
                }

                if let pending = appState.appearanceService.pendingTarget {
                    LabeledContent("Pending Transition") {
                        Text("Switching to \(pending.rawValue) Mode…")
                            .foregroundStyle(Color.accentColor)
                    }
                }
            } header: {
                Text("Automatic Appearance (DarkModeBuddy)")
            } footer: {
                Text("Uses hysteresis and a sustain delay around the lux threshold to prevent rapid theme switching.")
            }

            Section {
                Toggle("Protect Display Configuration", isOn: $appState.settings.configProtectionEnabled)
                    .onChange(of: appState.settings.configProtectionEnabled) { _, enabled in
                        if enabled { appState.saveProtectedConfiguration() }
                    }
                Button("Save Current Layout & Modes") {
                    appState.saveProtectedConfiguration()
                }
                .disabled(!appState.settings.configProtectionEnabled)
            } header: {
                Text("Configuration Protection")
            } footer: {
                Text("Automatically restores saved resolutions, refresh rates, and display positions on wake or reconnect.")
            }

            Section {
                Toggle("Global Brightness & Volume Hotkeys", isOn: $appState.settings.globalHotkeysEnabled)
                    .onChange(of: appState.settings.globalHotkeysEnabled) { _, _ in
                        appState.syncHotkeySetting()
                    }
                Toggle("Liquid Glass Top-Right HUD", isOn: $appState.settings.useModernHUD)
                    .onChange(of: appState.settings.useModernHUD) { _, _ in
                        appState.syncHotkeySetting()
                    }
                    .help("Show a macOS 26/27-style Liquid Glass HUD in the top-right corner instead of the classic bezel.")
                LabeledContent("External Brightness", value: "⌥⌘↑ / ⌥⌘↓ (or F1 / F2 on external)")
                LabeledContent("External DDC Volume", value: "⌥⌘→ / ⌥⌘←")
                LabeledContent("F1 / F2 Interception") {
                    HStack(spacing: 6) {
                        let active = appState.hotkeyOSDService.isAccessibilityGranted && appState.hotkeyOSDService.isMediaKeyTapActive
                        Circle()
                            .fill(active ? Color.green : Color.orange)
                            .frame(width: 8, height: 8)
                        Text(active ? "Active" : (appState.hotkeyOSDService.isAccessibilityGranted ? "Restart to Activate" : "Needs Accessibility Permission"))
                            .foregroundStyle(.secondary)
                    }
                }
                if !appState.hotkeyOSDService.isAccessibilityGranted {
                    HStack {
                        Text("Grant Accessibility permission to use F1/F2 on external monitors.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Grant Accessibility…") {
                            appState.hotkeyOSDService.requestAccessibilityPermission()
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .controlSize(.small)
                    }
                }
            } header: {
                Text("Keyboard Shortcuts & OSD")
            }

            Section {
                Toggle("Keep Awake", isOn: $appState.keepAwakeService.isEnabled)
                Toggle("Closed-Display Mode (Lid Closed)", isOn: $appState.keepAwakeService.closedDisplayModeEnabled)
                    .disabled(appState.keepAwakeService.isAuthorizingCDM)

                Picker("Auto-Stop Condition", selection: $appState.keepAwakeService.stopCondition) {
                    ForEach(KeepAwakeService.StopCondition.allCases) { condition in
                        Text(condition.rawValue).tag(condition)
                    }
                }
                .pickerStyle(.segmented)

                switch appState.keepAwakeService.stopCondition {
                case .indefinite:
                    EmptyView()

                case .timer:
                    LabeledContent("Duration") {
                        HStack(spacing: 6) {
                            ForEach([15, 30, 60, 120, 240], id: \.self) { mins in
                                let label = mins >= 60 ? "\(mins / 60)h" : "\(mins)m"
                                Button(label) {
                                    appState.keepAwakeService.timerDurationMinutes = mins
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .tint(appState.keepAwakeService.timerDurationMinutes == mins ? .accentColor : .secondary)
                            }
                            Stepper(
                                "\(appState.keepAwakeService.timerDurationMinutes) min",
                                value: $appState.keepAwakeService.timerDurationMinutes,
                                in: 1...1440,
                                step: 5
                            )
                            .monospacedDigit()
                        }
                    }

                    if let remaining = appState.keepAwakeService.remainingSeconds {
                        LabeledContent("Time Remaining") {
                            Text(KeepAwakeService.formatDuration(remaining))
                                .font(.body.monospacedDigit().weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                    }

                case .process:
                    LabeledContent("Watched Process") {
                        HStack(spacing: 8) {
                            Picker("Process", selection: $appState.keepAwakeService.selectedProcess) {
                                Text("Select Process…").tag(Optional<KeepAwakeService.MonitoredProcess>.none)
                                ForEach(appState.keepAwakeService.availableProcesses) { proc in
                                    Text("\(proc.name) (PID \(proc.pid))")
                                        .tag(Optional(proc))
                                }
                            }
                            .labelsHidden()
                            .frame(maxWidth: 260)

                            Button {
                                appState.keepAwakeService.refreshProcesses()
                            } label: {
                                Label("Refresh", systemImage: "arrow.clockwise")
                            }
                            .controlSize(.small)
                        }
                    }
                    .onAppear {
                        appState.keepAwakeService.refreshProcesses()
                    }
                }

                if appState.keepAwakeService.isAuthorizingCDM {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Authorizing Closed-Display Mode…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if appState.keepAwakeService.isEnabled {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(.green)
                            .frame(width: 7, height: 7)
                        Text(
                            appState.keepAwakeService.closedDisplayModeEnabled
                                ? "Active — sleep, lid-sleep & screensaver prevented"
                                : "Active — display sleep & screensaver prevented"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }

                if appState.keepAwakeService.isSystemSleepDisabledExternally {
                    HStack {
                        Label("System sleep is currently disabled in pmset.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Restore Normal Sleep") {
                            appState.keepAwakeService.restoreNormalSleep()
                        }
                        .controlSize(.small)
                    }
                }

                if let error = appState.keepAwakeService.lastError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            } header: {
                Text("Keep Awake & Closed-Display Mode")
            } footer: {
                Text("Standard Keep Awake prevents display sleep and screensaver while the lid is open. Closed-Display Mode also uses pmset to keep your Mac running with the lid closed (prompts once for admin permission) and automatically re-enables sleep when stopped, when the timer expires, or when the watched process exits.")
            }
            .onAppear {
                appState.keepAwakeService.refreshExternalSleepDisabled()
            }

            Section("General") {
                Toggle("Open at Login", isOn: $openAtLogin)
                    .onChange(of: openAtLogin) { _, enabled in
                        do {
                            if enabled {
                                try SMAppService.mainApp.register()
                            } else {
                                try SMAppService.mainApp.unregister()
                            }
                        } catch {
                            openAtLogin = (SMAppService.mainApp.status == .enabled)
                        }
                    }

                HStack {
                    Button(appState.updateService.isChecking ? "Checking…" : "Check for Updates…") {
                        Task { await appState.updateService.checkForUpdates() }
                    }
                    .disabled(appState.updateService.isChecking)
                    Spacer()
                    if let status = appState.updateService.statusMessage {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("v\(appState.updateService.currentVersion)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func sliderRow(
        value: Binding<Double>,
        range: ClosedRange<Double>,
        suffix: String,
        scale: Double,
        decimals: Int = 0
    ) -> some View {
        HStack(spacing: 10) {
            Slider(value: value, in: range)
                .frame(width: 190)
            let scaled = value.wrappedValue * scale
            let formatted = decimals == 0
                ? "\(Int(scaled.rounded()))\(suffix)"
                : String(format: "%.\(decimals)f%@", scaled, suffix)
            Text(formatted)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .trailing)
        }
    }

    private func solarMinutesBinding(_ keyPath: ReferenceWritableKeyPath<AppSettings, Int>) -> Binding<Date> {
        Binding(
            get: {
                let minutes = appState.settings[keyPath: keyPath]
                let start = Calendar.current.startOfDay(for: Date())
                return start.addingTimeInterval(Double(minutes) * 60.0)
            },
            set: { newDate in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                let minutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
                appState.settings[keyPath: keyPath] = max(0, min(1439, minutes))
            }
        )
    }
}
