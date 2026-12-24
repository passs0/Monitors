import AppKit
import Foundation
import Observation

/// Checks GitHub Releases for newer versions of Monitors using native URLSession.
@MainActor
@Observable
final class UpdateService {
    private(set) var isChecking = false
    private(set) var statusMessage: String?

    private struct GitHubRelease: Decodable {
        let tag_name: String
        let html_url: String
    }

    var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    func checkForUpdates(presentIfUpToDate: Bool = false) async {
        guard !isChecking,
              let url = URL(string: "https://api.github.com/repos/passs0/monitors/releases/latest") else {
            return
        }

        isChecking = true
        statusMessage = nil
        defer { isChecking = false }

        do {
            var request = URLRequest(url: url, timeoutInterval: 10)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("Monitors", forHTTPHeaderField: "User-Agent")
            let (data, _) = try await URLSession.shared.data(for: request)
            let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
            let latest = release.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))

            if isNewerVersion(latest, than: currentVersion), let releaseURL = URL(string: release.html_url) {
                statusMessage = "Update available: v\(latest)"
                let alert = NSAlert()
                alert.messageText = "A new version of Monitors is available."
                alert.informativeText = "Monitors \(latest) is available — you have \(currentVersion)."
                alert.addButton(withTitle: "Download")
                alert.addButton(withTitle: "Later")
                NSApp.activate(ignoringOtherApps: true)
                if alert.runModal() == .alertFirstButtonReturn {
                    NSWorkspace.shared.open(releaseURL)
                }
            } else {
                statusMessage = "Up to date (v\(currentVersion))"
                if presentIfUpToDate {
                    let alert = NSAlert()
                    alert.messageText = "You’re up to date."
                    alert.informativeText = "Monitors \(currentVersion) is currently the newest version available."
                    alert.addButton(withTitle: "OK")
                    NSApp.activate(ignoringOtherApps: true)
                    alert.runModal()
                }
            }
        } catch {
            statusMessage = "Unable to check for updates"
            if presentIfUpToDate {
                let alert = NSAlert()
                alert.messageText = "Unable to Check for Updates"
                alert.informativeText = error.localizedDescription
                alert.alertStyle = .warning
                alert.addButton(withTitle: "OK")
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            }
        }
    }

    private func isNewerVersion(_ candidate: String, than current: String) -> Bool {
        let cParts = candidate.split(separator: ".").compactMap { Int($0) }
        let curParts = current.split(separator: ".").compactMap { Int($0) }
        let count = max(cParts.count, curParts.count)
        for i in 0..<count {
            let lhs = i < cParts.count ? cParts[i] : 0
            let rhs = i < curParts.count ? curParts[i] : 0
            if lhs != rhs { return lhs > rhs }
        }
        return false
    }
}
