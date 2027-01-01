import AppKit
import Foundation
import UserNotifications

struct GitHubRelease: Decodable, Equatable {
    let tag_name: String
    let name: String?
    let html_url: String
    let body: String?
    let assets: [Asset]

    struct Asset: Decodable, Equatable {
        let name: String
        let browser_download_url: String
    }

    var cleanVersion: String {
        tag_name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^[vV]", with: "", options: .regularExpression)
    }

    var dmgURL: URL? {
        if let dmg = assets.first(where: { $0.name.lowercased().hasSuffix(".dmg") }) {
            return URL(string: dmg.browser_download_url)
        }
        return URL(string: html_url)
    }

    var pageURL: URL? {
        URL(string: html_url)
    }
}

@MainActor
final class UpdateChecker: ObservableObject {
    enum Status: Equatable {
        case idle
        case checking
        case upToDate
        case updateAvailable(GitHubRelease)
        case error(String)
    }

    static let repo = "RshiaRahmani/Mimiky"
    private let checkInterval: TimeInterval = 6 * 60 * 60 // 6 hours
    private var timer: Timer?
    private var lastNotifiedTag: String?

    @Published var status: Status = .idle

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
    }

    var availableRelease: GitHubRelease? {
        if case .updateAvailable(let rel) = status { return rel }
        return nil
    }

    func startAutomaticChecks() {
        requestNotificationPermission()
        // Initial delayed check so launch stays instant
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self] in
            self?.checkForUpdates(manual: false)
        }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: checkInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkForUpdates(manual: false)
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func checkForUpdates(manual: Bool = true) {
        if case .checking = status { return }
        if manual {
            status = .checking
        }

        guard let url = URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest") else {
            if manual { status = .error("Invalid release URL") }
            return
        }

        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Mimiky/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 10

        Task {
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    if manual { status = .error("Invalid response") }
                    return
                }
                if http.statusCode == 404 {
                    if manual {
                        status = .upToDate
                        resetStatusAfterDelay()
                    }
                    return
                }
                guard http.statusCode == 200 else {
                    if manual { status = .error("HTTP \(http.statusCode)") }
                    return
                }

                let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
                if Self.isNewer(release.cleanVersion, than: currentVersion) {
                    status = .updateAvailable(release)
                    notifyIfNeeded(release)
                } else {
                    if manual {
                        status = .upToDate
                        resetStatusAfterDelay()
                    }
                }
            } catch {
                if manual {
                    status = .error("Update check failed")
                    resetStatusAfterDelay()
                }
            }
        }
    }

    func openRelease(_ release: GitHubRelease) {
        if let url = release.dmgURL ?? release.pageURL {
            NSWorkspace.shared.open(url)
        }
    }

    private func resetStatusAfterDelay() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            guard let self else { return }
            switch self.status {
            case .upToDate, .error:
                self.status = .idle
            default:
                break
            }
        }
    }

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func notifyIfNeeded(_ release: GitHubRelease) {
        guard lastNotifiedTag != release.tag_name else { return }
        lastNotifiedTag = release.tag_name

        let content = UNMutableNotificationContent()
        content.title = "Mimiky \(release.tag_name) available"
        content.body = "A new version of Mimiky is ready to download (current: v\(currentVersion))."
        content.sound = .default

        let req = UNNotificationRequest(
            identifier: "mimiky-update-\(release.tag_name)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req)
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let b = current.split(separator: ".").map { Int($0) ?? 0 }
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv { return av > bv }
        }
        return false
    }
}
