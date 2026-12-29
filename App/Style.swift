import SwiftUI

/// The purple shelf look: colours, lettering and cartridges.
enum Look {
    static let ink = Color(hex: 0x14131F), lime = Color(hex: 0xD7FF5E), soft = Color(hex: 0xD9D5EA), warm = Color(hex: 0xFF9D5C), gold = Color(hex: 0xFFD35C)
    static func wall(_ ds: Bool) -> Color { Color(hex: ds ? 0x0B6674 : 0x5636C9) }
    static func plank(_ ds: Bool) -> Color { Color(hex: ds ? 0x0F8293 : 0x7A5CEC) }
    static func under(_ ds: Bool) -> Color { Color(hex: ds ? 0x084A55 : 0x3A2299) }
    static func font(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font { .custom(weight == .bold ? "ChakraPetch-Bold" : weight == .medium ? "ChakraPetch-Medium" : "ChakraPetch-SemiBold", size: size) }
    private static let bodies = [0xFF9D5C, 0x8FE08A, 0xFFD35C, 0x8FD8FF, 0xD5D0E6, 0xFF8FB8, 0xC3B2FF, 0x8DF0C4]
    private static let signs = ["flame.fill", "leaf.fill", "star.fill", "drop.fill", "moon.fill", "bolt.fill", "heart.fill", "crown.fill"]
    /// The same number for the same name every time, so a cartridge keeps its colour.
    private static func pick(_ g: Game) -> Int { g.title.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF } }
    static func body(_ g: Game) -> Color { Color(hex: bodies[pick(g) % bodies.count]) }
    static func sign(_ g: Game) -> String { signs[pick(g) / 8 % signs.count] }
}

extension Color {
    init(hex: Int) { self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
}

/// A game on the shelf: a cartridge with its name and the last thing you saw in it.
struct Cartridge: View {
    let game: Game, system: String, version: Int
    var tall: CGFloat = 164
    @State private var picture: UIImage?
    private var ds: Bool { system == "NDS" }
    var body: some View {
        let body = Look.body(game)
        ZStack(alignment: .topLeading) {
            Look.ink
            if let picture {
                // As an overlay, so a wide picture can't stretch the cartridge
                Color.clear.overlay { Image(uiImage: picture).resizable().interpolation(.none).aspectRatio(contentMode: .fill).opacity(0.9) }.clipped()
                LinearGradient(colors: [Look.ink, Look.ink.opacity(0.85), Look.ink.opacity(0)], startPoint: .top, endPoint: .center)
            } else {
                Image(systemName: Look.sign(game)).font(.system(size: 62)).foregroundStyle(body)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(6)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(game.title).font(Look.font(18)).foregroundStyle(.white).lineLimit(3).minimumScaleFactor(0.7).multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Text(system == "NDS" ? "DS" : system).font(Look.font(13)).foregroundStyle(Look.ink).padding(.horizontal, 7).padding(.vertical, 1).background(.white, in: RoundedRectangle(cornerRadius: 6))
            }
            .padding(10)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .padding(EdgeInsets(top: 20, leading: 12, bottom: 14, trailing: 12))
        .frame(height: tall).frame(maxWidth: .infinity)
        .background { CaseBack(colour: body, ds: ds) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore).accessibilityLabel(game.title).accessibilityAddTraits(.isButton)
        .task(id: version) { picture = StateSlot.auto(game).image }
    }
}

/// The plastic of a cartridge. DS cards have one cut corner.
struct CaseBack: View {
    let colour: Color, ds: Bool
    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: ds ? 10 : 18, topTrailingRadius: ds ? 28 : 18)
        colour
            .overlay(alignment: .top) { Color.white.opacity(0.3).frame(height: 3) }
            .overlay(alignment: .bottom) { Color.black.opacity(0.18).frame(height: 8) }
            .overlay(alignment: .top) { Capsule().fill(.black.opacity(0.3)).frame(width: 64, height: 5).padding(.top, 8) }
            .clipShape(shape)
    }
}

/// The big round play button.
struct PlayButton: View {
    var size: CGFloat = 76
    let go: () -> Void
    var body: some View {
        Button(action: go) {
            Image(systemName: "play.fill").font(.system(size: size * 0.42)).foregroundStyle(Look.ink).offset(x: size * 0.03)
                .frame(width: size, height: size).background(Look.lime, in: Circle())
        }
        .buttonStyle(.plain).accessibilityLabel("Play")
    }
}

struct RoundButton: View {
    let symbol: String, name: String
    var fill = Color.black.opacity(0.3), ink = Color.white
    var body: some View { Image(systemName: symbol).font(.system(size: 19, weight: .bold)).foregroundStyle(ink).frame(width: 46, height: 46).background(fill, in: Circle()).contentShape(Circle()).accessibilityLabel(name) }
}

struct SlabStyle: ButtonStyle {
    var fill = Look.ink, ink = Color.white
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(Look.font(17)).foregroundStyle(ink).frame(maxWidth: .infinity, minHeight: 52).padding(.horizontal, 8)
            .background(fill, in: RoundedRectangle(cornerRadius: 14)).opacity(c.isPressed ? 0.7 : 1)
    }
}
