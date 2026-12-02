import SwiftUI

enum StudyTheme {
    static let background = Color("StudyBackground")
    static let surface = Color("StudySurface")
    static let border = Color("StudyBorder")
    static let accent = Color("StudyAccent")
    static let soft = Color("StudySoft")
    static let forest = Color(red: 0.07, green: 0.18, blue: 0.15)
    static let moss = Color(red: 0.15, green: 0.33, blue: 0.25)
    static let lime = Color(red: 0.84, green: 0.94, blue: 0.63)
    static let margin: CGFloat = 20

    static let hero = LinearGradient(colors: [forest, moss], startPoint: .topLeading, endPoint: .bottomTrailing)
}

struct StudyCard: ViewModifier {
    var padding: CGFloat = StudyTheme.margin

    func body(content: Content) -> some View {
        content.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(StudyTheme.surface, in: .rect(cornerRadius: 22))
            .overlay {
                RoundedRectangle(cornerRadius: 22).strokeBorder(StudyTheme.border, lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
}

struct StudyButton: ButtonStyle {
    enum Kind { case primary, secondary, bright }
    var kind = Kind.primary
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.bold())
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .frame(minHeight: 46)
            .foregroundStyle(foreground)
            .background(background, in: .rect(cornerRadius: 14))
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.48)
    }

    private var foreground: Color {
        switch kind {
        case .primary: .white
        case .secondary: StudyTheme.accent
        case .bright: StudyTheme.forest
        }
    }

    private var background: Color {
        switch kind {
        case .primary: StudyTheme.moss
        case .secondary: StudyTheme.soft
        case .bright: StudyTheme.lime
        }
    }
}

struct StudySymbol: View {
    let name: String

    var body: some View {
        Image(systemName: name)
            .font(.body.bold())
            .foregroundStyle(StudyTheme.accent)
            .frame(width: 46, height: 46)
            .background(StudyTheme.soft, in: .rect(cornerRadius: 13))
            .accessibilityHidden(true)
    }
}

struct StudyHero<Content: View>: View {
    let title: String
    let subtitle: String
    let icon: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(StudyTheme.lime)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(.largeTitle, design: .serif).bold())
                .foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.83))
            content
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            StudyTheme.hero.overlay(alignment: .topTrailing) {
                HeroLines()
                    .stroke(StudyTheme.lime.opacity(0.16), lineWidth: 1)
                    .frame(width: 158, height: 130)
                    .accessibilityHidden(true)
            }
        }
        .clipShape(.rect(cornerRadius: 25))
    }
}

struct HeroLines: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for offset in stride(from: 0.0, through: 75.0, by: 15) {
            let start = CGPoint(x: rect.maxX, y: rect.minY + offset)
            let end = CGPoint(x: rect.minX + offset * 0.45, y: rect.minY)
            path.move(to: start)
            path.addQuadCurve(to: end, control: CGPoint(x: end.x + 35, y: start.y + 82))
        }
        return path
    }
}

extension View {
    func studyInput(focused: Bool) -> some View {
        textFieldStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(minHeight: 46)
            .modifier(StudyInputSurface(focused: focused))
    }

    func studyEditor(_ placeholder: String, empty: Bool, focused: Bool, minHeight: CGFloat) -> some View {
        scrollContentBackground(.hidden)
            .frame(minHeight: minHeight)
            .overlay(alignment: .topLeading) {
                if empty {
                    Text(placeholder)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .padding(8)
            .modifier(StudyInputSurface(focused: focused))
    }

    func studyKeyboard(visible: Bool, dismiss: @escaping () -> Void) -> some View {
        scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if visible {
                    HStack {
                        Spacer()
                        Button("Xong", systemImage: "keyboard.chevron.compact.down", action: dismiss)
                            .font(.subheadline.bold())
                            .foregroundStyle(StudyTheme.accent)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                            .buttonStyle(.plain)
                            .accessibilityLabel("Đóng bàn phím")
                    }
                    .padding(.horizontal, StudyTheme.margin)
                    .background(.regularMaterial)
                    .overlay(alignment: .top) { Divider() }
                }
            }
    }
}

private struct StudyInputSurface: ViewModifier {
    let focused: Bool

    func body(content: Content) -> some View {
        content
            .background(StudyTheme.surface, in: .rect(cornerRadius: 13))
            .overlay {
                RoundedRectangle(cornerRadius: 13)
                    .strokeBorder(focused ? StudyTheme.accent : StudyTheme.border, lineWidth: focused ? 1.5 : 1)
                    .allowsHitTesting(false)
            }
    }
}
