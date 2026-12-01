import SwiftUI

@main
struct PostcardApp: App {
    @State private var store = Store.shared
    @State private var account = Account.shared
    @State private var opened: Opened?
    @State private var waiting = 0

    struct Opened: Identifiable { let id: String }

    init() {
        #if DEBUG
        Phone.check()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if account.signedIn { HomeView(waiting: $waiting) } else { SignInView() }
            }
            .environment(store)
            .tint(Theme.ink)
            .sheet(item: $opened) { link in
                ViewerView(token: link.id) { _, _ in
                    guard account.signedIn else { return Config.rememberOpened(link.id) }
                    Task { waiting = await Mailbox.sync(adding: [link.id]) }
                }
                .presentationDragIndicator(.visible)
            }
            .onOpenURL { url in opened = Remote.token(in: url).map(Opened.init) }
            .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                opened = activity.webpageURL.flatMap(Remote.token).map(Opened.init)
            }
            .task { await StampShop.shared.start() }
            .task(id: account.signedIn) {
                guard account.signedIn else { return }
                waiting = await Mailbox.sync()
                await Mailbox.learnWhoHasPostcard()
            }
        }
    }
}

@Observable final class Account {
    static let shared = Account()
    var signedIn: Bool

    init() {
        // The Keychain outlives an uninstall; a fresh install starts signed out (its cards are gone too).
        if !UserDefaults.standard.bool(forKey: "installed") {
            Keychain.delete()
            UserDefaults.standard.set(true, forKey: "installed")
        }
        signedIn = Keychain.read() != nil
    }
}

enum Mailbox {
    /// Claims cards opened in the App Clip / iMessage (plus any just-opened link) and keeps a local copy (§18).
    /// Returns how many new cards landed.
    @MainActor static func sync(adding extra: [String] = []) async -> Int {
        let pending = Config.shared.stringArray(forKey: "openedTokens") ?? []
        guard let server: API.Tokens = try? await API.call("POST", "v1/claims", json: ["tokens": Array(Set(pending + extra).prefix(100))]) else { return 0 }
        Config.shared.removeObject(forKey: "openedTokens")
        let store = Store.shared
        let local = store.cards(in: .mailbox)
        var added = 0
        for token in server.tokens where !local.contains(where: { $0.token == token }) {
            guard let card = try? await Remote.card(token) else { continue }
            let photos = await Remote.photos(card).compactMap { $0.jpegData(compressionQuality: 0.9) }
            store.save(LocalCard(box: .mailbox, content: card.content, photoCount: 0, token: token, expires: card.expires), photos: photos)
            added += 1
        }
        // Gone from the server list: recalled or blocked → remove. Merely expired (404) → you keep your copy.
        for card in local where !server.tokens.contains(card.token ?? "") {
            do { _ = try await Remote.card(card.token ?? "") ; store.delete(card) }
            catch Remote.Failure.recalled { store.delete(card) }
            catch {}
        }
        return added
    }

    /// If a friend saved a card you posted, they have Postcard: next time they get the interactive bubble (§18).
    @MainActor static func learnWhoHasPostcard() async {
        guard let shoebox: API.Shoebox = try? await API.call("GET", "v1/shoebox") else { return }
        let claimed = Set(shoebox.deliveries.filter { $0.claimed != 0 }.map(\.token))
        var known = Memory.onPostcard
        for card in Store.shared.cards(in: .shoebox) {
            for r in card.recipients where r.link.flatMap(Remote.token).map(claimed.contains) == true {
                if let id = r.contactId { known.insert(id) }
            }
        }
        Memory.onPostcard = known
    }
}

enum Route: Hashable {
    case write, edit(UUID), address(UUID), posting(UUID), shoebox, mailbox, card(UUID), settings
}

struct HomeView: View {
    @Binding var waiting: Int
    @Environment(Store.self) private var store
    @State private var path: [Route] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    Text("Postcard").font(Theme.serif(.largeTitle)).foregroundStyle(Theme.ink).padding(.top, 8)

                    if waiting > 0 {
                        Button { waiting = 0; path.append(.mailbox) } label: {
                            Label("\(waiting) postcard\(waiting == 1 ? " was" : "s were") waiting in your mailbox.", systemImage: "envelope.open")
                                .font(.subheadline.weight(.medium))
                                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
                                .foregroundStyle(Theme.cardInk)
                        }
                    }

                    NavigationLink(value: Route.write) { WriteTile() }
                        .accessibilityLabel("Write a postcard")

                    let desk = store.cards(in: .desk)
                    if !desk.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("On your desk").font(Theme.serif(.title3)).foregroundStyle(Theme.ink)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 16) {
                                    ForEach(desk) { card in
                                        NavigationLink(value: card.serverId == nil ? Route.address(card.id) : Route.posting(card.id)) {
                                            CardThumb(card: card).frame(width: 150)
                                        }
                                        .contextMenu {
                                            Button("Throw it away", systemImage: "trash", role: .destructive) { store.throwAway(card) }
                                        }
                                    }
                                }
                                .padding(.vertical, 6)
                            }
                        }
                    }

                    VStack(spacing: 0) {
                        NavigationLink(value: Route.shoebox) { BoxRow(title: "Your shoebox", detail: "Cards you’ve posted", symbol: "shippingbox", count: store.cards(in: .shoebox).count) }
                        Divider().padding(.leading, 52)
                        NavigationLink(value: Route.mailbox) { BoxRow(title: "Your mailbox", detail: "Cards friends posted you", symbol: "mail.stack", count: store.cards(in: .mailbox).count) }
                    }
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14))
                }
                .padding(20)
            }
            .background(Theme.paper.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(value: Route.settings) { Image(systemName: "gearshape") }.accessibilityLabel("Settings")
                }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .write: WriteView { id in path.append(.address(id)) }
                case .edit(let id): WriteView(id: id) { _ in path.removeLast() }
                case .address(let id): AddressView(id: id) { path.append(.edit(id)) } onPost: { path.append(.posting(id)) }
                case .posting(let id): if let card = store.card(id) { PostingView(poster: Poster(card: card)) { path = [] } }
                case .shoebox: BoxView(box: .shoebox)
                case .mailbox: BoxView(box: .mailbox)
                case .card(let id): CardDetailView(id: id)
                case .settings: SettingsView()
                }
            }
        }
    }
}

/// A blank postcard waiting to be written on.
private struct WriteTile: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.card)
                .shadow(color: .black.opacity(0.14), radius: 14, y: 8)
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: "pencil.line").font(.title2)
                    Text("Write a postcard").font(Theme.serif(.title2))
                    Text("Pick a few photos, write on the back.").font(.subheadline).foregroundStyle(Theme.cardInk.opacity(0.6))
                }
                Spacer()
                StampView(id: "airmail", width: 54).padding(.bottom, 40)
            }
            .foregroundStyle(Theme.cardInk)
            .padding(22)
        }
        .aspectRatio(1.9, contentMode: .fit)
    }
}

private struct BoxRow: View {
    let title: String
    let detail: String
    let symbol: String
    let count: Int

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.title3).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                Text(detail).font(.footnote).foregroundStyle(Theme.muted)
            }
            Spacer()
            if count > 0 { Text("\(count)").foregroundStyle(Theme.muted) }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 14).padding(.vertical, 14)
        .contentShape(Rectangle())
    }
}
