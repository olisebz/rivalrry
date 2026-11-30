import SwiftUI
import UIKit

/// Round avatar: photo, or initials in the player's color on a muted background (design.md §2.4, §2.5).
struct AvatarView: View {
    let name: String
    let colorHex: String
    var photo: Data? = nil
    var size: CGFloat = 40

    init(player: Player, size: CGFloat = 40) {
        self.init(name: player.name, colorHex: player.colorHex, photo: player.photo, size: size)
    }

    init(name: String, colorHex: String, photo: Data? = nil, size: CGFloat = 40) {
        self.name = name
        self.colorHex = colorHex
        self.photo = photo
        self.size = size
    }

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        // Dark mode: lighter initials, so dark colors (blue, purple) stay readable on the dark circle.
        let color = Color(hex: colorHex, whiteMix: colorScheme == .dark ? 0.35 : 0)
        Group {
            if let photo, let image = UIImage(data: photo) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Text(Player.initials(for: name))
                    .font(size >= 64 ? .system(size: 22, weight: .semibold) : .headline)
                    .foregroundStyle(color)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(color.opacity(0.15))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

extension Color {
    /// Color from a hex string like "15803D" or "#15803D", optionally mixed with white (0...1).
    init(hex: String, whiteMix: Double = 0) {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let value = UInt64(digits, radix: 16) ?? 0x6E6E73
        let channel = { (shift: UInt64) in
            let base = Double((value >> shift) & 0xFF) / 255
            return base + (1 - base) * whiteMix
        }
        self.init(.sRGB, red: channel(16), green: channel(8), blue: channel(0))
    }
}
