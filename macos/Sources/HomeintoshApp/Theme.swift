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

    static let mono = Font.system(size: 11, weight: .medium, design: .monospaced)
    static let monoSmall = Font.system(size: 9.5, weight: .medium, design: .monospaced)
    static let monoLarge = Font.system(size: 20, weight: .regular, design: .monospaced)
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
            RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(hue: recipe.hue / 360, saturation: 0.5, brightness: 0.32),
                            Hint.panel2,
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
                .strokeBorder(Hint.line, lineWidth: 1)
            Text(recipe.initials)
                .font(.system(size: size * 0.3, weight: .semibold, design: .monospaced))
                .foregroundStyle(Hint.cream)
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
    var tint: Color = Hint.muted2
    var body: some View {
        Text(text.uppercased())
            .font(Hint.monoSmall)
            .tracking(0.6)
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(tint.opacity(0.35), lineWidth: 1)
            )
    }
}

struct VariantChip: View {
    let variant: String
    var body: some View {
        Text(variant.uppercased())
            .font(Hint.monoSmall)
            .tracking(0.7)
            .foregroundStyle(variant == "git" ? Hint.amber : Hint.lime)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background((variant == "git" ? Hint.amber : Hint.lime).opacity(0.07))
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder((variant == "git" ? Hint.amber : Hint.lime).opacity(0.25), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

struct Panel<Content: View>: View {
    var padding: CGFloat = 18
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Hint.panel)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Hint.line, lineWidth: 1)
            )
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 13)
            .frame(height: 30)
            .background(Hint.lime.opacity(configuration.isPressed ? 0.8 : 1))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct GhostButtonStyle: ButtonStyle {
    var danger = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(danger ? Hint.red : Hint.text)
            .padding(.horizontal, 13)
            .frame(height: 30)
            .background(configuration.isPressed ? Hint.panel2 : Color.clear)
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(danger ? Hint.red.opacity(0.35) : Hint.line, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct SectionTitle: View {
    let eyebrow: String
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(eyebrow.uppercased())
                .font(Hint.monoSmall)
                .tracking(1.8)
                .foregroundStyle(Hint.limeDim)
            Text(title)
                .font(.system(size: 26, weight: .semibold))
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
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.06))
                Capsule()
                    .fill(failed ? Hint.red : Hint.lime)
                    .frame(width: max(2, geometry.size.width * min(max(value, 0), 1)))
            }
        }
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
            Text(title)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Hint.text)
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(Hint.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(PrimaryButtonStyle())
                    .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 54)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Hint.lineStrong, style: StrokeStyle(lineWidth: 1, dash: [6, 5]))
        )
    }
}
