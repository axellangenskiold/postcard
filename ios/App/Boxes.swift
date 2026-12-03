import SwiftUI

/// Your shoebox (cards you've posted) or your mailbox (cards you've received).
struct BoxView: View {
    let box: LocalCard.Box
    @Environment(Store.self) private var store

    var body: some View {
        let cards = store.cards(in: box)
        ScrollView {
            if cards.isEmpty {
                EmptyNote(
                    title: box == .shoebox ? "Your shoebox is empty" : "Nothing in your mailbox yet",
                    text: box == .shoebox ? "Cards you post are kept here." : "Postcards from friends will land here.",
                    symbol: box == .shoebox ? "shippingbox" : "mail.stack")
                    .padding(.top, 80)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 18)], spacing: 22) {
                    ForEach(cards) { card in
                        NavigationLink(value: Route.card(card.id)) { CardThumb(card: card) }
                    }
                }
                .padding(20)
            }
        }
        .frame(maxWidth: .infinity)
        .background(Theme.paper.ignoresSafeArea())
        .navigationTitle(box == .shoebox ? "Your shoebox" : "Your mailbox")
    }
}

struct CardThumb: View {
    let card: LocalCard
    @Environment(Store.self) private var store

    private var caption: String {
        switch card.box {
        case .mailbox: return "From \(card.content.from)"
        case .desk: return card.serverId == nil ? "Not addressed yet" : "\(card.recipients.filter(\.posted).count) of \(card.recipients.count) posted"
        case .shoebox:
            let names = card.recipients.map(\.name)
            return "To " + (names.count > 2 ? "\(names[0]), \(names[1]) +\(names.count - 2)" : names.joined(separator: " & "))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(1.5, contentMode: .fit)
                .overlay { if let cover = store.cover(card) { Image(uiImage: cover).resizable().scaledToFill() } else { Theme.card } }
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(alignment: .topTrailing) { StampView(id: card.content.stamp, width: 24).padding(6) }
                .shadow(color: .black.opacity(0.15), radius: 6, y: 4)
                .saturation(card.recalled || card.expired ? 0 : 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(card.recalled ? "Recalled" : card.expired ? "Expired" : caption).font(.footnote.weight(.medium)).lineLimit(1)
                Text(card.content.date, format: .dateTime.day().month()).font(.caption).foregroundStyle(Theme.muted)
            }
            .foregroundStyle(Theme.ink)
        }
        .accessibilityElement(children: .combine)
    }
}

struct CardDetailView: View {
    let id: UUID
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var photos: [UIImage] = []
    @State private var flipped = false
    @State private var confirmRecall = false
    @State private var confirmReport = false
    @State private var confirmBlock = false
    @State private var message: String?

    var body: some View {
        ScrollView {
            if let card = store.card(id) {
                VStack(alignment: .leading, spacing: 24) {
                    CardView(content: card.content, photos: photos, flipped: $flipped)
                    TurnOver(flipped: $flipped).frame(maxWidth: .infinity)
                    if let expires = card.expires, !card.recalled {
                        Text(card.expired ? "Expired on \(expires.formatted(date: .long, time: .omitted)). The links no longer open." : "The links work until \(expires.formatted(date: .long, time: .omitted)).")
                            .font(.footnote).foregroundStyle(Theme.muted)
                    }
                    if card.box == .shoebox { recipients(card) }
                    if let message { Text(message).font(.footnote).foregroundStyle(Theme.muted) }
                }
                .padding(20)
                .toolbar { menu(card) }
                .confirmationDialog("Recall this postcard?", isPresented: $confirmRecall, titleVisibility: .visible) {
                    Button("Recall", role: .destructive) { Task { await recall(card) } }
                } message: {
                    Text("The full postcard will no longer open for anyone. The animated preview already in their chat can’t be pulled back.")
                }
                .confirmationDialog("What’s wrong with this postcard?", isPresented: $confirmReport, titleVisibility: .visible) {
                    ForEach([("It’s spam", "spam"), ("It’s abusive or offensive", "abusive"), ("It’s about me, take it down", "about-me"), ("It’s illegal", "illegal")], id: \.1) { label, reason in
                        Button(label) { Task { await report(card, reason) } }
                    }
                }
                .confirmationDialog("Block \(card.content.from)?", isPresented: $confirmBlock, titleVisibility: .visible) {
                    Button("Block", role: .destructive) { Task { await block(card) } }
                } message: {
                    Text("Their postcards won’t be saved to your mailbox. To stop their messages too, block them in Messages.")
                }
            }
        }
        .background(Theme.paper.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .task { if let card = store.card(id) { photos = store.photos(card) } }
    }

    private func recipients(_ card: LocalCard) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(card.recalled ? "Recalled" : card.expired ? "Was posted to" : "Posted to").font(Theme.serif(.title3))
            ForEach(card.recipients) { r in
                HStack {
                    Image(systemName: r.channel.symbol).frame(width: 22).foregroundStyle(Theme.muted)
                    Text(r.name)
                    Spacer()
                    if let link = r.link, !card.recalled, !card.expired {
                        ShareLink(item: link) { Image(systemName: "square.and.arrow.up") }
                            .accessibilityLabel("Hand-deliver \(r.name)’s link")
                    }
                }
            }
            Text("Anyone with a link can see the card, like a postcard on the fridge.").font(.footnote).foregroundStyle(Theme.muted)
        }
        .foregroundStyle(Theme.ink)
    }

    @ToolbarContentBuilder private func menu(_ card: LocalCard) -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                if card.box == .shoebox, !card.recalled, !card.expired {
                    Button("Recall", systemImage: "arrow.uturn.backward", role: .destructive) { confirmRecall = true }
                }
                if card.box == .mailbox {
                    Button("Report…", systemImage: "flag") { confirmReport = true }
                    Button("Block \(card.content.from)", systemImage: "hand.raised") { confirmBlock = true }
                }
                Button(card.box == .mailbox ? "Remove from mailbox" : "Remove from shoebox", systemImage: "trash", role: .destructive) {
                    store.delete(card); dismiss()
                }
            } label: { Image(systemName: "ellipsis.circle") }
        }
    }

    private func recall(_ card: LocalCard) async {
        guard let serverId = card.serverId else { return }
        do {
            let _: API.OK = try await API.call("DELETE", "v1/postcards/\(serverId)")
            var c = card
            c.recalled = true
            store.save(c)
            message = "Recalled. The links no longer open."
        } catch { message = error.localizedDescription }
    }

    private func report(_ card: LocalCard, _ reason: String) async {
        guard let token = card.token else { return }
        var req = URLRequest(url: Config.api.appending(path: "c/\(token)/report"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["reason": reason])
        let ok = (try? await URLSession.shared.data(for: req))?.1 as? HTTPURLResponse
        message = ok?.statusCode == 200 ? "Thank you. We’ll take a look soon." : "Couldn’t send the report. Try again in a moment."
    }

    private func block(_ card: LocalCard) async {
        guard let token = card.token else { return }
        do {
            let _: API.OK = try await API.call("POST", "v1/blocks", json: ["token": token])
            _ = await Mailbox.sync() // removes the rest of their cards from your mailbox
            store.delete(card)
            dismiss()
        } catch { message = error.localizedDescription }
    }
}
