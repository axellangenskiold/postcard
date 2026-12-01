import SwiftUI

enum Channel: String, Codable, CaseIterable, Identifiable {
    case messages, whatsapp, link
    var id: Self { self }
    var label: String {
        switch self {
        case .messages: "Messages"
        case .whatsapp: "WhatsApp"
        case .link: "Hand-deliver"
        }
    }
    var symbol: String {
        switch self {
        case .messages: "message"
        case .whatsapp: "phone.bubble"
        case .link: "link"
        }
    }
}

struct Recipient: Codable, Identifiable, Hashable {
    var id = UUID()
    var contactId: String?
    var name: String
    var phone: String?
    var channel: Channel
    var link: URL?
    var posted = false
}

/// One postcard on this phone: on your desk (draft or half-posted), in your shoebox (posted) or your mailbox (received).
struct LocalCard: Codable, Identifiable, Hashable {
    enum Box: String, Codable { case desk, shoebox, mailbox }
    var id = UUID()
    var box: Box
    var content: CardContent
    var photoCount: Int
    var serverId: String?          // set once uploaded and published
    var recipients: [Recipient] = []
    var token: String?             // mailbox cards: the link it arrived with
    var recalled = false
    var expires: Date? = nil       // when the links stop working (the sender's choice)

    var expired: Bool { expires.map { $0 < .now } ?? false }
}

/// Cards live as plain files: Cards/<id>/card.json + 0.jpg, 1.jpg… in the app group container.
/// ponytail: JSON files instead of SwiftData; a shoebox holds hundreds of cards, not millions.
@Observable final class Store {
    static let shared = Store()
    private(set) var cards: [LocalCard] = []
    private let dir: URL

    init() {
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Config.appGroup) ?? URL.applicationSupportDirectory
        dir = base.appending(path: "Cards")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let folders = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        cards = folders.compactMap { try? JSONDecoder().decode(LocalCard.self, from: Data(contentsOf: $0.appending(path: "card.json"))) }
            .sorted { $0.content.date > $1.content.date }
        // A card lasts as long as its sender chose: received copies go when it does.
        for card in cards where card.box == .mailbox && card.expired { delete(card) }
    }

    func cards(in box: LocalCard.Box) -> [LocalCard] { cards.filter { $0.box == box } }
    func card(_ id: UUID) -> LocalCard? { cards.first { $0.id == id } }

    func photoURL(_ card: LocalCard, _ i: Int) -> URL { dir.appending(path: "\(card.id)/\(i).jpg") }
    func photoData(_ card: LocalCard) -> [Data] { (0..<card.photoCount).compactMap { try? Data(contentsOf: photoURL(card, $0)) } }
    func photos(_ card: LocalCard) -> [UIImage] { photoData(card).compactMap(UIImage.init(data:)) }
    func cover(_ card: LocalCard) -> UIImage? { UIImage(contentsOfFile: dir.appending(path: "\(card.id)/thumb.jpg").path) }
    func gifURL(_ card: LocalCard) -> URL { dir.appending(path: "\(card.id)/postcard.gif") }

    /// Photos are written before card.json, so a crash mid-save never leaves a card pointing at missing photos.
    func save(_ card: LocalCard, photos: [Data]? = nil) {
        var card = card
        do {
            try FileManager.default.createDirectory(at: dir.appending(path: "\(card.id)"), withIntermediateDirectories: true)
            if let photos {
                for (i, data) in photos.enumerated() { try data.write(to: photoURL(card, i), options: .atomic) }
                try photos.first.flatMap { Media.jpeg($0, maxPixel: 600) }?.write(to: dir.appending(path: "\(card.id)/thumb.jpg"), options: .atomic)
                card.photoCount = photos.count
            }
            try JSONEncoder().encode(card).write(to: dir.appending(path: "\(card.id)/card.json"), options: .atomic)
        } catch {
            print("Store.save failed: \(error)")
        }
        if let i = cards.firstIndex(where: { $0.id == card.id }) { cards[i] = card } else { cards.insert(card, at: 0) }
    }

    func delete(_ card: LocalCard) {
        try? FileManager.default.removeItem(at: dir.appending(path: "\(card.id)"))
        cards.removeAll { $0.id == card.id }
    }

    /// Throw away a card from your desk: forget it here and stop its links working, in case any went out.
    func throwAway(_ card: LocalCard) {
        delete(card)
        if let id = card.serverId { Task { let _: API.OK? = try? await API.call("DELETE", "v1/postcards/\(id)") } }
    }

    /// Changed before anyone got it: drop the uploaded copy, so "Post it" uploads the new one.
    func unpost(_ card: inout LocalCard) {
        guard let id = card.serverId, !card.recipients.contains(where: \.posted) else { return }
        card.serverId = nil
        card.expires = nil
        for i in card.recipients.indices { card.recipients[i].link = nil }
        Task { let _: API.OK? = try? await API.call("DELETE", "v1/postcards/\(id)") }
    }

    func deleteAll() {
        cards.forEach(delete)
    }
}

/// Small per-person memories, kept on the phone only (§12).
enum Memory {
    static func channel(for contactId: String?) -> Channel? {
        contactId.flatMap { UserDefaults.standard.dictionary(forKey: "channels")?[$0] as? String }.flatMap(Channel.init)
    }

    static func remember(_ channel: Channel, for contactId: String?) {
        guard let contactId else { return }
        var all = UserDefaults.standard.dictionary(forKey: "channels") ?? [:]
        all[contactId] = channel.rawValue
        UserDefaults.standard.set(all, forKey: "channels")
        var posts = UserDefaults.standard.dictionary(forKey: "posts") ?? [:]
        posts[contactId] = [((posts[contactId] as? [Double])?.first ?? 0) + 1, Date.now.timeIntervalSince1970]
        UserDefaults.standard.set(posts, forKey: "posts")
    }

    /// How much you post to someone: the number of cards, fading over the months since the last one.
    /// ponytail: all-time count + last date; keep per-card dates if old habits linger too long.
    static func score(_ contactId: String) -> Double {
        guard let p = UserDefaults.standard.dictionary(forKey: "posts")?[contactId] as? [Double], p.count == 2 else { return 0 }
        return p[0] / (1 + (Date.now.timeIntervalSince1970 - p[1]) / 86_400 / 30)
    }

    /// People you starred in the address book, and everyone you've posted a card to.
    static var favourites: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "favourites") ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: "favourites") }
    }

    /// Contacts known to have Postcard, because they saved a card you posted them (§18).
    static var onPostcard: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "onPostcard") ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: "onPostcard") }
    }
}
