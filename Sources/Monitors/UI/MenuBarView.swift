import AppKit
import CoreGraphics
import SwiftUI

struct MenuBarView: View {
    private enum Submenu: String {
        case refreshRate = "Refresh Rate"
        case displayModes = "Display Mode"
        case rotation = "Rotation"
        case inputSource = "Input Source"
        case colorProfile = "Color Profile"
        case pip = "Picture in Picture"
        case virtualScreens = "Virtual Screens"
        case keepAwake = "Keep Awake & Lid"
        case tuning = "Tuning & Automation"
    }

    @Bindable var appState: AppState
    var onOpenSettings: () -> Void = {}
    var onCheckUpdates: () -> Void = {}
    var onQuit: () -> Void = {}
    @State private var activeSubmenu: Submenu?
    @State private var selectedDisplayID: CGDirectDisplayID?
    @State private var draftResolutionIndices: [CGDirectDisplayID: Int] = [:]

    private var activeDisplay: DisplayInfo? {
        appState.displayManager.displays.first(where: { $0.id == selectedDisplayID })
            ?? appState.displayManager.displays.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let submenu = activeSubmenu {
                submenuHeader(submenu)
                Divider()
                submenuContent(submenu)
            } else {
                headerSection
                Divider()
                displaysSection
                Divider()
                automationTogglesSection
                Divider()
                submenusSection
                Divider()
                footerSection
            }
        }
        .padding(10)
        .frame(width: 330)
        .id(activeSubmenu)
        .onAppear {
            selectedDisplayID = appState.displayManager.displayUnderCursor()?.id
                ?? appState.displayManager.displays.first?.id
            appState.keepAwakeService.refreshExternalSleepDisabled()
        }
        .onDisappear {
            activeSubmenu = nil
        }
    }

    private var headerSection: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Displays")
                .font(.body.weight(.semibold))
            Spacer()
            if appState.ambientLightService.sensorAvailable {
                Text("\(Int(appState.ambientLightService.smoothedLux.rounded())) lx")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 6)
    }

    private func submenuHeader(_ submenu: Submenu) -> some View {
        HStack(spacing: 8) {
            Button {
                activeSubmenu = nil
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("Displays")
                        .font(.body)
                        .foregroundStyle(.primary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer()

            Text(submenu.rawValue)
                .font(.body.weight(.semibold))
        }
        .padding(.horizontal, 6)
    }

    private var displaysSection: some View {
        let allDisplays = (appState.displayManager.displays + appState.displayManager.disconnectedDisplays)
            .sorted { lhs, rhs in
                if lhs.isBuiltIn != rhs.isBuiltIn { return lhs.isBuiltIn }
                return lhs.id < rhs.id
            }
        let disconnectedIDs = Set(appState.displayManager.disconnectedDisplays.map(\.id))
        let showSelectionHighlight = allDisplays.count > 1

        return VStack(alignment: .leading, spacing: 8) {
            ForEach(allDisplays) { display in
                let isDisconnected = disconnectedIDs.contains(display.id)
                let isSelected = showSelectionHighlight && display.id == activeDisplay?.id
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Button {
                            if !isDisconnected {
                                selectedDisplayID = display.id
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: display.symbolName)
                                    .font(.subheadline)
                                    .foregroundStyle(isDisconnected ? AnyShapeStyle(.tertiary) : (isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary)))
                                    .frame(width: 18)
                                Text(display.name)
                                    .font(.body.weight(isSelected ? .semibold : .medium))
                                    .foregroundStyle(isDisconnected ? .secondary : .primary)
                                    .lineLimit(1)
                                if isSelected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.caption)
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        if isDisconnected {
                            Text("Off")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else if let mode = display.currentMode {
                            Button {
                                selectedDisplayID = display.id
                                activeSubmenu = .displayModes
                            } label: {
                                HStack(spacing: 3) {
                                    Text(mode.resolutionLabel)
                                        .font(.subheadline.monospacedDigit())
                                    Image(systemName: "chevron.right")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                                .foregroundStyle(.secondary)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Choose display mode for \(display.name)")
                        }
                        if !display.isBuiltIn && (isDisconnected || appState.displayManager.displays.count > 1) {
                            Toggle("", isOn: Binding(
                                get: { !isDisconnected },
                                set: { enabled in
                                    appState.displayManager.setDisplayEnabled(enabled, for: display.id)
                                }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .accessibilityLabel("Enable \(display.name)")
                        }
                    }

                    HStack(spacing: 8) {
                        Image(systemName: "sun.max.fill")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(width: 18)
                        Slider(
                            value: Binding(
                                get: { display.brightness },
                                set: { appState.displayManager.setBrightness($0, for: display.id) }
                            ),
                            in: 0.05...1.0
                        )
                        .controlSize(.small)
                        .tint(.accentColor)
                        .disabled(isDisconnected)
                        Text("\(Int((display.brightness * 100).rounded()))%")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                    .opacity(isDisconnected ? 0.45 : 1.0)

                    let logicalModes = appState.displayManager.uniqueLogicalModes(for: display)
                    if !isDisconnected, logicalModes.count > 1, let current = display.currentMode {
                        let actualIdx = logicalModes.firstIndex(where: { $0.width == current.width }) ?? 0
                        let shownIdx = draftResolutionIndices[display.id] ?? actualIdx
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(width: 18)
                            Slider(
                                value: Binding(
                                    get: { Double(shownIdx) },
                                    set: { newVal in
                                        let idx = max(0, min(logicalModes.count - 1, Int(newVal.rounded())))
                                        draftResolutionIndices[display.id] = idx
                                    }
                                ),
                                in: 0...Double(logicalModes.count - 1),
                                onEditingChanged: { isEditing in
                                    if !isEditing {
                                        let targetIdx = draftResolutionIndices.removeValue(forKey: display.id) ?? actualIdx
                                        if targetIdx != actualIdx {
                                            appState.displayManager.applyDisplayMode(logicalModes[targetIdx], for: display.id)
                                        }
                                    }
                                }
                            )
                            .controlSize(.small)
                            Text("\(String(logicalModes[shownIdx].width))p")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(draftResolutionIndices[display.id] != nil ? Color.accentColor : .secondary)
                                .lineLimit(1)
                                .frame(width: 44, alignment: .trailing)
                        }
                    }

                    if !isDisconnected && !display.isBuiltIn && display.supportsDDC && display.supportsDDCVolume {
                        HStack(spacing: 8) {
                            Button {
                                appState.displayManager.toggleMute(for: display.id)
                            } label: {
                                Image(systemName: display.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(display.isMuted ? Color.red : Color.secondary)
                                    .frame(width: 18)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(display.isMuted ? "Unmute \(display.name)" : "Mute \(display.name)")

                            Slider(
                                value: Binding(
                                    get: { Double(display.ddcVolume) },
                                    set: { appState.displayManager.setDDCVolume(Int($0.rounded()), for: display.id) }
                                ),
                                in: 0...100
                            )
                            .controlSize(.small)
                            .tint(.accentColor)
                            .disabled(display.isMuted)

                            Text("\(display.ddcVolume)%")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 44, alignment: .trailing)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, showSelectionHighlight ? 8 : 0)
                .background {
                    if showSelectionHighlight {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isSelected ? Color.accentColor.opacity(0.08) : Color.primary.opacity(0.03))
                    }
                }
                .overlay {
                    if showSelectionHighlight {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                isSelected ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.08),
                                lineWidth: 1
                            )
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    if showSelectionHighlight && !isDisconnected {
                        selectedDisplayID = display.id
                    }
                }
            }
        }
    }

    private var automationTogglesSection: some View {
        let hasBuiltIn = appState.displayManager.displays.contains { $0.isBuiltIn }

        return VStack(alignment: .leading, spacing: 6) {
            if let display = activeDisplay, !display.isBuiltIn {
                if appState.activeHiDPIMirror(for: display.id) != nil || appState.canEnableExternalHiDPI(for: display) {
                    subpixelHiDPIRow(for: display)
                }
                toggleRow(
                    title: "Auto-Brightness",
                    systemImage: "sun.min",
                    isOn: Binding(
                        get: { appState.isAmbientDimmingEnabled(for: display) },
                        set: { appState.setAmbientDimming($0, for: display) }
                    )
                )
                toggleRow(
                    title: "Sunrise–Sunset Sync",
                    systemImage: "sun.horizon",
                    trailingValue: appState.isSunriseSunsetEnabled(for: display) ? appState.currentSolarStatus().phase.rawValue : nil,
                    isOn: Binding(
                        get: { appState.isSunriseSunsetEnabled(for: display) },
                        set: { appState.setSunriseSunset($0, for: display) }
                    )
                )
                if hasBuiltIn {
                    toggleRow(
                        title: "Sync with Built-in",
                        systemImage: "sun.max",
                        isOn: Binding(
                            get: { appState.isBuiltInSyncEnabled(for: display) },
                            set: { appState.setBuiltInSync($0, for: display) }
                        )
                    )
                }
                Divider()
                    .padding(.vertical, 2)
            }
            toggleRow(
                title: "Auto Dark / Light Mode",
                systemImage: "circle.lefthalf.filled",
                trailingValue: appState.appearanceService.currentAppearance.rawValue,
                isOn: $appState.settings.autoAppearanceEnabled
            )
            toggleRow(
                title: "Keep Display Awake",
                systemImage: "cup.and.saucer",
                trailingValue: appState.keepAwakeService.statusSummary,
                isOn: $appState.keepAwakeService.isEnabled
            )
            if appState.keepAwakeService.isSystemSleepDisabledExternally && !appState.keepAwakeService.closedDisplayModeEnabled {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text("System sleep is disabled")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Restore") {
                        appState.keepAwakeService.restoreNormalSleep()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 6)
    }

    private func toggleRow(
        title: String,
        systemImage: String,
        trailingValue: String? = nil,
        isOn: Binding<Bool>
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(width: 18)
            Text(title)
                .font(.body)
                .lineLimit(1)
            Spacer()
            if let trailingValue {
                Text(trailingValue)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }

    // MARK: - Submenu Navigation Rows

    private var submenusSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let display = activeDisplay {
                let rateModes = appState.displayManager.refreshRateModes(for: display)
                if rateModes.count > 1, let current = display.currentMode {
                    submenuTrigger(
                        id: .refreshRate,
                        badge: DisplayModeDescriptor.formatRefreshRate(current.refreshRate, isBuiltIn: display.isBuiltIn),
                        systemImage: "gauge.with.needle"
                    )
                }

                submenuTrigger(
                    id: .displayModes,
                    badge: display.currentMode?.resolutionLabel ?? "",
                    systemImage: "rectangle.on.rectangle"
                )

                if !display.isBuiltIn {
                    submenuTrigger(
                        id: .rotation,
                        badge: display.rotation == 0 ? "Standard" : "\(display.rotation)°",
                        systemImage: "rotate.right"
                    )
                    if display.supportsDDC {
                        submenuTrigger(
                            id: .inputSource,
                            badge: "",
                            systemImage: "rectangle.connected.to.line.below"
                        )
                    }
                }

                submenuTrigger(
                    id: .colorProfile,
                    badge: "",
                    systemImage: "paintpalette"
                )

                Divider()
                    .padding(.vertical, 2)
            }

            submenuTrigger(
                id: .pip,
                badge: appState.streamManager.isStreaming ? "Live" : "",
                systemImage: "pip"
            )

            submenuTrigger(
                id: .virtualScreens,
                badge: appState.virtualDisplayService.activeDisplays.isEmpty ? "" : "\(appState.virtualDisplayService.activeDisplays.count)",
                systemImage: "plus.rectangle.on.rectangle"
            )

            if activeDisplay?.isBuiltIn != false {
                submenuTrigger(
                    id: .keepAwake,
                    badge: appState.keepAwakeService.statusSummary ?? (appState.keepAwakeService.isSystemSleepDisabledExternally ? "Sleep Off" : ""),
                    systemImage: "moon.zzz"
                )
            }

            submenuTrigger(
                id: .tuning,
                badge: "",
                systemImage: "slider.horizontal.3"
            )
        }
    }

    private var footerSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            footerRow(title: "Display Settings…", systemImage: "gearshape", shortcut: "⌘,", action: onOpenSettings)
            footerRow(title: "Check for Updates…", systemImage: "arrow.triangle.2.circlepath", action: onCheckUpdates)
            Divider()
                .padding(.vertical, 4)
            footerRow(title: "Quit Monitors", systemImage: "power", shortcut: "⌘Q", action: onQuit)
        }
    }

    private func footerRow(
        title: String,
        systemImage: String,
        shortcut: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        HoverMenuRow(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
                Text(title)
                    .font(.body)
                Spacer()
                if let shortcut {
                    Text(shortcut)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    private func submenuTrigger(id: Submenu, badge: String, systemImage: String) -> some View {
        HoverMenuRow {
            activeSubmenu = id
        } label: {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
                Text(id.rawValue)
                    .font(.body)
                Spacer()
                if !badge.isEmpty {
                    Text(badge)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    @ViewBuilder
    private func subpixelHiDPIRow(for display: DisplayInfo) -> some View {
        let activeMirror = appState.activeHiDPIMirror(for: display.id)
        if activeMirror != nil || appState.canEnableExternalHiDPI(for: display) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(width: 18)
                    Text("Subpixel HiDPI")
                        .font(.body)
                    Spacer()
                    if appState.isTogglingExternalHiDPI {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Toggle("", isOn: Binding(
                        get: { activeMirror != nil },
                        set: { enabled in
                            if enabled {
                                Task {
                                    if let virtualID = await appState.enableExternalHiDPI(for: display) {
                                        selectedDisplayID = virtualID
                                    }
                                }
                            } else if let activeMirror {
                                if let physicalID = appState.disableExternalHiDPI(for: activeMirror) {
                                    selectedDisplayID = physicalID
                                }
                            }
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(appState.isTogglingExternalHiDPI)
                }
                if let error = appState.lastHiDPIError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
    }

    // MARK: - Submenu Detail Pages

    @ViewBuilder
    private func submenuContent(_ submenu: Submenu) -> some View {
        switch submenu {
        case .refreshRate:
            if let display = activeDisplay, let current = display.currentMode {
                let rateModes = appState.displayManager.refreshRateModes(for: display)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(rateModes) { mode in
                        let selected = abs(mode.refreshRate - current.refreshRate) < 0.02
                        submenuOptionButton(
                            label: DisplayModeDescriptor.formatRefreshRate(mode.refreshRate, isBuiltIn: display.isBuiltIn),
                            isSelected: selected
                        ) {
                            appState.displayManager.applyDisplayMode(mode, for: display.id)
                        }
                    }
                }
            }

        case .displayModes:
            if let display = activeDisplay {
                VStack(alignment: .leading, spacing: 6) {
                    let grouped = appState.displayManager.uniqueResolutionModes(for: display)
                    let allModes = grouped.hidpi + grouped.lodpi

                    if appState.activeHiDPIMirror(for: display.id) != nil || appState.canEnableExternalHiDPI(for: display) {
                        subpixelHiDPIRow(for: display)
                            .padding(.horizontal, 6)
                        Divider()
                    }

                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(allModes) { mode in
                                let selected = display.currentMode?.width == mode.width
                                    && display.currentMode?.height == mode.height
                                    && display.currentMode?.isHiDPI == mode.isHiDPI
                                let isNoNotch = appState.displayManager.isNoNotchVariant(mode, in: display)
                                let isDefaultMode = appState.displayManager.isDefaultDisplayMode(mode, in: display)

                                HoverMenuRow {
                                    appState.displayManager.applyDisplayMode(mode, for: display.id)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "checkmark")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .opacity(selected ? 1 : 0)
                                            .frame(width: 16)
                                        Text(mode.resolutionLabel)
                                            .font(.body)
                                            .lineLimit(1)
                                        Spacer()
                                        HStack(spacing: 4) {
                                            if isDefaultMode {
                                                ModeTag(text: "Default", color: .blue)
                                            }
                                            if isNoNotch {
                                                ModeTag(text: "No Notch", color: .purple)
                                            }
                                            ModeTag(
                                                text: mode.isHiDPI ? "HiDPI" : "LoDPI",
                                                color: mode.isHiDPI ? .green : .orange
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 260)
                }
            }

        case .rotation:
            if let display = activeDisplay {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach([(0, "Standard (0°)"), (90, "90°"), (180, "180°"), (270, "270°")], id: \.0) { angle, label in
                        submenuOptionButton(label: label, isSelected: display.rotation == angle) {
                            appState.displayManager.setRotation(angle, for: display.id)
                        }
                    }
                }
            }

        case .inputSource:
            if let display = activeDisplay {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(DisplayManager.commonInputSources, id: \.code) { source in
                        submenuOptionButton(label: source.name, isSelected: false) {
                            appState.displayManager.setInputSource(source.code, for: display.id)
                        }
                    }
                }
            }

        case .colorProfile:
            if let display = activeDisplay {
                let currentURL = appState.colorProfileService.currentProfileURL(for: display.id)
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        submenuOptionButton(label: "Display Default", isSelected: currentURL == nil) {
                            appState.colorProfileService.setProfile(nil, for: display.id)
                        }
                        ForEach(appState.colorProfileService.installedProfiles) { profile in
                            submenuOptionButton(label: profile.name, isSelected: currentURL == profile.url) {
                                appState.colorProfileService.setProfile(profile.url, for: display.id)
                            }
                        }
                    }
                }
                .frame(height: 220)
            }

        case .pip:
            VStack(alignment: .leading, spacing: 8) {
                if appState.streamManager.isStreaming {
                    HStack {
                        Text("Streaming: \(appState.streamManager.activeTargetTitle ?? "Active")")
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        Spacer()
                        Button("Stop") {
                            Task { await appState.streamManager.stopStreaming() }
                        }
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 6)
                    Divider()
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(appState.streamManager.availableTargets.prefix(12)) { target in
                            submenuOptionButton(label: "\(target.title) (\(target.subtitle))", isSelected: false) {
                                Task { await appState.streamManager.startStreaming(target: target) }
                            }
                        }
                        if !appState.streamManager.hasScreenRecordingPermission {
                            Button("Grant Screen Recording…") {
                                appState.streamManager.requestPermission()
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .controlSize(.small)
                            .padding(.horizontal, 6)
                        } else if appState.streamManager.availableTargets.isEmpty {
                            Text("No targets available.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                        }
                    }
                }
                .frame(height: 200)
            }
            .task {
                await appState.streamManager.refreshTargets()
            }

        case .virtualScreens:
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    ForEach([(1920, 1080, "1080p"), (2560, 1440, "1440p"), (3840, 2160, "4K")], id: \.2) { w, h, label in
                        Button("+ \(label)") {
                            if let created = appState.virtualDisplayService.createVirtualDisplay(
                                name: "Virtual \(label)",
                                width: w,
                                height: h,
                                hiDPI: true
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
                        .controlSize(.small)
                    }
                }
                .padding(.horizontal, 6)

                if !appState.streamManager.hasScreenRecordingPermission && !appState.virtualDisplayService.activeDisplays.isEmpty {
                    Button("Grant Screen Recording for Live Preview…") {
                        appState.streamManager.requestPermission()
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .controlSize(.small)
                    .padding(.horizontal, 6)
                }

                if appState.virtualDisplayService.activeDisplays.isEmpty {
                    Text("No active virtual displays.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                } else {
                    ForEach(appState.virtualDisplayService.activeDisplays) { vDisplay in
                        HStack {
                            Text("\(vDisplay.name) (\(vDisplay.width)×\(vDisplay.height))")
                                .font(.subheadline)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button(role: .destructive) {
                                if let mirrorTarget = vDisplay.mirroredToDisplayID {
                                    appState.displayManager.setMirror(displayID: mirrorTarget, mirrorOf: kCGNullDirectDisplay)
                                }
                                appState.virtualDisplayService.removeVirtualDisplay(id: vDisplay.id)
                                appState.displayManager.refreshDisplays()
                            } label: {
                                Image(systemName: "trash")
                                    .font(.subheadline)
                            }
                            .buttonStyle(.borderless)
                            .help("Remove Virtual Display")
                            .accessibilityLabel("Remove \(vDisplay.name)")
                        }
                        .padding(.horizontal, 6)
                    }
                }
            }

        case .tuning:
            VStack(alignment: .leading, spacing: 8) {
                compactSlider(
                    label: "Min Bright",
                    value: $appState.settings.ambientMinBrightness,
                    range: 0.05...0.8,
                    formatted: "\(Int((appState.settings.ambientMinBrightness * 100).rounded()))%"
                )
                compactSlider(
                    label: "Max Bright",
                    value: $appState.settings.ambientMaxBrightness,
                    range: 0.2...1.0,
                    formatted: "\(Int((appState.settings.ambientMaxBrightness * 100).rounded()))%"
                )
                compactSlider(
                    label: "Theme Lux",
                    value: $appState.settings.appearanceDarkThresholdLux,
                    range: 5...200,
                    formatted: "\(Int(appState.settings.appearanceDarkThresholdLux.rounded())) lx"
                )
                compactSlider(
                    label: "Theme Delay",
                    value: $appState.settings.appearanceDebounceSeconds,
                    range: 1...15,
                    formatted: "\(Int(appState.settings.appearanceDebounceSeconds.rounded())) s"
                )
                Divider()
                HStack {
                    Toggle("Protect Config", isOn: $appState.settings.configProtectionEnabled)
                        .onChange(of: appState.settings.configProtectionEnabled) { _, enabled in
                            if enabled { appState.saveProtectedConfiguration() }
                        }
                    Spacer()
                    Toggle("Hotkeys", isOn: $appState.settings.globalHotkeysEnabled)
                        .onChange(of: appState.settings.globalHotkeysEnabled) { _, _ in
                            appState.syncHotkeySetting()
                        }
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.subheadline)
            }
            .padding(.horizontal, 6)

        case .keepAwake:
            keepAwakeSubmenuContent
        }
    }

    private var keepAwakeSubmenuContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            toggleRow(
                title: "Keep Awake",
                systemImage: "cup.and.saucer",
                trailingValue: appState.keepAwakeService.statusSummary,
                isOn: $appState.keepAwakeService.isEnabled
            )

            toggleRow(
                title: "Closed-Display Mode",
                systemImage: "laptopcomputer.slash",
                isOn: $appState.keepAwakeService.closedDisplayModeEnabled
            )
            .disabled(appState.keepAwakeService.isAuthorizingCDM)

            Text("Keeps Mac awake with lid closed using pmset and prevents sleep & screensaver. Prompts once for admin permission; sleep re-enables automatically.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if appState.keepAwakeService.isAuthorizingCDM {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Authorizing Closed-Display Mode…")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else if appState.keepAwakeService.isEnabled {
                HStack(spacing: 6) {
                    Circle()
                        .fill(.green)
                        .frame(width: 6, height: 6)
                    Text(
                        appState.keepAwakeService.closedDisplayModeEnabled
                            ? "Active — sleep, lid-sleep & screensaver prevented"
                            : "Active — display sleep & screensaver prevented"
                    )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Auto-Stop")
                        .font(.subheadline)
                    Spacer()
                    Picker("Auto-Stop", selection: $appState.keepAwakeService.stopCondition) {
                        Text("Indefinite").tag(KeepAwakeService.StopCondition.indefinite)
                        Text("Timer").tag(KeepAwakeService.StopCondition.timer)
                        Text("Process").tag(KeepAwakeService.StopCondition.process)
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }

                switch appState.keepAwakeService.stopCondition {
                case .indefinite:
                    EmptyView()

                case .timer:
                    HStack {
                        Text("Duration")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Stepper(
                            value: $appState.keepAwakeService.timerDurationMinutes,
                            in: 1...1440,
                            step: 5
                        ) {
                            Text("\(appState.keepAwakeService.timerDurationMinutes) min")
                                .font(.subheadline.monospacedDigit())
                        }
                        .fixedSize()
                    }

                    HStack(spacing: 6) {
                        ForEach([15, 30, 60, 120, 240], id: \.self) { mins in
                            let label = mins >= 60 ? "\(mins / 60)h" : "\(mins)m"
                            let selected = appState.keepAwakeService.timerDurationMinutes == mins
                            Button {
                                appState.keepAwakeService.timerDurationMinutes = mins
                            } label: {
                                Text(label)
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .tint(selected ? .accentColor : .secondary)
                        }
                    }

                    if let remaining = appState.keepAwakeService.remainingSeconds {
                        HStack {
                            Text("Remaining")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(KeepAwakeService.formatDuration(remaining))
                                .font(.subheadline.monospacedDigit().weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                    }

                case .process:
                    HStack(spacing: 6) {
                        Picker("Process", selection: $appState.keepAwakeService.selectedProcess) {
                            Text("Select Process…").tag(Optional<KeepAwakeService.MonitoredProcess>.none)
                            ForEach(appState.keepAwakeService.availableProcesses) { proc in
                                Text("\(proc.name) (\(proc.pid))")
                                    .tag(Optional(proc))
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)

                        Button {
                            appState.keepAwakeService.refreshProcesses()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Refresh Running Processes")
                    }
                    .onAppear {
                        appState.keepAwakeService.refreshProcesses()
                    }

                    if let proc = appState.keepAwakeService.selectedProcess {
                        Text("Watching \(proc.name) (PID \(proc.pid)) — sleep resumes on exit.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if appState.keepAwakeService.isSystemSleepDisabledExternally {
                Divider()
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.caption)
                    Text("System sleep is disabled.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Restore") {
                        appState.keepAwakeService.restoreNormalSleep()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }

            if let error = appState.keepAwakeService.lastError {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 6)
    }

    private func submenuOptionButton(
        label: String,
        detail: String? = nil,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HoverMenuRow(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .opacity(isSelected ? 1 : 0)
                    .frame(width: 16)
                Text(label)
                    .font(.body)
                    .lineLimit(1)
                Spacer()
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func compactSlider(
        label: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        formatted: String
    ) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(width: 82, alignment: .leading)
            Slider(value: value, in: range)
                .controlSize(.small)
                .tint(.accentColor)
            Text(formatted)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
        }
    }

}

private struct ModeTag: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.16), in: Capsule())
    }
}

private struct HoverMenuRow<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            label()
                .padding(.horizontal, 8)
                .padding(.vertical, 5.5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isHovered ? Color.primary.opacity(0.09) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}
