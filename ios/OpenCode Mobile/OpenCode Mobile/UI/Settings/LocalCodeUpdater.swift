import Foundation
import Observation
import SwiftUI

/// Looks up the newest Local Code IPA on GitHub Releases and hands it to a sideloading app.
/// An unsigned app cannot replace itself, so "Update" opens SideStore, AltStore or TrollStore
/// with the IPA link, or downloads the IPA in Safari.
@MainActor
@Observable
final class LocalCodeUpdater {
    static let shared = LocalCodeUpdater()

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(version: String, ipa: URL)
        case failed
    }

    private(set) var state: State = .idle

    private static let latestReleaseURL = URL(
        string: "https://api.github.com/repos/jontehettesheimer5-collab/32e4-mobile-opencode/releases/latest"
    )!

    var installedVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    var availableUpdate: (version: String, ipa: URL)? {
        if case let .available(version, ipa) = state { return (version, ipa) }
        return nil
    }

    func check() async {
        if state == .checking { return }
        state = .checking
        do {
            var request = URLRequest(url: Self.latestReleaseURL, timeoutInterval: 15)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                state = .failed
                return
            }
            let release = try JSONDecoder().decode(LocalCodeRelease.self, from: data)
            let latest = release.tagName.hasPrefix("v") ? String(release.tagName.dropFirst()) : release.tagName
            guard let ipa = release.assets.first(where: { $0.name.hasSuffix(".ipa") })?.downloadURL else {
                state = .failed
                return
            }
            state = Self.isVersion(latest, newerThan: installedVersion)
                ? .available(version: latest, ipa: ipa)
                : .upToDate
        } catch is CancellationError {
            state = .idle
        } catch let error as URLError where error.code == .cancelled {
            state = .idle
        } catch {
            state = .failed
        }
    }

    nonisolated static func isVersion(_ candidate: String, newerThan installed: String) -> Bool {
        let a = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let b = installed.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0 ..< max(a.count, b.count) {
            let left = index < a.count ? a[index] : 0
            let right = index < b.count ? b[index] : 0
            if left != right { return left > right }
        }
        return false
    }
}

/// Apps that can install an IPA from a link.
enum LocalCodeInstaller: CaseIterable, Identifiable {
    case sideStore
    case altStore
    case trollStore
    case download

    var id: Self { self }

    var title: String {
        switch self {
        case .sideStore: "SideStore"
        case .altStore: "AltStore"
        case .trollStore: "TrollStore"
        case .download: "Download IPA"
        }
    }

    func url(for ipa: URL) -> URL? {
        let scheme: String
        switch self {
        case .sideStore: scheme = "sidestore"
        case .altStore: scheme = "altstore"
        case .trollStore: scheme = "apple-magnifier"
        case .download: return ipa
        }
        var components = URLComponents()
        components.scheme = scheme
        components.host = "install"
        components.queryItems = [URLQueryItem(name: "url", value: ipa.absoluteString)]
        return components.url
    }
}

nonisolated private struct LocalCodeRelease: Decodable {
    let tagName: String
    let assets: [Asset]

    nonisolated struct Asset: Decodable {
        let name: String
        let downloadURL: URL

        enum CodingKeys: String, CodingKey {
            case name
            case downloadURL = "browser_download_url"
        }
    }

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case assets
    }
}

extension View {
    /// Asks for the installer app when `isPresented` is set and an update is known.
    func localCodeInstallerChoice(isPresented: Binding<Bool>, updater: LocalCodeUpdater) -> some View {
        modifier(LocalCodeInstallerChoice(isPresented: isPresented, updater: updater))
    }

    /// Checks once per launch and offers the update when a newer version is out.
    func localCodeUpdatePrompt() -> some View {
        modifier(LocalCodeUpdatePrompt())
    }
}

private struct LocalCodeInstallerChoice: ViewModifier {
    @Binding var isPresented: Bool
    let updater: LocalCodeUpdater
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content.confirmationDialog(
            Text(verbatim: "Update to Local Code \(updater.availableUpdate?.version ?? "")"),
            isPresented: $isPresented,
            titleVisibility: .visible
        ) {
            if let update = updater.availableUpdate {
                ForEach(LocalCodeInstaller.allCases) { installer in
                    Button {
                        guard let url = installer.url(for: update.ipa) else { return }
                        // Without the installer app on the phone, fall back to downloading the IPA.
                        openURL(url) { accepted in
                            if !accepted { openURL(update.ipa) }
                        }
                    } label: {
                        Text(verbatim: installer.title)
                    }
                }
            }
            Button(role: .cancel) {} label: { Text(verbatim: "Later") }
        } message: {
            Text(verbatim: "Pick the app you install Local Code with. Your chats stay on your server.")
        }
    }
}

private struct LocalCodeUpdatePrompt: ViewModifier {
    @State private var updater = LocalCodeUpdater.shared
    @State private var showChoice = false
    @State private var checked = false

    func body(content: Content) -> some View {
        content
            .task {
                guard !checked else { return }
                checked = true
                await updater.check()
                if updater.availableUpdate != nil { showChoice = true }
            }
            .localCodeInstallerChoice(isPresented: $showChoice, updater: updater)
    }
}
