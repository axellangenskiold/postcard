import MessageUI
import SwiftUI

/// Uploads a desk card once, then walks the tap-through queue (§9).
@MainActor @Observable final class Poster {
    var card: LocalCard
    var stamping = false
    var error: String?
    private let store = Store.shared

    init(card: LocalCard) { self.card = card }

    var total: Int { card.recipients.count }
    var postedCount: Int { card.recipients.filter(\.posted).count }
    /// Messages first (fastest, stays in the app), then WhatsApp, then hand-delivered links.
    var next: Recipient? {
        card.recipients.filter { !$0.posted }.min { Channel.allCases.firstIndex(of: $0.channel)! < Channel.allCases.firstIndex(of: $1.channel)! }
    }

    /// Never opens a compose sheet before the link works: publish first, then post (§9.3).
    func upload() async {
        guard card.serverId == nil, !stamping else { return }
        stamping = true; error = nil
        defer { stamping = false }
        let photos = store.photoData(card)
        let small = photos.compactMap { Media.jpeg($0, maxPixel: 640) }.compactMap(UIImage.init(data:))
        guard !photos.isEmpty, !small.isEmpty else { error = "This card’s photos went missing."; return }
        card.content.date = .now
        let gif = Media.gif(card.content, photos: small)
        let og = Media.preview(card.content, photos: small)
        let thumbs = photos.map { Media.jpeg($0, maxPixel: 800) ?? $0 } // the web collage's tiles
        let days = card.content.days ?? 365

        var body: [String: Any] = [
            "from": card.content.from, "note": card.content.note, "address": card.content.address ?? "", "stamp": card.content.stamp,
            "photoCount": photos.count, "days": days, "recipients": card.recipients.map { ["channel": $0.channel.rawValue] },
        ]
        if let city = card.content.city { body["postmarkCity"] = city }
        do {
            // ponytail: a failed upload retries from scratch; the orphaned draft is swept by the server after 2 days.
            let created: API.Created = try await API.call("POST", "v1/postcards", json: body)
            try await withThrowingTaskGroup(of: Void.self) { group in
                for u in created.uploads {
                    let (data, type) = switch u.kind {
                    case "gif": (gif, "image/gif")
                    case "og": (og, "image/jpeg")
                    case "thumb": (thumbs[u.position], "image/jpeg")
                    default: (photos[u.position], "image/jpeg")
                    }
                    group.addTask { try await API.upload(u.url, data: data, type: type) }
                }
                try await group.waitForAll()
            }
            let _: API.OK = try await API.call("POST", "v1/postcards/\(created.id)/publish")
            try? gif.write(to: store.gifURL(card), options: .atomic)
            for (i, d) in created.deliveries.enumerated() { card.recipients[i].link = d.url }
            card.serverId = created.id
            card.expires = .now.addingTimeInterval(Double(days) * 86_400)
            store.save(card)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func post(_ r: Recipient) async {
        guard let link = r.link, let i = card.recipients.firstIndex(of: r) else { return }
        let note = card.content.note
        let text = note.isEmpty ? link.absoluteString : "\(note)\n\n\(link.absoluteString)"
        var sent = false
        switch r.channel {
        case .messages where MFMessageComposeViewController.canSendText():
            let known = r.contactId.map(Memory.onPostcard.contains) ?? false
            let bubble = known ? Sheets.bubble(link: link, content: card.content, image: store.cover(card)) : nil
            sent = await Sheets.shared.compose(to: r.phone, body: known ? note : text, gif: try? Data(contentsOf: store.gifURL(card)), bubble: bubble)
        case .whatsapp:
            sent = await UIApplication.shared.open(Sheets.whatsapp(phone: r.phone, text: text))
        default: // hand-deliver, or Messages on a device that can't text (e.g. the simulator)
            sent = await Sheets.shared.share([text])
        }
        guard sent else { return } // cancelled: stays unposted, the queue goes on (§9.3)
        Memory.remember(r.channel, for: r.contactId)
        if let id = r.contactId { Memory.favourites.insert(id) } // people you post to become favourites
        withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) { card.recipients[i].posted = true }
        if next == nil { card.box = .shoebox }
        store.save(card)
    }

    /// Fix the writing after uploading. It changes for everyone who opens the card, also those already posted to.
    func edit(note: String, address: String) async {
        card.content.note = note
        card.content.address = address
        store.save(card)
        guard let id = card.serverId else { return }
        do { let _: API.OK = try await API.call("PATCH", "v1/postcards/\(id)", json: ["note": note, "address": address]) }
        catch { self.error = error.localizedDescription }
    }
}

struct PostingView: View {
    @State var poster: Poster
    let onDone: () -> Void
    @State private var finished = false
    @State private var flipped = true
    @State private var photos: [UIImage] = []
    @State private var editing = false

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()
            if finished {
                PostedView(content: poster.card.content, count: poster.total, onDone: onDone)
            } else if poster.card.serverId == nil {
                stamping
            } else if let next = poster.next {
                queue(next)
            }
        }
        // Until someone has it you can go back and change anything (it uploads again); after that only the writing.
        .navigationBarBackButtonHidden(poster.stamping || poster.postedCount > 0)
        .navigationTitle(finished ? "" : "Posting")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            photos = Store.shared.photos(poster.card)
            await poster.upload()
        }
        .sheet(isPresented: $editing) {
            EditWriting(content: poster.card.content) { note, address in Task { await poster.edit(note: note, address: address) } }
        }
        .onChange(of: poster.next) { _, next in if next == nil, poster.card.serverId != nil { finished = true } }
    }

    private var stamping: some View {
        VStack(spacing: 24) {
            CardView(content: poster.card.content, photos: [], flipped: .constant(true), tapToFlip: false)
                .frame(maxWidth: 320)
                .opacity(poster.stamping ? 0.85 : 1)
            if let error = poster.error {
                Text(error).font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                Button("Try again") { Task { await poster.upload() } }.buttonStyle(AirmailButtonStyle()).frame(maxWidth: 260)
                Button("Finish later", action: onDone).font(.subheadline).foregroundStyle(Theme.muted)
                Text("Your card is safe on your desk.").font(.footnote).foregroundStyle(Theme.muted)
            } else {
                ProgressView()
                Text("Stamping…").font(Theme.serif(.title3)).foregroundStyle(Theme.ink)
            }
        }
        .padding(24)
    }

    private func queue(_ next: Recipient) -> some View {
        VStack(spacing: 24) {
            Text("\(poster.postedCount) of \(poster.total) posted")
                .font(Theme.serif(.title2)).foregroundStyle(Theme.ink)
                .contentTransition(.numericText())
            ZStack {
                ForEach(Array(poster.card.recipients.filter { !$0.posted }.prefix(3).reversed().enumerated()), id: \.element.id) { depth, r in
                    let d = Double(min(2, poster.total - poster.postedCount - 1) - depth)
                    Group {
                        if r.id == next.id {
                            CardView(content: poster.card.content, photos: photos, flipped: $flipped) // tap to turn it over
                        } else {
                            GeometryReader { g in
                                CardBack(content: poster.card.content, width: g.size.width, postmarked: false)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    .shadow(color: .black.opacity(0.18), radius: 10, y: 6)
                            }
                            .aspectRatio(1.5, contentMode: .fit)
                        }
                    }
                    .rotationEffect(.degrees(d * -2.5))
                    .offset(y: d * -10)
                    .transition(.asymmetric(insertion: .identity, removal: .move(edge: .top).combined(with: .opacity)))
                }
            }
            .padding(.horizontal, 8)
            Button("Edit the writing", systemImage: "pencil") { editing = true }
                .font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink)
            Spacer()
            Button { Task { await poster.post(next) } } label: {
                Label("Post to \(next.name)", systemImage: "arrow.right").labelStyle(TrailingIcon())
            }
            .buttonStyle(AirmailButtonStyle())
            Text(next.channel == .messages ? "Opens a message to \(next.name). You tap send." : next.channel == .whatsapp ? "Opens WhatsApp. Come back here after you’ve sent it." : "Share the link however you like.")
                .font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            Button("Finish later", action: onDone).font(.subheadline).foregroundStyle(Theme.muted)
        }
        .padding(24)
    }
}

/// The back of the card, to fix the note or the address lines after it's uploaded.
struct EditWriting: View {
    let content: CardContent
    let onSave: (String, String) -> Void
    @State private var note: String
    @State private var address: String
    @Environment(\.dismiss) private var dismiss

    init(content: CardContent, onSave: @escaping (String, String) -> Void) {
        self.content = content
        self.onSave = onSave
        _note = State(initialValue: content.note)
        _address = State(initialValue: content.address ?? "")
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                CardView(content: content, photos: [], flipped: .constant(true), note: $note, address: $address, tapToFlip: false)
                Text("Changes show for everyone who opens the card, also those you’ve already posted it to. Messages already sent keep the old text.")
                    .font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                Spacer()
            }
            .padding(20)
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Edit the writing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { onSave(note, address); dismiss() } }
            }
        }
        .tint(Theme.ink)
    }
}

struct TrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) { configuration.title; configuration.icon }
    }
}

/// The card gets its postmark and slides into the mail slot (§4.5 "Posting").
struct PostedView: View {
    let content: CardContent
    let count: Int
    let onDone: () -> Void
    @State private var stamped = false
    @State private var slid = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            VStack(spacing: 0) {
                CardBack(content: content, width: 300, postmarked: false)
                    .frame(width: 300, height: 200)
                    .overlay(alignment: .topTrailing) {
                        PostmarkView(city: content.city, date: content.date, width: 78)
                            .offset(x: -15, y: 27)
                            .scaleEffect(stamped ? 1 : 1.8)
                            .opacity(stamped ? 1 : 0)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .shadow(color: .black.opacity(0.18), radius: 10, y: 6)
                    .offset(y: slid ? 250 : 0)
                    .frame(height: 240, alignment: .top)
                    .clipped()
                Capsule().fill(Theme.ink).frame(width: 330, height: 8) // the mail slot
            }
            Text("Posted!").font(Theme.serif(.largeTitle)).foregroundStyle(Theme.ink).opacity(stamped ? 1 : 0)
            Text("It’s on its way to \(count) \(count == 1 ? "person" : "people").").foregroundStyle(Theme.muted).opacity(slid ? 1 : 0)
            Spacer()
            Button("Done", action: onDone).buttonStyle(AirmailButtonStyle()).opacity(slid ? 1 : 0)
        }
        .padding(24)
        .sensoryFeedback(.impact(weight: .heavy), trigger: stamped)
        .sensoryFeedback(.success, trigger: slid)
        .task {
            try? await Task.sleep(for: .milliseconds(350))
            withAnimation(reduceMotion ? .easeIn(duration: 0.2) : .spring(response: 0.28, dampingFraction: 0.55)) { stamped = true }
            try? await Task.sleep(for: .milliseconds(800))
            withAnimation(reduceMotion ? .easeIn(duration: 0.3) : .easeIn(duration: 0.55)) { slid = true }
        }
    }
}
