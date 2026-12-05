import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Colours, spacing and type used by every screen. Each colour has a light and a dark value.
enum Theme {
    static let accent = Color.adaptive(light: 0x0B6E4F, dark: 0x34C489)
    static let accentSoft = Color.adaptive(light: 0xE3F4EC, dark: 0x16352A)
    static let background = Color.adaptive(light: 0xF3F5F4, dark: 0x0E1110)
    static let card = Color.adaptive(light: 0xFFFFFF, dark: 0x1A1E1C)
    static let positive = Color.adaptive(light: 0x0B8A5A, dark: 0x3DD68C)
    static let negative = Color.adaptive(light: 0xC2410C, dark: 0xFF8A5B)
    static let warning = Color.adaptive(light: 0xB45309, dark: 0xF5B451)
    static let secondaryText = Color.adaptive(light: 0x5F6B66, dark: 0x9AA6A0)

    /// The deep green gradient behind the headline card.
    static let heroGradient = LinearGradient(
        colors: [Color.adaptive(light: 0x0B6E4F, dark: 0x0E5A42), Color.adaptive(light: 0x14946A, dark: 0x137A57)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let cornerRadius: CGFloat = 18
    static let spacing: CGFloat = 16
}

extension Color {
    /// A colour that switches between two hex values with the system appearance.
    static func adaptive(light: UInt32, dark: UInt32) -> Color {
        #if canImport(UIKit)
        return Color(uiColor: UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
        #elseif canImport(AppKit)
        return Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        })
        #else
        return Color(hex: light)
        #endif
    }

    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

#if canImport(UIKit)
private extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}
#elseif canImport(AppKit)
private extension NSColor {
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}
#endif

// MARK: - Reusable pieces

/// A white rounded card with a soft shadow.
struct CardModifier: ViewModifier {
    var padding: CGFloat = Theme.spacing

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
            .shadow(color: .black.opacity(0.05), radius: 8, x: 0, y: 3)
    }
}

extension View {
    func card(padding: CGFloat = Theme.spacing) -> some View {
        modifier(CardModifier(padding: padding))
    }

    /// The soft grey page background used behind cards.
    func screenBackground() -> some View {
        background(Theme.background.ignoresSafeArea())
    }

    /// Inline navigation titles on iPhone; no-op on Mac.
    func inlineTitle() -> some View {
        #if os(iOS)
        return navigationBarTitleDisplayMode(.inline)
        #else
        return self
        #endif
    }

    /// Lets a drag on the form hide the keyboard (iPhone).
    func dismissKeyboardOnScroll() -> some View {
        #if os(iOS)
        return scrollDismissesKeyboard(.interactively)
        #else
        return self
        #endif
    }

    /// Adds a "Done" button above the keyboard, since the number pad has no return key (iPhone).
    func keyboardDoneButton() -> some View {
        #if os(iOS)
        return toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    UIApplication.shared.sendAction(
                        #selector(UIResponder.resignFirstResponder),
                        to: nil,
                        from: nil,
                        for: nil
                    )
                }
                .fontWeight(.semibold)
            }
        }
        #else
        return self
        #endif
    }

    /// Number pad on iPhone; no-op on Mac.
    func amountKeyboard() -> some View {
        #if os(iOS)
        return keyboardType(.decimalPad)
        #else
        return self
        #endif
    }
}

/// A rupee amount in a rounded, bold face.
struct AmountText: View {
    let amount: Decimal
    var size: CGFloat = 17
    var weight: Font.Weight = .semibold
    var color: Color = .primary

    var body: some View {
        Text(RupeeFormatter.string(from: amount))
            .font(.system(size: size, weight: weight, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(color)
    }
}

/// A coloured circle with a person's initials.
struct Avatar: View {
    let name: String
    var size: CGFloat = 36

    var body: some View {
        Circle()
            .fill(color.opacity(0.18))
            .overlay(
                Text(initials)
                    .font(.system(size: size * 0.38, weight: .bold, design: .rounded))
                    .foregroundStyle(color)
            )
            .frame(width: size, height: size)
    }

    private var initials: String {
        let parts = name.split(separator: " ").prefix(2)
        let letters = parts.compactMap { $0.first }.map { String($0) }.joined()
        return letters.isEmpty ? "?" : letters.uppercased()
    }

    private var color: Color {
        let palette: [Color] = [Theme.accent, .blue, .purple, .orange, .pink, .teal, .indigo]
        let index = name.unicodeScalars.reduce(0) { $0 + Int($1.value) } % palette.count
        return palette[index]
    }
}

/// A rounded square with an SF Symbol, used at the start of list rows.
struct IconBadge: View {
    let systemName: String
    var tint: Color = Theme.accent
    var size: CGFloat = 38

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
            .fill(tint.opacity(0.14))
            .overlay(
                Image(systemName: systemName)
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(tint)
            )
            .frame(width: size, height: size)
    }
}

/// A thin rounded progress bar that turns orange near the limit and red over it.
struct BudgetBar: View {
    let fraction: Double
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule()
                    .fill(tint)
                    .frame(width: proxy.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: height)
        .accessibilityLabel("\(Int((fraction * 100).rounded())) percent used")
    }

    private var tint: Color {
        if fraction > 1 { return Theme.negative }
        if fraction >= 0.8 { return Theme.warning }
        return Theme.accent
    }
}

/// A friendly placeholder for an empty list.
struct EmptyStateView: View {
    let systemImage: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(Theme.accent)
            Text(title).font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 20)
    }
}

/// A section heading above a group of cards.
struct SectionHeader: View {
    let title: String
    var action: (label: String, perform: () -> Void)?

    var body: some View {
        HStack {
            Text(title)
                .font(.title3.weight(.bold))
            Spacer()
            if let action {
                Button(action.label, action: action.perform)
                    .font(.subheadline.weight(.semibold))
                    .tint(Theme.accent)
            }
        }
        .padding(.top, 6)
    }
}

/// Relative dates such as "Today", "Yesterday" or "3 Dec".
enum DayFormatter {
    static func string(from date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_PK")
        formatter.setLocalizedDateFormatFromTemplate(
            calendar.isDate(date, equalTo: now, toGranularity: .year) ? "d MMM" : "d MMM yyyy"
        )
        return formatter.string(from: date)
    }
}
