import SwiftUI

extension Color {
    static let paper = adaptive(light: 0xF7F5EF, dark: 0x141A18)
    static let card = adaptive(light: 0xFFFFFF, dark: 0x202825)
    static let ink = adaptive(light: 0x1D1F1C, dark: 0xF3F1EA)
    static let tomato = adaptive(light: 0xC2421F, dark: 0xFF8A65)
    static let live = adaptive(light: 0x1C7A3B, dark: 0x8FE3A5)

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
}

/// Album cover, shown whole and without anything on top, as Spotify requires.
struct Cover: View {
    var data: Data?
    var size: CGFloat

    var body: some View {
        Group {
            if let data, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                ZStack {
                    Rectangle().fill(.gray.opacity(0.25))
                    Image(systemName: "music.note").font(.system(size: size * 0.4)).foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: size > 80 ? 8 : 4))
        .accessibilityHidden(true)
    }
}
