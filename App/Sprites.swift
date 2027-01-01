import SwiftUI

/// Pictures of Pokémon. None come with the app: each is downloaded from PokeAPI's public collection the first time it's on screen, then kept on the phone.
@MainActor final class Sprites {
    static let shared = Sprites()
    nonisolated static let base = "https://raw.githubusercontent.com/PokeAPI/sprites/98a4cf94388cbe17071e060640be8a217a1c7a93/sprites/pokemon/versions/generation-v/black-white/"
    private let memory = NSCache<NSString, UIImage>()
    private let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Sprites", isDirectory: true)
    private let session: URLSession = { let c = URLSessionConfiguration.default; c.httpMaximumConnectionsPerHost = 6; c.timeoutIntervalForRequest = 20; c.urlCache = nil; return URLSession(configuration: c) }()
    /// If the site says no or there's no connection, leave it alone for a bit.
    private var restUntil = Date.distantPast

    func get(_ n: Int, shiny: Bool = false) async -> UIImage? {
        guard (1...649).contains(n) else { return nil }
        let name = (shiny ? "shiny/" : "") + "\(n).png", key = name as NSString, file = dir.appendingPathComponent(name.replacingOccurrences(of: "/", with: "-"))
        if let i = memory.object(forKey: key) { return i }
        if Demo.on { let i = Self.disc(n); memory.setObject(i, forKey: key); return i }
        if let d = try? Data(contentsOf: file), let i = UIImage(data: d) { memory.setObject(i, forKey: key); return i }
        guard Date() > restUntil, let u = URL(string: Self.base + name) else { return nil }
        do {
            let (d, r) = try await session.data(from: u)
            guard (r as? HTTPURLResponse)?.statusCode == 200, d.count < 1 << 18, let i = UIImage(data: d) else { restUntil = Date().addingTimeInterval(60); return nil }
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); try? d.write(to: file, options: .atomic)
            memory.setObject(i, forKey: key); return i
        } catch { if !Task.isCancelled { restUntil = Date().addingTimeInterval(20) }; return nil }
    }
    /// The demo never downloads any, so its screenshots don't have any in.
    private static func disc(_ n: Int) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 96, height: 96)).image { c in UIColor(hue: CGFloat(n * 37 % 100) / 100, saturation: 0.6, brightness: 0.75, alpha: 1).setFill(); c.cgContext.fillEllipse(in: CGRect(x: 16, y: 16, width: 64, height: 64)) }
    }
}

struct Picture: View {
    let species: Int
    var shiny = false
    @State private var image: UIImage?
    var body: some View {
        ZStack { Color.clear; if let image { Image(uiImage: image).interpolation(.none).resizable().scaledToFit() } }
            .accessibilityHidden(true)
            .task(id: shiny ? -species : species) { image = nil; image = await Sprites.shared.get(species, shiny: shiny) }
    }
}
