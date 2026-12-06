import UIKit

/// Opens the system share sheet for a file from the server, so it can be opened in another app
/// or saved to Files.
@MainActor
enum LocalCodeFileShare {
    static func share(_ body: ProjectFileViewerBody, name: String) {
        let data: Data
        switch body {
        case let .text(document): data = Data(document.text.utf8)
        case let .image(bytes, _): data = bytes
        default: return
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("LocalCodeShare", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = name.replacingOccurrences(of: "/", with: "_")
        let url = dir.appendingPathComponent(safe.isEmpty ? "file" : safe)
        do { try data.write(to: url, options: .atomic) } catch { return }
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        guard var top = scene?.keyWindow?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = top.view
            pop.sourceRect = CGRect(x: top.view.bounds.maxX - 40, y: 60, width: 1, height: 1)
        }
        top.present(sheet, animated: true)
    }
}
