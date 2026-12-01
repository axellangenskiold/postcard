import SwiftUI

struct CardContent: Codable, Hashable {
    var from: String
    var note: String
    var stamp: String
    var city: String?
    var date: Date
    var days: Int? = nil  // how long it lasts once posted; nil = a year
    var address: String? = nil  // up to three lines on the right of the back

    static let defaultAddress = "To a dear friend\nWherever you are\nPlanet Earth"
}

enum Stamps {
    static let free = ["airmail", "sun", "mountain", "city", "flower", "snow", "leaf", "heart"]
    static let paid = ["lighthouse", "balloon", "sailboat", "moon", "cactus", "palm"] // StampShop; prices in App Store Connect
    static let all = free + paid
    // ponytail: northern-hemisphere seasons; use the postmark's location if someone in Sydney complains.
    static func seasonal(_ date: Date = .now) -> String {
        switch Calendar.current.component(.month, from: date) {
        case 12, 1, 2: "snow"
        case 3...5: "flower"
        case 6...8: "sun"
        default: "leaf"
        }
    }
}

/// The postcard: a collage of photos on the front, note + stamp + postmark on the back.
/// Tap a photo to see them full screen; tap the paper (or the back) to turn it over (§4.5).
struct CardView: View {
    let content: CardContent
    let photos: [UIImage]
    @Binding var flipped: Bool
    var note: Binding<String>? = nil  // set while writing on the back
    var address: Binding<String>? = nil
    var tapToFlip = true
    var zoomable = true               // false in the Messages transcript, which can't present full screen
    @State private var viewing: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack {
                CardFront(photos: photos, width: w, onTap: zoomable && !flipped && !photos.isEmpty ? { viewing = $0 } : nil)
                    .modifier(FlipSide(angle: flipped ? 180 : 0, flat: reduceMotion, width: w))
                CardBack(content: content, note: note, address: address, width: w)
                    .modifier(FlipSide(angle: flipped ? 0 : -180, flat: reduceMotion, width: w))
            }
        }
        .aspectRatio(1.5, contentMode: .fit)
        .animation(reduceMotion ? .easeInOut(duration: 0.35) : .spring(response: 0.7, dampingFraction: 0.72), value: flipped)
        .contentShape(Rectangle())
        .onTapGesture { if tapToFlip, note == nil || !flipped { flipped.toggle() } } // while writing, taps on the back go to the pen
        .sensoryFeedback(.impact(weight: .light), trigger: flipped)
        .accessibilityElement(children: note == nil && flipped ? .ignore : .contain)
        .accessibilityLabel(flipped
            ? "Back of the postcard from \(content.from): \(content.note)"
            : "Postcard from \(content.from), \(photos.count) photo\(photos.count == 1 ? "" : "s")")
        .fullScreenCover(isPresented: Binding(get: { viewing != nil }, set: { if !$0 { viewing = nil } })) {
            PhotoPager(photos: photos, page: viewing ?? 0)
        }
    }
}

/// The photos full screen: swipe through them; close or drag down to go back to the card.
struct PhotoPager: View {
    let photos: [UIImage]
    @State var page: Int
    @State private var drag: CGFloat = 0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        TabView(selection: $page) {
            ForEach(photos.indices, id: \.self) { i in
                Image(uiImage: photos[i]).resizable().scaledToFit()
                    .tag(i)
                    .accessibilityLabel("Photo \(i + 1) of \(photos.count)")
            }
        }
        .tabViewStyle(.page(indexDisplayMode: photos.count > 1 ? .always : .never))
        .offset(y: drag)
        .simultaneousGesture(DragGesture(minimumDistance: 20)
            .onChanged { if abs($0.translation.height) > abs($0.translation.width) { drag = max(0, $0.translation.height) } }
            .onEnded { if $0.translation.height > 120 { dismiss() } else { withAnimation(.spring) { drag = 0 } } })
        .background(Color.black.opacity(1 - min(drag / 600, 0.5)).ignoresSafeArea())
        .presentationBackground(.clear)
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.headline).padding(12).background(.ultraThinMaterial, in: Circle())
            }
            .foregroundStyle(.white)
            .padding()
            .accessibilityLabel("Close")
        }
    }
}

/// Rotates a card side; hides it once it faces away. With Reduce Motion it cross-fades instead.
private struct FlipSide: ViewModifier, Animatable {
    var angle: Double
    let flat: Bool
    let width: CGFloat
    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: width * 0.014, style: .continuous)
        content
            .clipShape(shape)
            .background(shape.fill(Theme.card).shadow(color: Color(hex: 0x141C28).opacity(0.3), radius: width * 0.03, y: width * 0.02))
            .opacity(flat ? 1 - abs(angle) / 180 : (abs(angle) < 90 ? 1 : 0))
            .rotation3DEffect(.degrees(flat ? 0 : angle), axis: (0, 1, 0), perspective: 0.35)
    }
}

/// The front: the photos laid out like prints on a card. Mirrors groups() in worker/src/html.ts.
struct CardFront: View {
    let photos: [UIImage]
    let width: CGFloat
    var onTap: ((Int) -> Void)? = nil

    /// 1–2 photos side by side, 3 as one big and two stacked, 4+ in two rows (the bottom row gets the odd one).
    static func groups(_ n: Int) -> [[Int]] {
        let all = Array(0..<n)
        return n == 3 ? [[0], [1, 2]] : n < 3 ? [all] : [Array(all[..<(n / 2)]), Array(all[(n / 2)...])]
    }

    var body: some View {
        let gap = width * 0.012, pad = width * 0.016, three = photos.count == 3
        let outer = three ? AnyLayout(HStackLayout(spacing: gap)) : AnyLayout(VStackLayout(spacing: gap))
        let inner = three ? AnyLayout(VStackLayout(spacing: gap)) : AnyLayout(HStackLayout(spacing: gap))
        let groups = Self.groups(photos.count)
        outer {
            ForEach(groups.indices, id: \.self) { g in
                inner {
                    ForEach(groups[g], id: \.self) { i in
                        Color.clear
                            .overlay(Image(uiImage: photos[i]).resizable().scaledToFill())
                            .clipShape(RoundedRectangle(cornerRadius: width * 0.004))
                            .contentShape(Rectangle())
                            .onTapGesture { onTap?(i) }
                            .allowsHitTesting(onTap != nil) // otherwise the tap turns the card over
                            .accessibilityElement()
                            .accessibilityLabel("Photo \(i + 1) of \(photos.count)")
                            .accessibilityAddTraits(onTap != nil ? .isButton : [])
                    }
                }
                .frame(width: three && g == 0 ? (width - 2 * pad - gap) * 0.58 : nil)
            }
        }
        .padding(pad)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.card)
    }
}

struct CardBack: View {
    let content: CardContent
    var note: Binding<String>? = nil
    var address: Binding<String>? = nil
    let width: CGFloat
    var postmarked = true

    private static func lines(_ s: String) -> [String] {
        let l = s.components(separatedBy: "\n")
        return (0..<3).map { $0 < l.count ? l[$0] : "" }
    }

    private func line(_ i: Int, _ b: Binding<String>) -> Binding<String> {
        Binding(get: { Self.lines(b.wrappedValue)[i] }, set: {
            var l = Self.lines(b.wrappedValue)
            l[i] = String($0.prefix(40))
            b.wrappedValue = l.joined(separator: "\n")
        })
    }

    var body: some View {
        let w = width
        ZStack(alignment: .top) {
            Theme.card
            Text("POST CARD")
                .font(.system(size: w * 0.016, weight: .semibold, design: .serif))
                .tracking(w * 0.007)
                .foregroundStyle(Color(hex: 0x8B857A))
                .padding(.top, w * 0.026)
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: w * 0.012) {
                    if let note {
                        TextEditor(text: note)
                            .font(Theme.hand(w * 0.046))
                            .scrollContentBackground(.hidden)
                            .padding(.horizontal, -5)
                            .padding(.top, -8)
                            .overlay(alignment: .topLeading) {
                                if note.wrappedValue.isEmpty {
                                    Text("Write on the back…").font(Theme.hand(w * 0.046)).foregroundStyle(Theme.cardInk.opacity(0.35)).allowsHitTesting(false)
                                }
                            }
                    } else {
                        Theme.hand(content.note, content.note.count > 160 ? w * 0.035 : w * 0.046)
                            .minimumScaleFactor(0.5)
                    }
                    Theme.hand("— \(content.from)", w * 0.046)
                }
                .foregroundStyle(Theme.cardInk)
                .lineSpacing(-w * 0.004)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.trailing, w * 0.04)
                .frame(width: w * 0.555)

                Rectangle().fill(Theme.line).frame(width: 1).padding(.top, w * 0.01)

                ZStack(alignment: .topTrailing) {
                    VStack(spacing: w * 0.07) {
                        Spacer()
                        ForEach(0..<3, id: \.self) { i in
                            Rectangle().fill(Theme.line).frame(height: 1).overlay(alignment: .bottomLeading) {
                                if let address {
                                    TextField("", text: line(i, address), prompt: Text("Line \(i + 1)").foregroundStyle(Theme.cardInk.opacity(0.3)))
                                        .font(Theme.hand(w * 0.042))
                                        .fixedSize(horizontal: false, vertical: true)
                                        .padding(.bottom, 1)
                                        .accessibilityLabel("Address line \(i + 1)")
                                } else {
                                    Theme.hand(Self.lines(content.address ?? "")[i], w * 0.042).lineLimit(1).padding(.bottom, 1)
                                }
                            }
                        }
                    }
                    .foregroundStyle(Theme.cardInk)
                    .padding(.leading, w * 0.04)
                    .padding(.bottom, w * 0.03)
                    StampView(id: content.stamp, width: w * 0.13)
                        .id(content.stamp) // a new stamp lands with a thunk
                        .transition(.asymmetric(insertion: .scale(scale: 2.6).combined(with: .opacity), removal: .opacity))
                    if postmarked {
                        PostmarkView(city: content.city, date: content.date, width: w * 0.26)
                            .offset(x: -w * 0.05, y: w * 0.09)
                    }
                }
            }
            .padding(.top, w * 0.07)
            .padding([.horizontal, .bottom], w * 0.045)
        }
    }
}

/// An original illustrated stamp with a perforated edge.
struct StampView: View {
    let id: String
    let width: CGFloat

    var body: some View {
        let r = width * 0.062
        Image("stamp-" + id)
            .resizable()
            .scaledToFill()
            .frame(width: width - 4.4 * r, height: width * 1.2 - 4.4 * r)
            .clipped()
            .frame(width: width, height: width * 1.2)
            .background(.white)
            .clipShape(Perforated(r: r))
            .shadow(color: .black.opacity(0.18), radius: r * 0.6, y: r * 0.3)
            .rotationEffect(.degrees(2))
            .accessibilityHidden(true)
    }
}

struct Perforated: Shape {
    let r: CGFloat

    func path(in rect: CGRect) -> Path {
        var holes = Path()
        let nx = max(1, Int((rect.width / (3 * r)).rounded())), ny = max(1, Int((rect.height / (3 * r)).rounded()))
        let hole = { (p: CGPoint) in holes.addEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)) }
        for i in 0...nx {
            let x = rect.minX + rect.width * CGFloat(i) / CGFloat(nx)
            hole(CGPoint(x: x, y: rect.minY)); hole(CGPoint(x: x, y: rect.maxY))
        }
        for j in 0...ny {
            let y = rect.minY + rect.height * CGFloat(j) / CGFloat(ny)
            hole(CGPoint(x: rect.minX, y: y)); hole(CGPoint(x: rect.maxX, y: y))
        }
        return Path(rect).subtracting(holes)
    }
}

/// Round ink postmark: city (never an exact location) and date, with wavy cancellation lines.
struct PostmarkView: View {
    let city: String?
    let date: Date
    let width: CGFloat

    static let format: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "d MMM yyyy"
        return f
    }()

    var body: some View {
        let s = width / 132
        ZStack(alignment: .topLeading) {
            Circle().stroke(lineWidth: 2 * s).frame(width: 58 * s, height: 58 * s).offset(x: 3 * s, y: 3 * s)
            Circle().stroke(lineWidth: 1 * s).frame(width: 49 * s, height: 49 * s).offset(x: 7.5 * s, y: 7.5 * s)
            Waves().stroke(style: StrokeStyle(lineWidth: 2 * s, lineCap: .round)).frame(width: 64 * s, height: 24 * s).offset(x: 66 * s, y: 20 * s)
            VStack(spacing: 2.5 * s) {
                Text((city?.isEmpty == false ? city! : "★ ★ ★").uppercased())
                    .font(.system(size: 8 * s, weight: .bold))
                    .tracking(0.8 * s)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(Self.format.string(from: date).uppercased()).font(.system(size: 5.8 * s, weight: .bold))
            }
            .frame(width: 42 * s, height: 64 * s)
            .offset(x: 11 * s)
        }
        .frame(width: 132 * s, height: 64 * s, alignment: .topLeading)
        .foregroundStyle(Theme.postmark)
        .rotationEffect(.degrees(-12))
        .accessibilityHidden(true)
    }
}

struct Waves: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        for k in 0..<3 {
            let y = r.minY + r.height * (0.12 + 0.38 * CGFloat(k))
            let seg = r.width / 4, amp = r.height * 0.14
            p.move(to: CGPoint(x: r.minX, y: y))
            for i in 0..<4 {
                let x = r.minX + seg * CGFloat(i)
                p.addQuadCurve(to: CGPoint(x: x + seg, y: y), control: CGPoint(x: x + seg / 2, y: y + (i.isMultiple(of: 2) ? -amp : amp) * 2))
            }
        }
        return p
    }
}
