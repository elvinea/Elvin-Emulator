import CryptoKit
import Foundation
import Security
import UIKit

/// Copies games from a GitHub repo you own. Read only: it never changes anything in the repo.
struct RepoFile: Identifiable, Hashable {
    let path: String, size: Int
    /// Git's fingerprint for a file in the repo. For a file attached to a Release, its id and upload time.
    let sha: String
    var asset: Int?
    var sha256: String?
    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
}

struct RepoListing { let files: [RepoFile]; let isPublic: Bool; let truncated: Bool }

enum RepoError: LocalizedError, Equatable {
    case noSpace(String), notSetUp, badToken, notFound(Bool), rateLimited, empty, damaged(String), http(Int), offline
    var errorDescription: String? {
        switch self {
        case .noSpace(let n): return "There isn't enough free space on this iPhone for \(n)."
        case .notSetUp: return "Add a repo first."
        case .badToken: return "GitHub didn't accept the access key. It may have expired, so make a new one and paste it in."
        case .notFound(let hasKey): return hasKey ? "This repo can't be found. It may have been deleted or renamed, or your access key doesn't cover it." : "This repo can't be found. It may be private or deleted. If it's private, add an access key below."
        case .rateLimited: return "GitHub is asking the app to slow down. Try again in a little while."
        case .empty: return "The repo is empty. Upload your games to it, then try again."
        case .damaged(let n): return "\(n) didn't arrive in one piece. Try again."
        case .http(let c): return "GitHub answered with error \(c). Try again shortly."
        case .offline: return "Couldn't reach GitHub. Check your connection."
        }
    }
}

/// A repo you've added in the app. None are built in.
struct SavedRepo: Codable, Identifiable, Hashable {
    let owner: String, name: String
    var id: String { (owner + "/" + name).lowercased() }

    /// Reads whatever you'd naturally paste: a link to the repo or any page in it, a clone address, or owner/name.
    init?(_ text: String) {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = t.range(of: #"^(https?://)?([^/@\s]*@)?(www\.)?github\.com/|^(ssh://)?git@github\.com[:/]"#, options: [.regularExpression, .caseInsensitive]) { t.removeSubrange(r) }
        else if t.contains("://") || t.contains("@") { return nil }
        t = String(t.prefix { $0 != "?" && $0 != "#" })
        let parts = t.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return nil }
        var n = parts[1]
        if n.lowercased().hasSuffix(".git") { n.removeLast(4) }
        guard parts[0].range(of: "^[A-Za-z0-9-]+$", options: .regularExpression) != nil,
              n.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil, n != ".", n != ".." else { return nil }
        owner = parts[0]; name = n
    }

    static func all() -> [SavedRepo] { (UserDefaults.standard.data(forKey: "repos")).flatMap { try? JSONDecoder().decode([SavedRepo].self, from: $0) } ?? [] }
    static func store(_ r: [SavedRepo]) { UserDefaults.standard.set(try? JSONEncoder().encode(r), forKey: "repos") }
}

struct GameRepo {
    let owner: String, name: String, token: String
    var session: URLSession = .shared
    static let maxSize = 100 * 1024 * 1024

    func list() async throws -> RepoListing {
        guard !owner.isEmpty, !name.isEmpty else { throw RepoError.notSetUp }
        struct Info: Decodable { let `private`: Bool; let default_branch: String }
        let info = try JSONDecoder().decode(Info.self, from: await get([]))
        do {
            let tree = try await get(["git", "trees", info.default_branch], query: "recursive=1")
            let (files, cut) = try GameRepo.parseTree(tree)
            let have = Set(files.map { $0.name.lowercased() })
            let big = try GameRepo.parseReleases(await get(["releases"], query: "per_page=100")).filter { !have.contains($0.name.lowercased()) }
            return RepoListing(files: (files + big).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }, isPublic: !info.private, truncated: cut)
        } catch RepoError.http(409) { throw RepoError.empty }
    }

    static func parseTree(_ d: Data) throws -> ([RepoFile], Bool) {
        struct Tree: Decodable { struct Item: Decodable { let path: String; let type: String; let sha: String; let size: Int? }; let tree: [Item]; let truncated: Bool? }
        let t = try JSONDecoder().decode(Tree.self, from: d)
        var seen = Set<String>()
        let files = t.tree.filter { $0.type == "blob" && Library.destination(for: $0.path) != nil && ($0.size ?? 0) <= maxSize }
            .map { RepoFile(path: $0.path, size: $0.size ?? 0, sha: $0.sha) }
            .filter { !$0.name.hasPrefix(".") && seen.insert($0.name.lowercased()).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return (files, t.truncated ?? false)
    }

    /// Files attached to Releases, which is where games over GitHub's 100 MB limit go.
    static func parseReleases(_ d: Data) throws -> [RepoFile] {
        struct Asset: Decodable { let id: Int; let name: String; let size: Int; let digest: String?; let updated_at: String?; let state: String? }
        struct Release: Decodable { let assets: [Asset] }
        var seen = Set<String>()
        return try JSONDecoder().decode([Release].self, from: d).flatMap(\.assets)
            .filter { ($0.state ?? "uploaded") == "uploaded" && Library.destination(for: $0.name) != nil && seen.insert($0.name.lowercased()).inserted }
            .map { RepoFile(path: $0.name, size: $0.size, sha: "release:\($0.id):\($0.updated_at ?? "")", asset: $0.id, sha256: $0.digest.flatMap { $0.hasPrefix("sha256:") ? String($0.dropFirst(7)) : nil }) }
    }

    /// Downloads straight to a file, however big, and checks every byte arrived. The caller moves or deletes the file.
    func download(_ f: RepoFile, progress: @escaping (Double) -> Void = { _ in }) async throws -> URL {
        let space = try? Folders.docs.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        if let space, space > 0, space < Int64(f.size) * 2 + 50_000_000 { throw RepoError.noSpace(f.name) }
        let r = request(f.asset.map { ["releases", "assets", "\($0)"] } ?? ["git", "blobs", f.sha], accept: f.asset == nil ? "application/vnd.github.raw+json" : "application/octet-stream", timeout: 120)
        let watch = Watcher(progress)
        let tmp: URL, resp: URLResponse
        do { (tmp, resp) = try await session.download(for: r, delegate: watch) } catch is URLError { throw RepoError.offline }
        do {
            try check(resp)
            guard try GameRepo.fingerprint(tmp, f) else { throw RepoError.damaged(f.name) }
        } catch { try? FileManager.default.removeItem(at: tmp); throw error }
        return tmp
    }

    private static func fingerprint(_ u: URL, _ f: RepoFile) throws -> Bool {
        let h = try FileHandle(forReadingFrom: u)
        defer { try? h.close() }
        let size = try h.seekToEnd()
        try h.seek(toOffset: 0)
        guard size == UInt64(f.size) || f.asset == nil else { return false }
        var git = Insecure.SHA1(), sha = SHA256()
        git.update(data: Data("blob \(size)\0".utf8))
        while case let d? = try h.read(upToCount: 1 << 20), !d.isEmpty { f.asset == nil ? git.update(data: d) : sha.update(data: d) }
        func hex<D: Sequence>(_ d: D) -> String where D.Element == UInt8 { d.map { String(format: "%02x", $0) }.joined() }
        return f.asset == nil ? hex(git.finalize()) == f.sha : f.sha256 == nil || f.sha256 == hex(sha.finalize())
    }

    private final class Watcher: NSObject, URLSessionTaskDelegate {
        private let tell: (Double) -> Void
        private var seen: NSKeyValueObservation?
        init(_ t: @escaping (Double) -> Void) { tell = t }
        func urlSession(_ s: URLSession, didCreateTask t: URLSessionTask) { seen = t.progress.observe(\.fractionCompleted) { [tell] p, _ in tell(p.fractionCompleted) } }
        /// GitHub hands big files over to a storage server. The access key must not go with them.
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest) async -> URLRequest? {
            var n = newRequest
            if n.url?.host != task.originalRequest?.url?.host { n.setValue(nil, forHTTPHeaderField: "Authorization") }
            return n.url?.scheme == "https" ? n : nil
        }
    }

    /// The same fingerprint git uses, so a cut-off or altered download is always caught.
    static func blobSHA(_ d: Data) -> String {
        var h = Insecure.SHA1()
        h.update(data: Data("blob \(d.count)\0".utf8))
        h.update(data: d)
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func request(_ parts: [String], query: String? = nil, accept: String, timeout: Double) -> URLRequest {
        var url = URL(string: "https://api.github.com/repos")!
        for p in [owner, name] + parts { url.appendPathComponent(p) }
        if let query, var c = URLComponents(url: url, resolvingAgainstBaseURL: false) { c.query = query; url = c.url ?? url }
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        r.setValue(accept, forHTTPHeaderField: "Accept")
        r.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        if !token.isEmpty { r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        return r
    }
    private func get(_ parts: [String], query: String? = nil) async throws -> Data {
        let d: Data, resp: URLResponse
        do { (d, resp) = try await session.data(for: request(parts, query: query, accept: "application/vnd.github+json", timeout: 30)) } catch is URLError { throw RepoError.offline }
        try check(resp)
        return d
    }
    private func check(_ resp: URLResponse) throws {
        let http = resp as? HTTPURLResponse
        switch http?.statusCode ?? 0 {
        case 200: return
        case 401: throw RepoError.badToken
        case 404: throw RepoError.notFound(!token.isEmpty)
        case 429: throw RepoError.rateLimited
        case 403: throw http?.value(forHTTPHeaderField: "x-ratelimit-remaining") == "0" ? RepoError.rateLimited : RepoError.notFound(!token.isEmpty)
        case let c: throw RepoError.http(c)
        }
    }
}

/// Access keys live in the iPhone's Keychain, one per repo, never in the app's files.
enum KeyStore {
    private static func q(_ repo: String) -> [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "elvin-emulator", kSecAttrAccount as String: repo] }
    static func read(_ repo: String) -> String {
        var out: CFTypeRef?
        let ask = q(repo).merging([kSecReturnData as String: true]) { $1 }
        guard SecItemCopyMatching(ask as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return "" }
        return String(decoding: d, as: UTF8.self)
    }
    @discardableResult static func write(_ s: String, for repo: String) -> Bool {
        SecItemDelete(q(repo) as CFDictionary)
        if s.isEmpty { return true }
        let add = q(repo).merging([kSecValueData as String: Data(s.utf8), kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 }
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}

/// Which version of each repo file is already on the phone.
@MainActor
final class RepoSync: ObservableObject {
    enum Status { case new, changed, here }
    @Published var listing: RepoListing?
    @Published var busy = false
    @Published var error: String?
    @Published private(set) var copying: String?
    @Published private(set) var fraction = 0.0
    @Published private var have: [String: String] = UserDefaults.standard.dictionary(forKey: "repoCopied") as? [String: String] ?? [:]

    func status(_ f: RepoFile) -> Status {
        guard let to = Library.destination(for: f.name), FileManager.default.fileExists(atPath: to.path) else { return .new }
        // Your save and cheats on the phone always win over the repo's.
        return !Game.isGame(f.name) || have[f.name] == nil || have[f.name] == f.sha ? .here : .changed
    }
    var waiting: [RepoFile] { listing?.files.filter { status($0) != .here } ?? [] }

    func check(_ repo: GameRepo) async {
        guard !busy else { return }
        busy = true; error = nil
        do { listing = try await repo.list() } catch { listing = nil; self.error = error.localizedDescription }
        busy = false
    }

    func copy(_ files: [RepoFile], from repo: GameRepo, into library: Library) async {
        guard !busy else { return }
        busy = true; error = nil
        UIApplication.shared.isIdleTimerDisabled = true   // a locked phone would cut a big download off
        defer { UIApplication.shared.isIdleTimerDisabled = false }
        for f in files {
            copying = f.name
            do {
                fraction = 0
                let tmp = try await repo.download(f) { x in Task { @MainActor [weak self] in self?.fraction = x } }
                defer { try? FileManager.default.removeItem(at: tmp) }
                guard let to = Library.destination(for: f.name) else { continue }
                try await Task.detached { try Library.put(copyOf: tmp, at: to) }.value
                have[f.name] = f.sha
                UserDefaults.standard.set(have, forKey: "repoCopied")
                library.refresh()
            } catch { self.error = error.localizedDescription; break }
        }
        copying = nil; busy = false
    }
}
