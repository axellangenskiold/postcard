import SwiftUI

enum Config {
    static let api = URL(string: Bundle.main.object(forInfoDictionaryKey: "PostcardAPI") as? String ?? "http://localhost:8787")!
    static let appGroup = Bundle.main.object(forInfoDictionaryKey: "PostcardAppGroup") as? String ?? "group.com.example.postcard"
    /// Shared with the App Clip and iMessage extension (tokens they opened, waiting to be claimed — §18).
    static let shared = UserDefaults(suiteName: appGroup) ?? .standard

    static func rememberOpened(_ token: String) {
        let opened = shared.stringArray(forKey: "openedTokens") ?? []
        if !opened.contains(token) { shared.set(opened + [token], forKey: "openedTokens") }
    }
}

/// A card as the public endpoint `/c/{token}.json` returns it.
struct RemoteCard: Decodable {
    struct Photo: Decodable { let url: URL; let thumb: URL }
    let from: String
    let note: String
    let stamp: String
    let city: String?
    let postedAt: Double
    let photos: [Photo]
    let og: URL
    let expiresAt: Double?

    var content: CardContent {
        CardContent(from: from, note: note, stamp: stamp, city: city, date: Date(timeIntervalSince1970: postedAt / 1000))
    }
    var expires: Date? { expiresAt.map { Date(timeIntervalSince1970: $0 / 1000) } }
}

enum Remote {
    enum Failure: Error { case recalled, notFound, offline }

    static func token(in url: URL) -> String? {
        url.absoluteString.firstMatch(of: #/c/([0-9A-Za-z]{22})(?:[/?#]|$)/#).map { String($0.1) }
    }

    static func card(_ token: String) async throws -> RemoteCard {
        let (data, response) = try await URLSession.shared.data(from: Config.api.appending(path: "c/\(token).json"))
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return try JSONDecoder().decode(RemoteCard.self, from: data)
        case 410: throw Failure.recalled
        case 404: throw Failure.notFound
        default: throw Failure.offline
        }
    }

    /// All photos, in order. A photo that fails to load is skipped rather than failing the card.
    static func photos(_ card: RemoteCard, thumbs: Bool = false) async -> [UIImage] {
        await withTaskGroup(of: (Int, UIImage?).self) { group in
            for (i, p) in card.photos.enumerated() {
                group.addTask {
                    let data = try? await URLSession.shared.data(from: thumbs ? p.thumb : p.url).0
                    return (i, data.flatMap(UIImage.init(data:)))
                }
            }
            var out = [Int: UIImage]()
            for await (i, image) in group { out[i] = image }
            return out.sorted { $0.key < $1.key }.compactMap(\.value)
        }
    }
}

/// Opens a postcard from a link: it arrives face-down, then turns over once the photos are in (§4.5).
struct ViewerView: View {
    let token: String
    var onLoad: ((RemoteCard, [UIImage]) -> Void)? = nil
    @State private var card: RemoteCard?
    @State private var photos: [UIImage] = []
    @State private var flipped = true
    @State private var arrived = false
    @State private var failure: Remote.Failure?

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()
            if let card {
                VStack(spacing: 20) {
                    CardView(content: card.content, photos: photos, flipped: $flipped)
                        .offset(y: arrived ? 0 : 80)
                        .rotationEffect(.degrees(arrived ? 0 : -5))
                        .opacity(arrived ? 1 : 0)
                    TurnOver(flipped: $flipped)
                    if let expires = card.expires {
                        Text("Here until \(expires.formatted(date: .long, time: .omitted))").font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                .padding()
            } else if let failure {
                EmptyNote(
                    title: failure == .recalled ? "This postcard has been recalled" : failure == .notFound ? "This postcard couldn’t be found" : "Couldn’t reach the post office",
                    text: failure == .recalled ? "The sender has taken it back from the post." : failure == .notFound ? "It may have expired, or the link got cut short." : "Check your connection and try again.")
            } else {
                ProgressView()
            }
        }
        .task(id: token) {
            do {
                let c = try await Remote.card(token)
                card = c
                withAnimation(.spring(response: 0.8, dampingFraction: 0.75)) { arrived = true }
                photos = await Remote.photos(c)
                try? await Task.sleep(for: .milliseconds(400))
                flipped = false
                onLoad?(c, photos)
            } catch {
                failure = error as? Remote.Failure ?? .offline
            }
        }
    }
}

/// Turns the card over, with a hint underneath (by default: photos open full screen).
struct TurnOver: View {
    @Binding var flipped: Bool
    var hint: String? = nil

    var body: some View {
        VStack(spacing: 8) {
            Button { flipped.toggle() } label: {
                Label(flipped ? "See the photos" : "Turn it over", systemImage: "arrow.trianglehead.2.clockwise.rotate.90")
                    .font(.subheadline.weight(.medium))
                    .padding(.vertical, 10).padding(.horizontal, 18)
                    .background(Theme.surface, in: Capsule())
            }
            .foregroundStyle(Theme.ink)
            if let text = hint ?? (flipped ? nil : "Tap a photo to look closer") {
                Text(text).font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            }
        }
    }
}

struct EmptyNote: View {
    let title: String
    let text: String
    var symbol = "envelope"

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 40, weight: .ultraLight)).foregroundStyle(Theme.red)
            Text(title).font(Theme.serif(.title3)).multilineTextAlignment(.center)
            Text(text).font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
        }
        .foregroundStyle(Theme.ink)
        .padding(32)
        .frame(maxWidth: 340)
    }
}
