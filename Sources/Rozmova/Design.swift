import AppKit
import CoreText
import SwiftUI

/// Design tokens: one dark look for every window of the app.
enum DS {
    static let background = Color(hex: 0x0E0F11)
    static let sidebar = Color(hex: 0x0B0C0E)
    static let card = Color(hex: 0x15171A)
    static let active = Color(hex: 0x1C1F23)
    static let border = Color(hex: 0x1F2226)
    static let borderStrong = Color(hex: 0x2A2E33)
    static let text = Color(hex: 0xECEEF0)
    static let secondary = Color(hex: 0x9AA1A9)
    static let tertiary = Color(hex: 0x8B929A)
    static let accent = Color(hex: 0xA78BFA)
    static let accentLight = Color(hex: 0xD9CCFF)
    static let accentDeep = Color(hex: 0x7C5CF0)
    static let accentSoft = Color(hex: 0x1C1730)
    static let onAccent = Color(hex: 0x140C2B)
    /// Green is only for states: within the norm, connected, saved.
    static let ok = Color(hex: 0x3ECF8E)
    static let warning = Color(hex: 0xF2B84A)
    static let record = Color(hex: 0xFF5D5D)

    static let me = Color(hex: 0x5AA9FF)
    static let unknownVoice = Color(hex: 0x8B929A)

    // MARK: Fonts

    /// Headings and big numbers: Geologica when it is bundled, Onest otherwise.
    static func title(_ size: CGFloat) -> Font {
        hasGeologica
            ? .custom("Geologica-Thin_SemiBold", fixedSize: size)
            : .custom("Onest-Regular_SemiBold", fixedSize: size)
    }

    static func font(_ size: CGFloat = 14, _ weight: Font.Weight = .regular) -> Font {
        let name: String
        switch weight {
        case .medium: name = "Onest-Regular_Medium"
        case .semibold: name = "Onest-Regular_SemiBold"
        case .bold, .heavy, .black: name = "Onest-Regular_Bold"
        default: name = "Onest-Regular"
        }
        return .custom(name, fixedSize: max(size, 12))
    }

    /// Only for time, durations and small captions.
    static func mono(_ size: CGFloat = 12, medium: Bool = false) -> Font {
        .custom(medium ? "JetBrainsMonoRoman-Medium" : "JetBrainsMono-Regular", fixedSize: max(size, 12))
    }

    private static var hasGeologica = false
    private static var registered = false

    /// Registers the bundled fonts once. The screenshot tool passes the repository folder.
    static func registerFonts(from folder: URL? = Bundle.main.resourceURL?.appendingPathComponent("Fonts")) {
        guard !registered, let folder else { return }
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "ttf" }
        guard !files.isEmpty else { return }
        registered = true
        for file in files {
            CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
        }
        hasGeologica = files.contains { $0.lastPathComponent.hasPrefix("Geologica") }
    }

    // MARK: People

    private static let palette: [Color] = [0xF29A4A, 0xEF6F8F, 0x3ECFC0, 0xF4B6C2, 0xE8D25A, 0x8FD46A, 0xD88BD8, 0xC9A27A]
        .map { Color(hex: $0) }
    private static let slotsKey = "personColorSlots"

    /// True for a voice that has no name yet.
    static func isUnnamed(_ name: String) -> Bool {
        name.isEmpty || name.hasPrefix(Transcriber.them) || name.hasPrefix(Labels.speaker(Transcriber.them))
    }

    /// One colour per person, the same on every screen. A name gets the next free colour the
    /// first time it is drawn and keeps it.
    static func color(forPerson name: String) -> Color {
        if name == Transcriber.me || name == Labels.speaker(Transcriber.me) { return me }
        if isUnnamed(name) { return unknownVoice }
        var slots = UserDefaults.standard.dictionary(forKey: slotsKey) as? [String: Int] ?? [:]
        if let slot = slots[name] { return palette[slot % palette.count] }
        let slot = slots.count
        slots[name] = slot
        UserDefaults.standard.set(slots, forKey: slotsKey)
        return palette[slot % palette.count]
    }

    /// Hands out colours oldest call first, so adding new calls never repaints old people.
    static func assignColors(to calls: [CallRecord]) {
        for call in calls.reversed() {
            for speaker in call.speakers { _ = color(forPerson: call.name(of: speaker)) }
        }
    }

    static func appColor(_ app: String) -> Color {
        switch app {
        case "Zoom", "Webex": return Color(hex: 0x4C8DFF)
        case "FaceTime", "WhatsApp": return Color(hex: 0x34C759)
        case "Chrome", "Safari", "Arc", "Firefox", "Edge", "Brave", "Opera": return Color(hex: 0x2FC6B4)
        case "Telegram", "Skype": return Color(hex: 0x3CC1EF)
        case "Slack": return Color(hex: 0xB48CF2)
        case "Teams", "Viber", "Discord": return Color(hex: 0x8C8CF5)
        default: return secondary
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
}

extension CallRecord {
    func color(of speaker: String) -> Color { DS.color(forPerson: name(of: speaker)) }
}

/// Buttons at least 44 points high: filled accent for the main action, a bordered card otherwise.
struct DSButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, danger }
    var kind: Kind = .secondary
    var height: CGFloat = 44
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(DS.font(13, kind == .primary ? .semibold : .medium))
            .foregroundStyle(kind == .primary ? DS.onAccent : kind == .danger ? DS.record : DS.text)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(minHeight: height)
            .background(RoundedRectangle(cornerRadius: 12).fill(kind == .primary ? DS.accent : DS.card))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .strokeBorder(kind == .primary ? Color.clear : DS.borderStrong))
            .contentShape(Rectangle())
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }
}

extension ButtonStyle where Self == DSButtonStyle {
    static var dsPrimary: DSButtonStyle { DSButtonStyle(kind: .primary) }
    static var ds: DSButtonStyle { DSButtonStyle() }
}

extension View {
    /// The card surface: one step above the background, with a hairline border.
    func card(radius: CGFloat = 16, fill: Color = DS.card, border: Color = DS.border) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(border))
    }

    /// Fonts, colours and the dark appearance for a whole window or sheet.
    func dsWindow() -> some View {
        font(DS.font())
            .foregroundStyle(DS.text)
            .tint(DS.accent)
            .environment(\.colorScheme, .dark)
    }
}
