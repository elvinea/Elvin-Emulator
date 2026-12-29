import EmuCore
import SwiftUI

/// Downloads one game from a link you paste: your own cloud storage, a website of yours, or a page offering free homebrew.
struct WebGame {
    enum Problem: LocalizedError, Equatable {
        case notALink, page, nothing, refused, http(Int), offline, archive, emptyZip, notAGame, tooBig, full, have(String), stopped
        var errorDescription: String? {
            switch self {
            case .notALink: return "That doesn't look like a link. It should start with https://"
            case .page: return "That link opens a web page, not a game file. Open it in your browser and copy the link of the download button. If that doesn't work, download it there and use Add from Files."
            case .nothing: return "There's nothing at that link. It may have been moved or run out."
            case .refused: return "That site wouldn't let the app download it. Download it in your browser, then use Add from Files."
            case .http(let c): return "The site answered with error \(c). Try again shortly."
            case .offline: return "The download didn't finish. Check the link and your connection."
            case .archive: return "That's a .7z or .rar file, which the app can't open. It needs a .zip or the game file itself."
            case .emptyZip: return "There's no .gba, .gb, .gbc or .nds game in that zip, or the zip is damaged."
            case .notAGame: return "The file at that link isn't a Game Boy or DS game."
            case .tooBig: return "That file is bigger than any DS game, so it wasn't downloaded."
            case .full: return "There isn't enough free space on this iPhone."
            case .have(let n): return "You already have a game called \(n). Remove it first if you want to download it again. Your save will stay."
            case .stopped: return nil
            }
        }
    }
    static let limit: Int64 = 600 << 20
    var session: URLSession = .shared

    /// Turns what you'd naturally copy from Dropbox, Google Drive or GitHub into a link to the file itself.
    static func link(_ text: String) -> URL? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.range(of: "^[a-z][a-z0-9+.-]*://", options: [.regularExpression, .caseInsensitive]) == nil { t = "https://" + t }
        if t.lowercased().hasPrefix("http://") { t = "https://" + t.dropFirst(7) }
        guard !t.contains(where: \.isNewline), var c = URLComponents(string: t), c.scheme?.lowercased() == "https", let host = c.host?.lowercased(), host.contains(".") else { return nil }
        let parts = c.path.split(separator: "/").map(String.init)
        var q = c.queryItems ?? []
        if host == "dropbox.com" || host == "www.dropbox.com" {
            q.removeAll { $0.name == "dl" || $0.name == "raw" }
            c.queryItems = q + [URLQueryItem(name: "dl", value: "1")]
        } else if host == "drive.google.com" {
            let id = parts.count > 2 && parts[0] == "file" && parts[1] == "d" ? parts[2] : q.first { $0.name == "id" }?.value
            guard let id else { return c.url }
            var d = URLComponents(string: "https://drive.usercontent.google.com/download")!
            d.queryItems = [URLQueryItem(name: "id", value: id), URLQueryItem(name: "export", value: "download"), URLQueryItem(name: "confirm", value: "t")]
                + q.filter { $0.name == "resourcekey" }
            return d.url
        } else if host == "github.com" || host == "www.github.com", parts.count > 4, parts[2] == "blob" {
            c.host = "github.com"
            c.path = "/" + (parts[0...1] + ["raw"] + parts[3...]).joined(separator: "/")
        }
        return c.url
    }

    /// A safe file name with the right ending, whatever the site called it.
    static func name(_ suggested: String?, kind: Int, zip: Bool) -> String {
        var n = ((suggested ?? "") as NSString).lastPathComponent.components(separatedBy: CharacterSet(charactersIn: "/\\:").union(.controlCharacters)).joined(separator: "_")
        while n.hasPrefix(".") || n.hasPrefix(" ") { n.removeFirst() }
        let good: [String] = zip ? ["zip"] : kind == 3 ? ["nds"] : kind == 1 ? ["gb", "gbc"] : ["gba"]
        let ext = (n as NSString).pathExtension.lowercased()
        if good.contains(ext) { n = String(n.dropLast(ext.count + 1)) } else if ext.range(of: "^[a-z][a-z0-9]{0,4}$", options: .regularExpression) != nil { n = (n as NSString).deletingPathExtension }
        n = String(n.prefix(100)).trimmingCharacters(in: .whitespaces)
        return (n.isEmpty || n == "Unknown" ? "Downloaded game" : n) + "." + (good.contains(ext) ? ext : good[0])
    }

    /// Downloads to a file, checks it really is a game, and puts it with your others. Returns its file name.
    func add(_ text: String, progress: @escaping (Double) -> Void = { _ in }) async throws -> String {
        let (tmp, suggested) = try await download(text, progress)
        defer { try? FileManager.default.removeItem(at: tmp) }
        return try await Task.detached { try WebGame.keep(tmp, suggested: suggested) }.value
    }
    /// A small file, such as a save.
    func fetch(_ text: String) async throws -> (Data, String) {
        let (tmp, name) = try await download(text, { _ in })
        defer { try? FileManager.default.removeItem(at: tmp) }
        return (try Data(contentsOf: tmp), name ?? "")
    }
    private func download(_ text: String, _ progress: @escaping (Double) -> Void) async throws -> (URL, String?) {
        guard let u = WebGame.link(text) else { throw Problem.notALink }
        var r = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        r.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) GameShelf", forHTTPHeaderField: "User-Agent")
        let watch = Watcher(progress)
        let tmp: URL, resp: URLResponse
        do { (tmp, resp) = try await session.download(for: r, delegate: watch) } catch let e as URLError {
            if watch.tooBig { throw Problem.tooBig }
            if e.code == .cancelled { throw Problem.stopped }
            throw [.cannotWriteToFile, .cannotCreateFile].contains(e.code) ? Problem.full : Problem.offline
        } catch is CancellationError { throw Problem.stopped }
        var good = false
        defer { if !good { try? FileManager.default.removeItem(at: tmp) } }
        switch (resp as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: break
        case 404, 410: throw Problem.nothing
        case 401, 403, 429: throw Problem.refused
        case let c: throw Problem.http(c)
        }
        good = true
        return (tmp, resp.suggestedFilename)
    }

    static func keep(_ tmp: URL, suggested: String?) throws -> String {
        let h = try FileHandle(forReadingFrom: tmp)
        let start = [UInt8]((try? h.read(upToCount: 1024)) ?? Data())
        try? h.close()
        var head = [UInt8](repeating: 0, count: 512)
        let kind = Int(emu_identify(tmp.path, &head)), zip = start.starts(with: [0x50, 0x4B, 3, 4])
        if kind == 0 {
            if zip { throw Problem.emptyZip }
            if start.starts(with: [0x37, 0x7A, 0xBC, 0xAF]) || start.starts(with: Array("Rar!".utf8)) { throw Problem.archive }
            let t = String(decoding: start, as: UTF8.self).lowercased()
            throw t.contains("<html") || t.contains("<!doctype") || t.contains("<head") ? Problem.page : Problem.notAGame
        }
        let n = name(suggested, kind: kind, zip: zip), to = Folders.games.appendingPathComponent(n)
        if FileManager.default.fileExists(atPath: to.path) { throw Problem.have(Game(file: n).title) }
        do { try Library.put(copyOf: tmp, at: to) } catch { throw Problem.full }
        return n
    }

    private final class Watcher: NSObject, URLSessionTaskDelegate {
        private let tell: (Double) -> Void
        private var seen: NSKeyValueObservation?
        private(set) var tooBig = false
        init(_ t: @escaping (Double) -> Void) { tell = t }
        func urlSession(_ s: URLSession, didCreateTask t: URLSessionTask) {
            seen = t.progress.observe(\.fractionCompleted) { [weak self, weak t] p, _ in
                if let t, max(t.countOfBytesExpectedToReceive, t.countOfBytesReceived) > WebGame.limit { self?.tooBig = true; t.cancel() }
                self?.tell(p.fractionCompleted)
            }
        }
    }
}

struct WebGameView: View {
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var fraction = 0.0
    @State private var job: Task<Void, Never>?
    @State private var problem: String?
    @State private var added: String?

    var body: some View {
        NavigationStack {
            Form {
                if let problem { Section { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red) } }
                if let added { Section { Label("\(added) is in your games.", systemImage: "checkmark.circle").foregroundStyle(.green) } }
                Section {
                    TextField("Link to the game file", text: $link).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL).accessibilityIdentifier("game-link").disabled(job != nil)
                    PasteButton(payloadType: String.self) { t in Task { @MainActor in if job == nil { link = (t.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines) } } }
                    if job == nil {
                        Button("Download") { start() }.disabled(link.trimmingCharacters(in: .whitespaces).isEmpty)
                    } else {
                        HStack(spacing: 12) {
                            if fraction > 0 { ProgressView(value: min(fraction, 1)); Text("\(Int(min(fraction, 1) * 100))%").monospacedDigit().foregroundStyle(.secondary) } else { ProgressView(); Text("Downloading…"); Spacer() }
                        }
                        Button("Stop", role: .destructive) { job?.cancel() }
                    }
                } footer: { Text("Works with links straight to a .zip, .gba, .gb, .gbc or .nds file, including share links from Dropbox, Google Drive and GitHub. Only download games you own or that are free to share.\n\nIf a site only downloads in your browser, do that, then use Add from Files.") }
            }
            .navigationTitle("Download from a link").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.disabled(job != nil) } }
            .interactiveDismissDisabled(job != nil)
        }
    }

    private func start() {
        problem = nil; added = nil; fraction = 0
        job = Task { @MainActor in
            UIApplication.shared.isIdleTimerDisabled = true   // a locked phone would cut a big download off
            do {
                let n = try await WebGame().add(link) { x in Task { @MainActor in fraction = x } }
                library.refresh(); added = Game(file: n).title; link = ""
            } catch { problem = (error as? WebGame.Problem) == .stopped ? nil : error.localizedDescription }
            UIApplication.shared.isIdleTimerDisabled = false
            job = nil
        }
    }
}
