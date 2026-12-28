import CryptoKit
import Foundation
import Security

/// Copies games from a GitHub repo you own. Read only: it never changes anything in the repo.
struct RepoFile: Identifiable, Hashable {
    let path: String, size: Int, sha: String
    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
}

struct RepoListing { let files: [RepoFile]; let isPublic: Bool; let truncated: Bool }

enum RepoError: LocalizedError, Equatable {
    case notSetUp, badToken, notFound(Bool), rateLimited, empty, damaged(String), http(Int), offline
    var errorDescription: String? {
        switch self {
        case .notSetUp: return "Add your GitHub user name and repo name first."
        case .badToken: return "GitHub didn't accept the access key. It may have expired, so make a new one and paste it in."
        case .notFound(let hasKey): return hasKey ? "Repo not found. Check the name, and that your access key covers this repo." : "Repo not found. If it's private, add an access key below."
        case .rateLimited: return "GitHub is asking the app to slow down. Try again in a little while."
        case .empty: return "The repo is empty. Upload your games to it, then try again."
        case .damaged(let n): return "\(n) didn't arrive in one piece. Try again."
        case .http(let c): return "GitHub answered with error \(c). Try again shortly."
        case .offline: return "Couldn't reach GitHub. Check your connection."
        }
    }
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
            return RepoListing(files: files, isPublic: !info.private, truncated: cut)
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

    func download(_ f: RepoFile) async throws -> Data {
        let d = try await get(["git", "blobs", f.sha], raw: true)
        guard GameRepo.blobSHA(d) == f.sha else { throw RepoError.damaged(f.name) }
        return d
    }

    /// The same fingerprint git uses, so a cut-off or altered download is always caught.
    static func blobSHA(_ d: Data) -> String {
        var h = Insecure.SHA1()
        h.update(data: Data("blob \(d.count)\0".utf8))
        h.update(data: d)
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func get(_ parts: [String], query: String? = nil, raw: Bool = false) async throws -> Data {
        var url = URL(string: "https://api.github.com/repos")!
        for p in [owner, name] + parts { url.appendPathComponent(p) }
        if let query, var c = URLComponents(url: url, resolvingAgainstBaseURL: false) { c.query = query; url = c.url ?? url }
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: raw ? 180 : 30)
        r.setValue(raw ? "application/vnd.github.raw+json" : "application/vnd.github+json", forHTTPHeaderField: "Accept")
        r.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        if !token.isEmpty { r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        let d: Data, resp: URLResponse
        do { (d, resp) = try await session.data(for: r) } catch is URLError { throw RepoError.offline }
        let http = resp as? HTTPURLResponse
        switch http?.statusCode ?? 0 {
        case 200: return d
        case 401: throw RepoError.badToken
        case 404: throw RepoError.notFound(!token.isEmpty)
        case 429: throw RepoError.rateLimited
        case 403: throw http?.value(forHTTPHeaderField: "x-ratelimit-remaining") == "0" ? RepoError.rateLimited : RepoError.notFound(!token.isEmpty)
        case let c: throw RepoError.http(c)
        }
    }
}

/// The access key lives in the iPhone's Keychain, never in the app's files.
enum KeyStore {
    private static let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "elvin-emulator", kSecAttrAccount as String: "github"]
    static func read() -> String {
        var out: CFTypeRef?
        let ask = q.merging([kSecReturnData as String: true]) { $1 }
        guard SecItemCopyMatching(ask as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return "" }
        return String(decoding: d, as: UTF8.self)
    }
    @discardableResult static func write(_ s: String) -> Bool {
        SecItemDelete(q as CFDictionary)
        if s.isEmpty { return true }
        let add = q.merging([kSecValueData as String: Data(s.utf8), kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 }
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
        for f in files {
            copying = f.name
            do {
                let d = try await repo.download(f)
                guard let to = Library.destination(for: f.name) else { continue }
                try d.write(to: to, options: .atomic)
                have[f.name] = f.sha
                UserDefaults.standard.set(have, forKey: "repoCopied")
                library.refresh()
            } catch { self.error = error.localizedDescription; break }
        }
        copying = nil; busy = false
    }
}
