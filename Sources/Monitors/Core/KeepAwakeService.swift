import AppKit
import Foundation
import IOKit.pwr_mgt
import Observation

/// Prevents display/system sleep via IOKit assertions and optional Closed-Display Mode (`pmset disablesleep`),
/// with automatic timer countdown and process-exit restoration.
@MainActor
@Observable
final class KeepAwakeService {
    enum StopCondition: String, CaseIterable, Identifiable {
        case indefinite = "Indefinite"
        case timer = "Timer"
        case process = "While Process Runs"

        var id: String { rawValue }
    }

    struct MonitoredProcess: Identifiable, Hashable, Sendable {
        let pid: Int32
        let name: String
        let isApp: Bool

        var id: Int32 { pid }
    }

    var isEnabled: Bool = false {
        didSet {
            guard isEnabled != oldValue else { return }
            if isEnabled {
                startSession()
            } else {
                stopSession()
            }
        }
    }

    var closedDisplayModeEnabled: Bool = false {
        didSet {
            guard closedDisplayModeEnabled != oldValue, !isRevertingCDM else { return }
            if closedDisplayModeEnabled {
                enableClosedDisplayMode()
            } else {
                disableClosedDisplayMode()
            }
        }
    }

    var stopCondition: StopCondition = .indefinite {
        didSet {
            guard stopCondition != oldValue else { return }
            reconfigureAutoStop()
        }
    }

    var timerDurationMinutes: Int = 60 {
        didSet {
            let clamped = max(1, min(1440, timerDurationMinutes))
            if timerDurationMinutes != clamped {
                timerDurationMinutes = clamped
                return
            }
            if isEnabled && stopCondition == .timer {
                resetTimerDeadline()
            }
        }
    }

    var selectedProcess: MonitoredProcess? {
        didSet {
            if isEnabled && stopCondition == .process {
                configureProcessMonitor()
            }
        }
    }

    private(set) var remainingSeconds: Int?
    private(set) var availableProcesses: [MonitoredProcess] = []
    private(set) var lastError: String?
    private(set) var isSystemSleepDisabledExternally: Bool = false
    private(set) var isAuthorizingCDM: Bool = false

    var statusSummary: String? {
        guard isEnabled || closedDisplayModeEnabled else { return nil }
        var parts: [String] = []
        if closedDisplayModeEnabled {
            parts.append("CDM")
        }
        switch stopCondition {
        case .indefinite:
            break
        case .timer:
            if let remainingSeconds {
                parts.append(Self.formatDuration(remainingSeconds))
            }
        case .process:
            if let proc = selectedProcess {
                parts.append(proc.name)
            }
        }
        return parts.isEmpty ? "On" : parts.joined(separator: " · ")
    }

    nonisolated private static let sudoersPath = "/private/etc/sudoers.d/monitors-sleep-restore"
    nonisolated private static let sudoersTempPath = "/private/etc/sudoers.d/.monitors-sleep-restore.tmp"
    nonisolated private static let sudoersRule = "%admin ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1"

    @ObservationIgnored nonisolated(unsafe) private var assertionID: IOPMAssertionID = 0
    @ObservationIgnored nonisolated(unsafe) private var hasAssertion = false
    @ObservationIgnored private var activityToken: NSObjectProtocol?
    @ObservationIgnored private var monitorTask: Task<Void, Never>?
    @ObservationIgnored private var timerDeadline: Date?
    @ObservationIgnored private var verifySleepTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var cdmLockFileURL: URL?
    @ObservationIgnored private var cdmWatchdogProcess: Process?
    @ObservationIgnored private var isRevertingCDM = false

    init() {
        refreshProcesses()
        refreshExternalSleepDisabled()
    }

    deinit {
        if hasAssertion {
            IOPMAssertionRelease(assertionID)
        }
        if let cdmLockFileURL {
            try? FileManager.default.removeItem(at: cdmLockFileURL)
        }
    }

    func stopAll(synchronous: Bool = false) {
        if closedDisplayModeEnabled {
            isRevertingCDM = true
            closedDisplayModeEnabled = false
            isRevertingCDM = false
            disableClosedDisplayMode(synchronous: synchronous)
        }
        if isEnabled {
            isEnabled = false
        } else {
            stopSession()
        }
    }

    func refreshProcesses() {
        let selfPID = ProcessInfo.processInfo.processIdentifier
        var seen = Set<Int32>()
        var result: [MonitoredProcess] = []

        for app in NSWorkspace.shared.runningApplications {
            let pid = app.processIdentifier
            guard pid > 0, pid != selfPID, !seen.contains(pid) else { continue }
            guard app.activationPolicy == .regular || app.activationPolicy == .accessory else { continue }
            let name = app.localizedName ?? app.bundleURL?.deletingPathExtension().lastPathComponent ?? "App \(pid)"
            seen.insert(pid)
            result.append(MonitoredProcess(pid: pid, name: name, isApp: true))
        }

        let cliProcesses = Self.fetchUserCLIProcesses(excluding: seen, selfPID: selfPID)
        result.append(contentsOf: cliProcesses)

        result.sort { lhs, rhs in
            if lhs.isApp != rhs.isApp { return lhs.isApp }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        availableProcesses = result
        if let selected = selectedProcess, !Self.isProcessAlive(selected.pid) {
            if !isEnabled {
                selectedProcess = nil
            }
        }
    }

    func checkExternalSleepDisabled() {
        refreshExternalSleepDisabled()
    }

    func refreshExternalSleepDisabled() {
        guard !closedDisplayModeEnabled else {
            isSystemSleepDisabledExternally = false
            return
        }
        Task { [weak self] in
            let disabled = await Task.detached(priority: .utility) {
                Self.readPMSetSleepDisabled()
            }.value
            guard let self, !self.closedDisplayModeEnabled else { return }
            self.isSystemSleepDisabledExternally = disabled
            if !disabled {
                Self.cleanupStaleLockFiles()
                if self.lastError?.hasPrefix("System sleep is still disabled") == true {
                    self.lastError = nil
                }
            }
        }
    }

    func restoreNormalSleep() {
        lastError = nil
        verifySleepTask?.cancel()
        verifySleepTask = nil
        Task { [weak self] in
            let restored = await Task.detached(priority: .userInitiated) {
                Self.restoreSleepWithoutPrompt()
            }.value
            guard let self else { return }
            if restored {
                self.cdmWatchdogProcess?.terminate()
                self.cdmWatchdogProcess = nil
                Self.cleanupStaleLockFiles()
                self.isSystemSleepDisabledExternally = false
                self.lastError = nil
                return
            }

            let command = "\(Self.installSudoersCommand()); /usr/bin/pmset -a disablesleep 0"
            let result = await Self.runPrivilegedShell(command)
            switch result {
            case .success:
                let stillDisabled = await Task.detached(priority: .utility) {
                    Self.readPMSetSleepDisabled()
                }.value
                self.isSystemSleepDisabledExternally = stillDisabled
                if stillDisabled {
                    self.lastError = "System sleep is still disabled in pmset."
                } else {
                    self.cdmWatchdogProcess?.terminate()
                    self.cdmWatchdogProcess = nil
                    Self.cleanupStaleLockFiles()
                    self.lastError = nil
                }
            case .cancelled:
                break
            case .failure(let message):
                self.lastError = message
            }
        }
    }

    // MARK: - Session Lifecycle

    private func startSession() {
        lastError = nil
        acquireAssertion()
        guard hasAssertion else {
            isEnabled = false
            return
        }
        beginAppNapPrevention()
        reconfigureAutoStop()
    }

    private func stopSession() {
        monitorTask?.cancel()
        monitorTask = nil
        timerDeadline = nil
        remainingSeconds = nil
        endAppNapPrevention()
        releaseAssertion()

        if closedDisplayModeEnabled {
            isRevertingCDM = true
            closedDisplayModeEnabled = false
            isRevertingCDM = false
            disableClosedDisplayMode()
        }
    }

    private func reconfigureAutoStop() {
        monitorTask?.cancel()
        monitorTask = nil
        timerDeadline = nil
        remainingSeconds = nil

        guard isEnabled else { return }

        switch stopCondition {
        case .indefinite:
            break
        case .timer:
            resetTimerDeadline()
            startMonitorLoop()
        case .process:
            configureProcessMonitor()
        }
    }

    private func resetTimerDeadline() {
        let totalSeconds = max(60, timerDurationMinutes * 60)
        timerDeadline = Date().addingTimeInterval(TimeInterval(totalSeconds))
        remainingSeconds = totalSeconds
    }

    private func configureProcessMonitor() {
        guard isEnabled, stopCondition == .process else { return }
        if let selected = selectedProcess, !Self.isProcessAlive(selected.pid) {
            selectedProcess = nil
            isEnabled = false
            return
        }
        startMonitorLoop()
    }

    private func startMonitorLoop() {
        monitorTask?.cancel()
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, self.isEnabled else { return }

                switch self.stopCondition {
                case .indefinite:
                    return
                case .timer:
                    guard let deadline = self.timerDeadline else { return }
                    let remaining = Int(ceil(deadline.timeIntervalSinceNow))
                    if remaining <= 0 {
                        self.remainingSeconds = 0
                        self.isEnabled = false
                        return
                    }
                    self.remainingSeconds = remaining
                case .process:
                    if let target = self.selectedProcess, !Self.isProcessAlive(target.pid) {
                        self.selectedProcess = nil
                        self.isEnabled = false
                        return
                    }
                }
            }
        }
    }

    // MARK: - Closed-Display Mode (pmset disablesleep)

    private func enableClosedDisplayMode() {
        guard !isAuthorizingCDM else { return }
        lastError = nil
        verifySleepTask?.cancel()
        verifySleepTask = nil

        guard let lockDir = Self.lockDirectoryURL(),
              let lockURL = createLockFile() else {
            lastError = "Unable to create Closed-Display Mode session file."
            revertCDM()
            return
        }

        let monitorsPID = ProcessInfo.processInfo.processIdentifier
        let escapedLock = Self.shellSingleQuoted(lockURL.path)
        let escapedDir = Self.shellSingleQuoted(lockDir.path)
        let escapedSudoersPath = Self.shellSingleQuoted(Self.sudoersPath)
        let fallbackWatchdogBody = """
        cleanup() {
            if ! /bin/kill -0 \(monitorsPID) 2>/dev/null || [ -z "$(/bin/ls \(escapedDir)/cdm-*.lock 2>/dev/null)" ]; then
                /usr/bin/pmset -a disablesleep 0 >/dev/null 2>&1
            fi
            /bin/rm -f \(escapedLock)
        }
        trap cleanup EXIT INT TERM
        while [ -f \(escapedLock) ] && /bin/kill -0 \(monitorsPID) 2>/dev/null; do /bin/sleep 1; done
        """
        let command = "\(Self.installSudoersCommand()); /usr/bin/pmset -a disablesleep 1; if [ $? -eq 0 ] && [ ! -f \(escapedSudoersPath) ]; then /usr/bin/nohup /bin/sh -p -c \(Self.shellSingleQuoted(fallbackWatchdogBody)) </dev/null >/dev/null 2>&1 & fi"

        isAuthorizingCDM = true
        Task { [weak self] in
            let enabledWithoutPrompt = await Task.detached(priority: .userInitiated) {
                Self.setSleepDisabledWithoutPrompt(true)
            }.value
            guard let self else {
                try? FileManager.default.removeItem(at: lockURL)
                return
            }

            if enabledWithoutPrompt {
                self.isAuthorizingCDM = false
                guard self.closedDisplayModeEnabled else {
                    try? FileManager.default.removeItem(at: lockURL)
                    self.disableClosedDisplayMode()
                    return
                }
                self.cdmLockFileURL = lockURL
                self.startUserCrashWatchdog(lockURL: lockURL)
                self.isSystemSleepDisabledExternally = false
                if !self.isEnabled {
                    self.isEnabled = true
                }
                return
            }

            let result = await Self.runPrivilegedShell(command)
            self.isAuthorizingCDM = false

            switch result {
            case .success:
                guard self.closedDisplayModeEnabled else {
                    try? FileManager.default.removeItem(at: lockURL)
                    self.disableClosedDisplayMode()
                    return
                }
                self.cdmLockFileURL = lockURL
                self.startUserCrashWatchdog(lockURL: lockURL)
                self.isSystemSleepDisabledExternally = false
                let sleepDisabled = await Task.detached(priority: .utility) {
                    Self.readPMSetSleepDisabled()
                }.value
                if self.closedDisplayModeEnabled && !sleepDisabled {
                    self.lastError = "Closed-Display Mode could not verify pmset SleepDisabled."
                }
                if self.closedDisplayModeEnabled && !self.isEnabled {
                    self.isEnabled = true
                }
            case .cancelled:
                try? FileManager.default.removeItem(at: lockURL)
                self.revertCDM()
            case .failure(let message):
                try? FileManager.default.removeItem(at: lockURL)
                self.lastError = message
                self.revertCDM()
            }
        }
    }

    private func disableClosedDisplayMode(synchronous: Bool = false) {
        if let lockURL = cdmLockFileURL {
            try? FileManager.default.removeItem(at: lockURL)
            cdmLockFileURL = nil
        }
        verifySleepTask?.cancel()
        verifySleepTask = nil

        if synchronous {
            if Self.restoreSleepWithoutPrompt() {
                cdmWatchdogProcess?.terminate()
                cdmWatchdogProcess = nil
                Self.cleanupStaleLockFiles()
                isSystemSleepDisabledExternally = false
                lastError = nil
            }
            return
        }

        verifySleepTask = Task { [weak self] in
            let restored = await Task.detached(priority: .userInitiated) {
                Self.restoreSleepWithoutPrompt()
            }.value
            guard !Task.isCancelled, let self, !self.closedDisplayModeEnabled else { return }

            if restored {
                self.cdmWatchdogProcess?.terminate()
                self.cdmWatchdogProcess = nil
                Self.cleanupStaleLockFiles()
                self.isSystemSleepDisabledExternally = false
                self.lastError = nil
                return
            }

            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, !self.closedDisplayModeEnabled else { return }

            let stillDisabled = await Task.detached(priority: .utility) {
                Self.readPMSetSleepDisabled()
            }.value
            guard !Task.isCancelled, !self.closedDisplayModeEnabled else { return }

            self.isSystemSleepDisabledExternally = stillDisabled
            if stillDisabled {
                self.lastError = "System sleep is still disabled. Click Restore Normal Sleep to re-enable it."
            } else {
                self.cdmWatchdogProcess?.terminate()
                self.cdmWatchdogProcess = nil
                Self.cleanupStaleLockFiles()
                self.lastError = nil
            }
        }
    }

    private func startUserCrashWatchdog(lockURL: URL) {
        cdmWatchdogProcess?.terminate()
        cdmWatchdogProcess = nil

        guard let lockDir = Self.lockDirectoryURL() else { return }
        let monitorsPID = ProcessInfo.processInfo.processIdentifier
        let escapedLock = Self.shellSingleQuoted(lockURL.path)
        let escapedDir = Self.shellSingleQuoted(lockDir.path)
        let script = """
        trap '' HUP
        while [ -f \(escapedLock) ] && /bin/kill -0 \(monitorsPID) 2>/dev/null; do /bin/sleep 1; done
        if ! /bin/kill -0 \(monitorsPID) 2>/dev/null || [ -z "$(/bin/ls \(escapedDir)/cdm-*.lock 2>/dev/null)" ]; then
            /usr/bin/sudo -n /usr/bin/pmset -a disablesleep 0 >/dev/null 2>&1
        fi
        /bin/rm -f \(escapedLock)
        """

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            cdmWatchdogProcess = process
        } catch {
            cdmWatchdogProcess = nil
        }
    }

    private func revertCDM() {
        isRevertingCDM = true
        closedDisplayModeEnabled = false
        isRevertingCDM = false
    }

    private func createLockFile() -> URL? {
        let fm = FileManager.default
        guard let dir = Self.lockDirectoryURL() else {
            return nil
        }
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent("cdm-\(UUID().uuidString).lock")
            guard fm.createFile(atPath: url.path, contents: Data("1".utf8)) else {
                return nil
            }
            return url
        } catch {
            return nil
        }
    }

    nonisolated private static func lockDirectoryURL() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Monitors", isDirectory: true)
    }

    nonisolated private static func cleanupStaleLockFiles() {
        let fm = FileManager.default
        guard let dir = lockDirectoryURL(),
              let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return
        }
        for url in items where url.lastPathComponent.hasPrefix("cdm-") && url.pathExtension == "lock" {
            try? fm.removeItem(at: url)
        }
    }

    // MARK: - IOKit Assertions & App Nap

    private func acquireAssertion() {
        guard !hasAssertion else { return }

        var id: IOPMAssertionID = 0
        let status = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "Monitors keeping display and system awake" as CFString,
            &id
        )
        if status == kIOReturnSuccess {
            assertionID = id
            hasAssertion = true
        } else {
            lastError = "Failed to acquire power assertion (IOReturn \(status))."
        }
    }

    private func releaseAssertion() {
        guard hasAssertion else { return }
        IOPMAssertionRelease(assertionID)
        assertionID = 0
        hasAssertion = false
    }

    private func beginAppNapPrevention() {
        guard activityToken == nil else { return }
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "Keep Awake session active"
        )
    }

    private func endAppNapPrevention() {
        if let token = activityToken {
            ProcessInfo.processInfo.endActivity(token)
            activityToken = nil
        }
    }

    // MARK: - Helpers

    static func formatDuration(_ totalSeconds: Int) -> String {
        let clamped = max(0, totalSeconds)
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let seconds = clamped % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    private static func isProcessAlive(_ pid: Int32) -> Bool {
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    private static func fetchUserCLIProcesses(excluding seen: Set<Int32>, selfPID: Int32) -> [MonitoredProcess] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-u", String(getuid()), "-o", "pid=,comm="]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard let output = String(data: data, encoding: .utf8) else { return [] }

            var results: [MonitoredProcess] = []
            var localSeen = seen
            for line in output.split(separator: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard let spaceIdx = trimmed.firstIndex(where: { $0.isWhitespace }) else { continue }
                let pidStr = String(trimmed[..<spaceIdx])
                let commPath = String(trimmed[spaceIdx...]).trimmingCharacters(in: .whitespaces)
                guard let pid = Int32(pidStr), pid > 0, pid != selfPID, !localSeen.contains(pid) else { continue }

                // Skip internal macOS XPC/system helpers under /System/ or /usr/libexec/
                if commPath.hasPrefix("/System/") || commPath.hasPrefix("/usr/libexec/") || commPath.hasPrefix("/usr/sbin/") {
                    continue
                }
                let name = URL(fileURLWithPath: commPath).lastPathComponent
                guard !name.isEmpty, name != "ps", name != "zsh", name != "bash", name != "sh" else { continue }
                localSeen.insert(pid)
                results.append(MonitoredProcess(pid: pid, name: name, isApp: false))
            }
            return results
        } catch {
            return []
        }
    }

    nonisolated private static func installSudoersCommand() -> String {
        let path = shellSingleQuoted(sudoersPath)
        let tmp = shellSingleQuoted(sudoersTempPath)
        let rule = shellSingleQuoted(sudoersRule)
        return "if [ -d /private/etc/sudoers.d ] && ! /usr/bin/grep -qxF \(rule) \(path) 2>/dev/null; then /usr/bin/printf '%s\\n' \(rule) > \(tmp) && /bin/chmod 0440 \(tmp) && /usr/sbin/chown root:wheel \(tmp) && /usr/sbin/visudo -cf \(tmp) >/dev/null 2>&1 && /bin/mv -f \(tmp) \(path) || /bin/rm -f \(tmp); fi"
    }

    nonisolated private static func restoreSleepWithoutPrompt() -> Bool {
        setSleepDisabledWithoutPrompt(false)
    }

    nonisolated private static func setSleepDisabledWithoutPrompt(_ disabled: Bool) -> Bool {
        let value = disabled ? "1" : "0"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        process.arguments = ["-n", "/usr/bin/pmset", "-a", "disablesleep", value]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0 && readPMSetSleepDisabled() == disabled
        } catch {
            return false
        }
    }

    nonisolated private static func readPMSetSleepDisabled() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard let output = String(data: data, encoding: .utf8) else { return false }
            for line in output.split(separator: "\n") {
                let parts = line.split(whereSeparator: \.isWhitespace)
                if parts.count >= 2 && parts[0] == "SleepDisabled" && parts[1] == "1" {
                    return true
                }
            }
        } catch {}
        return false
    }

    private enum PrivilegedResult: Sendable {
        case success
        case cancelled
        case failure(String)
    }

    nonisolated private static func runPrivilegedShell(_ command: String) async -> PrivilegedResult {
        await Task.detached(priority: .userInitiated) {
            let escapedForAppleScript = command
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            let source = "do shell script \"\(escapedForAppleScript)\" with administrator privileges"

            guard let script = NSAppleScript(source: source) else {
                return .failure("Failed to initialize authorization script.")
            }
            var errorDict: NSDictionary?
            script.executeAndReturnError(&errorDict)
            if let errorDict {
                let code = errorDict[NSAppleScript.errorNumber] as? Int ?? 0
                if code == -128 {
                    return .cancelled
                }
                let msg = errorDict[NSAppleScript.errorMessage] as? String ?? "Authorization failed (\(code))."
                return .failure(msg)
            }
            return .success
        }.value
    }

    nonisolated private static func shellSingleQuoted(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
