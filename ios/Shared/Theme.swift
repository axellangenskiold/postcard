import SwiftUI

/// Colours and type. Mirrors worker/public/card.css so the app, App Clip, GIF and web look the same (§4.6).
enum Theme {
    static let paper = Color(light: 0xF4EEE3, dark: 0x131A26)   // the desk; "night post" in dark mode
    static let ink = Color(light: 0x1E2838, dark: 0xECE6DA)
    static let muted = Color(light: 0x6E6A62, dark: 0x9A958B)
    static let red = Color(hex: 0xC0392B)                         // the one accent: post-box red
    static let blue = Color(hex: 0x2C4A7A)                        // airmail stripes only
    static let surface = Color(light: 0xFAF6EE, dark: 0x1D2535)  // grouped rows on the desk
    static let card = Color(hex: 0xFBF8F2)                        // cards are paper in any mode
    static let cardInk = Color(hex: 0x23324F)
    static let line = Color(hex: 0x23324F).opacity(0.16)
    static let postmark = Color(hex: 0x23324F).opacity(0.7)

    /// The note's handwriting, with a plain fallback for readability (Settings → "Plain handwriting").
    static func hand(_ size: CGFloat) -> Font {
        UserDefaults.standard.bool(forKey: "plainNotes") ? .system(size: size * 0.78) : .custom("Caveat-Medium", fixedSize: size)
    }

    /// Handwriting as Text. Caveat's strokes (the l, the k…) reach past their letter's box and SwiftUI clips
    /// text to that box, so the last letter gets a little room after it.
    static func hand(_ string: String, _ size: CGFloat) -> Text {
        var s = AttributedString(string)
        if !s.characters.isEmpty { s[s.index(beforeCharacter: s.endIndex)...].kern = size * 0.2 }
        return Text(s).font(hand(size))
    }

    /// The logo: "offpost" on an address line with a stamp stuck on, light and dark (brand/logo.svg → brand/render.sh).
    static func logo(height: CGFloat) -> some View {
        Image("Logo").resizable().scaledToFit().frame(height: height)
            .accessibilityLabel("Offpost").accessibilityAddTraits(.isHeader)
    }

    /// Small section titles in the card's own letterpress style ("POST CARD").
    static func label(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 12, weight: .semibold, design: .serif))
            .tracking(2.4)
            .foregroundStyle(muted)
    }

    static func serif(_ style: Font.TextStyle, weight: Font.Weight = .semibold) -> Font {
        .system(style, design: .serif, weight: weight)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    init(light: UInt32, dark: UInt32) {
        self.init(UIColor { UIColor(Color(hex: $0.userInterfaceStyle == .dark ? dark : light)) })
    }
}

/// The big red "Post" button with an airmail-striped edge (§4.2).
struct AirmailButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.white)
            .padding(.vertical, 15)
            .frame(maxWidth: .infinity)
            .background(Capsule().fill(Theme.red))
            .padding(3)
            .background(Capsule().fill(ImagePaint(image: Image(uiImage: Self.stripes), scale: 1)))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }

    private static let stripes: UIImage = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { ctx in
        let c = ctx.cgContext
        UIColor.white.setFill(); c.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        for (color, x) in [(UIColor(Theme.red), 0.0), (UIColor(Theme.blue), 10.0)] {
            color.setFill()
            for dx in [-20.0, 0, 20] {
                let p = UIBezierPath()
                p.move(to: CGPoint(x: x + dx, y: 20)); p.addLine(to: CGPoint(x: x + dx + 7, y: 20))
                p.addLine(to: CGPoint(x: x + dx + 27, y: 0)); p.addLine(to: CGPoint(x: x + dx + 20, y: 0)); p.fill()
            }
        }
    }
}
