import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Share sheet: a GitHub repo link starts a source build, any other web link is fetched (download + sign) by the server.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let model = ShareModel { [weak self] in self?.extensionContext?.completeRequest(returningItems: nil) }
        let host = UIHostingController(rootView: ShareView(model: model))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        Task { await model.start(items) }
    }
}

@MainActor
final class ShareModel: ObservableObject {
    @Published var text = "Wird gesendet …"
    @Published var busy = true
    let close: () -> Void
    init(close: @escaping () -> Void) { self.close = close }

    func start(_ items: [NSExtensionItem]) async {
        guard let url = await firstURL(items) else { return finish("Kein Link gefunden.") }
        let repo = Self.githubRepo(url)
        if repo == nil, Self.looksLikeSource(url) {
            do {
                let r = try await Server.addSources(url.absoluteString)
                finish(r.text, ok: r.ok)
            } catch { finish("Server nicht erreichbar. Ist Tailscale an?") }
            return
        }
        let path = repo == nil ? "/api/fetch" : "/api/build"
        let body = repo == nil ? ["url": url.absoluteString] : ["repo": repo!]
        do {
            let (code, data) = try await Server.postJSON(path, body)
            let err = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            if code == 409 { finish(err ?? "GitHub-Token fehlt am Server.") }
            else if let err { finish(err) }
            else if (200..<300).contains(code) { finish(repo == nil ? "Wird geladen" : "Wird gebaut", ok: true) }
            else { finish("Fehler \(code)") }
        } catch {
            finish("Server nicht erreichbar. Ist Tailscale an?")
        }
    }

    private func finish(_ t: String, ok: Bool = false) {
        text = t
        busy = false
        DispatchQueue.main.asyncAfter(deadline: .now() + (ok ? 1.2 : 3)) { self.close() }
    }

    private func firstURL(_ items: [NSExtensionItem]) async -> URL? {
        for p in items.flatMap({ $0.attachments ?? [] }) where p.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            if let u = try? await p.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL { return u }
        }
        return nil
    }

    /// AltStore source: path ends in .json, or the link mentions altstore / repo / source (never an .ipa).
    static func looksLikeSource(_ url: URL) -> Bool {
        let s = url.absoluteString.lowercased()
        if url.path.lowercased().hasSuffix(".ipa") { return false }
        return url.path.lowercased().hasSuffix(".json") || ["altstore", "repo", "source"].contains { s.contains($0) }
    }

    /// https://github.com/<owner>/<repo>[.git][/] -> canonical repo URL, otherwise nil.
    static func githubRepo(_ url: URL) -> String? {
        guard let host = url.host?.lowercased(), host == "github.com" || host == "www.github.com" else { return nil }
        var parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count == 2 else { return nil }
        if parts[1].hasSuffix(".git") { parts[1] = String(parts[1].dropLast(4)) }
        return parts[1].isEmpty ? nil : "https://github.com/\(parts[0])/\(parts[1])"
    }
}

struct ShareView: View {
    @ObservedObject var model: ShareModel
    var body: some View {
        VStack(spacing: 16) {
            if model.busy { ProgressView() }
            Text(model.text).font(.headline).multilineTextAlignment(.center)
            Button("Schließen") { model.close() }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial)
    }
}
