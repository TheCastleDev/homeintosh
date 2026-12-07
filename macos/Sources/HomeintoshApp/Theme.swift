import SwiftUI
import AppKit

enum Hint {
    static let bg = Color(nsColor: .windowBackgroundColor)
    static let bgSoft = Color(nsColor: .underPageBackgroundColor)
    static let panel = Color(nsColor: .controlBackgroundColor)
    static let panel2 = Color(nsColor: .textBackgroundColor)
    static let line = Color(nsColor: .separatorColor)
    static let lineStrong = Color(nsColor: .gridColor)
    static let text = Color(nsColor: .labelColor)
    static let muted = Color(nsColor: .secondaryLabelColor)
    static let muted2 = Color(nsColor: .tertiaryLabelColor)
    static let cream = Color(nsColor: .labelColor)
    static let lime = Color.accentColor
    static let limeDim = Color.accentColor.opacity(0.78)
    static let amber = Color(nsColor: .systemOrange)
    static let red = Color(nsColor: .systemRed)

    static let mono = Font.system(size: 12)
    static let monoSmall = Font.system(size: 11)
    static let monoLarge = Font.system(size: 20, weight: .regular)
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        let red = Double((hex >> 16) & 0xFF) / 255
        let green = Double((hex >> 8) & 0xFF) / 255
        let blue = Double(hex & 0xFF) / 255
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
}

extension Recipe {
    var initials: String {
        let words = name
            .replacingOccurrences(of: "[^A-Za-z0-9 -]", with: " ", options: .regularExpression)
            .split(whereSeparator: { $0 == " " || $0 == "-" })
        guard let first = words.first else { return "?" }
        if words.count == 1 { return String(first.prefix(2)).uppercased() }
        return (String(first.prefix(1)) + String(words[1].prefix(1))).uppercased()
    }

    var hue: Double {
        var hash = 0
        for scalar in id.unicodeScalars {
            hash = (hash * 31 + Int(scalar.value)) % 360
        }
        return Double(hash)
    }

    var variants: [String] {
        var list: [String] = []
        if bin != nil { list.append("bin") }
        if git != nil { list.append("git") }
        return list
    }
}

struct HintIcon: View {
    let recipe: Recipe
    var size: CGFloat = 44

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                .fill(Color(nsColor: .quaternaryLabelColor))
            Image(systemName: "shippingbox")
                .font(.system(size: size * 0.38, weight: .regular))
                .foregroundStyle(.secondary)
            if let icon = recipe.icon, let url = URL(string: icon) {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image
                            .resizable()
                            .scaledToFit()
                            .padding(size * 0.12)
                            .background(Hint.panel2)
                            .clipShape(RoundedRectangle(cornerRadius: size * 0.25, style: .continuous))
                    }
                }
            }
        }
        .frame(width: size, height: size)
    }
}

struct StatusDot: View {
    var online: Bool
    var body: some View {
        Circle()
            .fill(online ? Hint.lime : Hint.muted2)
            .frame(width: 7, height: 7)
            .shadow(color: online ? Hint.lime.opacity(0.7) : .clear, radius: 4)
    }
}

struct TagChip: View {
    let text: String
    var body: some View {
        Text(text)
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color(nsColor: .quaternaryLabelColor), in: Capsule())
    }
}

struct VariantChip: View {
    let variant: String
    var body: some View {
        Text(variant == "git" ? "Fuente" : "Binario")
            .font(.caption)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color(nsColor: .quaternaryLabelColor), in: Capsule())
    }
}

struct Panel<Content: View>: View {
    var padding: CGFloat = 18
    @ViewBuilder var content: Content

    var body: some View {
        GroupBox {
            content.padding(.vertical, padding * 0.15)
        }
    }
}

struct SectionTitle: View {
    let eyebrow: String
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(eyebrow)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(title)
                .font(.title2.weight(.semibold))
                .foregroundStyle(Hint.text)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(Hint.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct ProgressLine: View {
    let value: Double
    var failed = false
    var height: CGFloat = 4

    var body: some View {
        ProgressView(value: value)
            .tint(failed ? .red : .accentColor)
            .progressViewStyle(.linear)
        .frame(height: height)
    }
}

struct EmptyState: View {
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "shippingbox")
                .font(.system(size: 28, weight: .regular))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
            Text(message)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 54)
    }
}
