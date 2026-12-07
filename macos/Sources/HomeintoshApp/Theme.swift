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

    private var tint: Color {
        Color(hue: recipe.hue / 360, saturation: 0.62, brightness: 0.84)
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .fill(LinearGradient(
                    colors: [tint.opacity(0.96), tint.opacity(0.66)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
            Text(recipe.initials)
                .font(.system(size: size * 0.34, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.96))
                .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
            if let icon = recipe.icon, let url = URL(string: icon) {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image
                            .resizable()
                            .scaledToFit()
                            .padding(size * 0.10)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: size * 0.25, style: .continuous))
                            .clipShape(RoundedRectangle(cornerRadius: size * 0.25, style: .continuous))
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .overlay {
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .strokeBorder(.white.opacity(0.35), lineWidth: 1)
        }
        .shadow(color: tint.opacity(0.20), radius: 8, y: 4)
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
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(.thinMaterial, in: Capsule())
    }
}

struct VariantChip: View {
    let variant: String
    var body: some View {
        Text(variant == "git" ? "Fuente" : "Binario")
            .font(.caption.weight(.medium))
            .foregroundStyle(variant == "git" ? Color.orange : Color.blue)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background((variant == "git" ? Color.orange : Color.blue).opacity(0.10), in: Capsule())
    }
}

struct Panel<Content: View>: View {
    var padding: CGFloat = 18
    @ViewBuilder var content: Content

    var body: some View {
        GroupBox {
            content.padding(.vertical, padding * 0.15)
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(.white.opacity(0.35), lineWidth: 1)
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
            Image(systemName: "sparkles.rectangle.stack")
                .font(.system(size: 32, weight: .regular))
                .foregroundStyle(.tint)
                .frame(width: 64, height: 64)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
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
        .padding(.vertical, 64)
    }
}

struct HomeintoshMark: View {
    var size: CGFloat = 44

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)
                .fill(LinearGradient(
                    colors: [Color.accentColor, Color.accentColor.opacity(0.72), Color.cyan.opacity(0.72)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
            Image(systemName: "shippingbox.fill")
                .font(.system(size: size * 0.43, weight: .medium))
                .foregroundStyle(.white)
                .symbolRenderingMode(.hierarchical)
        }
        .frame(width: size, height: size)
        .overlay {
            RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)
                .strokeBorder(.white.opacity(0.38), lineWidth: 1)
        }
        .shadow(color: Color.accentColor.opacity(0.20), radius: 8, y: 4)
        .accessibilityLabel("Homeintosh")
    }
}
