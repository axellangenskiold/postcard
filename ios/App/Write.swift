import Contacts
import PhotosUI
import SwiftUI

/// Write a postcard: photos on the front, a note and address lines on the back, a stamp and a place (§5.1).
/// With an id it edits that card (going back from addressing, or "Edit the card").
struct WriteView: View {
    var id: UUID? = nil
    let onAddress: (UUID) -> Void
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("displayName") private var name = ""
    @AppStorage("days") private var days = 365 // remembers your last choice
    @State private var cardId: UUID?
    @State private var picked: [PhotosPickerItem] = []
    @State private var photos: [Data] = []
    @State private var images: [UIImage] = []
    @State private var photosChanged = false
    @State private var note = ""
    @State private var lines = CardContent.defaultAddress
    @State private var stamp = Stamps.seasonal()
    @State private var city = ""
    @State private var flipped = false
    @State private var loading = false
    @State private var confirmThrow = false
    @State private var askNote = false
    @State private var showCard = 0 // bump to scroll up to the card
    @State private var viewing: Int?
    @State private var shopMessage: String?
    private let shop = StampShop.shared

    private var content: CardContent {
        CardContent(from: name, note: note, stamp: stamp, city: city.isEmpty ? nil : city, date: .now, days: days, address: lines)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 22) {
                    VStack(spacing: 14) {
                        CardView(content: content, photos: images, flipped: $flipped, note: $note, address: $lines, zoomable: false)
                            .overlay {
                                if images.isEmpty && !flipped {
                                    PhotosPicker(selection: $picked, maxSelectionCount: 10, matching: .images) {
                                        VStack(spacing: 8) {
                                            Image(systemName: loading ? "hourglass" : "photo.on.rectangle.angled").font(.largeTitle.weight(.light))
                                            Text(loading ? "Developing…" : "Add photos").font(.headline)
                                        }
                                        .foregroundStyle(Theme.cardInk.opacity(0.55))
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    }
                                }
                            }
                            .padding(.horizontal, 4)
                        TurnOver(flipped: $flipped, hint: flipped
                            ? (note.count > 300 ? "A little long for a postcard (\(note.count)/300)" : "Write on the left, address it on the right")
                            : "Tap the card to write on the back")
                    }
                    .id("card")
                    photoGrid
                    details
                }
                .padding(20)
            }
            .onChange(of: showCard) { withAnimation(.spring(response: 0.5, dampingFraction: 0.9)) { proxy.scrollTo("card", anchor: .top) } }
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.paper.ignoresSafeArea())
        .navigationTitle(flipped ? "Write on the back" : "Write a postcard")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button("Address it") { address() }
                .buttonStyle(AirmailButtonStyle())
                .disabled(images.isEmpty)
                .opacity(images.isEmpty ? 0.5 : 1)
                .padding(.horizontal, 20).padding(.vertical, 10)
                .background(Theme.paper.opacity(0.97).ignoresSafeArea())
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Throw it away", systemImage: "trash") { images.isEmpty && note.isEmpty ? dismiss() : (confirmThrow = true) }
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
            }
        }
        .confirmationDialog("Throw this postcard away?", isPresented: $confirmThrow, titleVisibility: .visible) {
            Button("Throw it away", role: .destructive) {
                if let card = cardId.flatMap(store.card) { store.throwAway(card) }
                dismiss()
            }
        }
        .sheet(isPresented: $askNote) {
            AskNote { askNote = false } skip: { askNote = false; address(skipNote: true) }
        }
        .alert(shopMessage ?? "", isPresented: Binding(get: { shopMessage != nil }, set: { if !$0 { shopMessage = nil } })) {}
        .fullScreenCover(isPresented: Binding(get: { viewing != nil }, set: { if !$0 { viewing = nil } })) {
            PhotoPager(photos: images, page: viewing ?? 0)
        }
        .onChange(of: picked) { _, items in Task { await load(items) } }
        .sensoryFeedback(.impact(weight: .light), trigger: images.count)
        .sensoryFeedback(.impact(weight: .heavy), trigger: stamp) // the thunk (§4.1)
        .task { edit() }
    }

    /// Every photo at once. Tap one to page through them, drag one onto another to reorder; the first is the cover.
    private var photoGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            Theme.label("Photos")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(images.indices, id: \.self) { i in
                    Color.clear.aspectRatio(1, contentMode: .fit)
                        .overlay(Image(uiImage: images[i]).resizable().scaledToFill())
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(alignment: .bottom) {
                            if i == 0 { Text("Cover").font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2).background(.ultraThinMaterial, in: Capsule()).padding(4) }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { viewing = i }
                        .draggable(String(i)) { Image(uiImage: images[i]).resizable().scaledToFill().frame(width: 72, height: 72) }
                        .dropDestination(for: String.self) { items, _ in
                            guard let from = items.first.flatMap(Int.init), from != i else { return false }
                            move(from, to: i)
                            return true
                        }
                        .contextMenu {
                            Button("Look through them", systemImage: "rectangle.stack") { viewing = i }
                            Button("Make it the cover", systemImage: "star") { move(i, to: 0) }
                            Button("Remove", systemImage: "trash", role: .destructive) { photos.remove(at: i); images.remove(at: i); photosChanged = true }
                        }
                        .accessibilityLabel(i == 0 ? "Cover photo" : "Photo \(i + 1)")
                        .accessibilityAddTraits(.isButton)
                }
                if images.count < 10 {
                    PhotosPicker(selection: $picked, maxSelectionCount: 10, matching: .images) {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Theme.muted.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                            .aspectRatio(1, contentMode: .fit)
                            .overlay(Image(systemName: "plus").font(.title3).foregroundStyle(Theme.muted))
                    }
                    .accessibilityLabel(images.isEmpty ? "Choose photos" : "Choose photos again")
                }
            }
            if images.count > 1 {
                Text("Tap to look closer, drag to reorder. The first photo is the cover.").font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(Theme.ink)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 10) {
                Theme.label("Stamp")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(Stamps.all, id: \.self) { id in
                            Button { Task { await pick(id) } } label: {
                                StampView(id: id, width: 46)
                                    .padding(6)
                                    .background(RoundedRectangle(cornerRadius: 8).stroke(id == stamp ? Theme.red : .clear, lineWidth: 2))
                                    .overlay(alignment: .bottom) {
                                        if !shop.owns(id) {
                                            Text(shop.products[id]?.displayPrice ?? "Soon")
                                                .font(.caption2.weight(.semibold)).foregroundStyle(.white)
                                                .padding(.horizontal, 6).padding(.vertical, 2)
                                                .background(Theme.ink, in: Capsule())
                                                .offset(y: 6)
                                        }
                                    }
                            }
                            .accessibilityLabel(shop.owns(id) ? "\(id) stamp" : "\(id) stamp, buy for \(shop.products[id]?.displayPrice ?? "a small price")")
                            .accessibilityAddTraits(id == stamp ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, 2).padding(.vertical, 8)
                }
            }

            if name.trimmingCharacters(in: .whitespaces).isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Theme.label("Sign it")
                    TextField("Your first name", text: $name)
                        .textContentType(.givenName)
                        .padding(12).background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(Theme.cardInk)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Theme.label("Place")
                TextField("City or place", text: $city)
                    .textContentType(.addressCity)
                    .font(.system(.body, design: .serif))
                    .padding(12).background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
                    .foregroundStyle(Theme.cardInk)
                    .accessibilityLabel("Place")
                Text("It goes on the postmark. A city, never an exact spot.").font(.footnote).foregroundStyle(Theme.muted)
            }

            VStack(alignment: .leading, spacing: 8) {
                Theme.label("How long it lasts")
                Picker("How long it lasts", selection: $days) {
                    Text("A day").tag(1)
                    Text("A week").tag(7)
                    Text("A month").tag(30)
                    Text("A year").tag(365)
                }
                .pickerStyle(.segmented)
                Text("Then the link stops working and the photos are deleted.").font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .foregroundStyle(Theme.ink)
    }

    /// Picking a stamp turns the card over and presses the stamp on. Paid stamps are bought first.
    private func pick(_ id: String) async {
        if !shop.owns(id) {
            guard shop.products[id] != nil else { return shopMessage = "This stamp isn’t for sale yet." }
            guard await shop.buy(id) else { return }
        }
        showCard += 1
        if !flipped {
            flipped = true
            try? await Task.sleep(for: .milliseconds(450))
        }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.55)) { stamp = id }
    }

    private func move(_ from: Int, to: Int) {
        withAnimation {
            photos.insert(photos.remove(at: from), at: to)
            images.insert(images.remove(at: from), at: to)
        }
        photosChanged = true
    }

    private func load(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        loading = true
        defer { loading = false }
        var out: [Data] = []
        var locations: [CLLocation] = []
        for item in items {
            guard let raw = try? await item.loadTransferable(type: Data.self) else { continue }
            if let l = Media.location(raw) { locations.append(l) }
            if let jpeg = await Task.detached(operation: { Media.jpeg(raw, maxPixel: 2048) }).value { out.append(jpeg) }
        }
        photos = out
        images = out.compactMap(UIImage.init(data:))
        photosChanged = true
        if city.isEmpty { city = await Media.commonCity(locations) ?? "" }
        if city.isEmpty, let here = await Here.shared.location() { city = await Media.city(here) ?? "" } // no place in the photos: where you are
    }

    /// Editing an existing card: start from what's on it.
    private func edit() {
        guard cardId == nil, let id, let card = store.card(id) else { return }
        cardId = id
        note = card.content.note
        lines = card.content.address ?? ""
        stamp = card.content.stamp
        city = card.content.city ?? ""
        days = card.content.days ?? 365
        photos = store.photoData(card)
        images = photos.compactMap(UIImage.init(data:))
    }

    private func address(skipNote: Bool = false) {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { showCard += 1; return flipped = true } // shows "Sign it"
        if note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !skipNote {
            showCard += 1
            flipped = true
            askNote = true
            return
        }
        var card = cardId.flatMap(store.card) ?? LocalCard(box: .desk, content: content, photoCount: photos.count)
        var before = card.content
        before.date = content.date
        if before != content || photosChanged { store.unpost(&card) } // changed before anyone got it: upload the new one
        card.content = content
        store.save(card, photos: photosChanged || cardId == nil ? photos : nil)
        cardId = card.id
        photosChanged = false
        onAddress(card.id)
    }
}

/// Who's it for? One row per person, each with how it's delivered (§5.2).
struct AddressView: View {
    let id: UUID
    let onEdit: () -> Void
    let onPost: () -> Void
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var card: LocalCard?
    @State private var choosing = false
    @State private var confirmThrow = false

    var body: some View {
        List {
            if let card {
                Section {
                    Button(action: onEdit) {
                        VStack(spacing: 10) {
                            CardView(content: card.content, photos: store.cover(card).map { [$0] } ?? [], flipped: .constant(false), tapToFlip: false, zoomable: false)
                                .frame(maxWidth: 220)
                                .allowsHitTesting(false)
                            Label("Edit the card", systemImage: "pencil").font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                    .disabled(card.recipients.contains(where: \.posted)) // someone has it already
                    .listRowBackground(Color.clear)
                }
                Section {
                    ForEach(Binding(get: { self.card?.recipients ?? [] }, set: { self.card?.recipients = $0 })) { $r in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                if r.contactId == nil {
                                    TextField("Name", text: $r.name)
                                } else {
                                    Text(r.name)
                                }
                                if let phone = r.phone { Text(phone).font(.caption).foregroundStyle(Theme.muted) }
                            }
                            Spacer()
                            Picker("How", selection: $r.channel) {
                                ForEach(Channel.allCases) { c in Label(c.label, systemImage: c.symbol).tag(c) }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .fixedSize()
                        }
                    }
                    .onDelete { self.card?.recipients.remove(atOffsets: $0) }
                    Button("Add from your address book", systemImage: "person.crop.circle.badge.plus") { choosing = true }
                    Button {
                        self.card?.recipients.append(Recipient(name: "A friend", channel: .link))
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Hand-deliver a link")
                                Text("Get a link and send it yourself, in any app").font(.caption).foregroundStyle(Theme.muted)
                            }
                        } icon: { Image(systemName: "link") }
                    }
                } header: {
                    Text("Who’s it for?").font(Theme.serif(.title3)).foregroundStyle(Theme.ink).textCase(nil)
                } footer: {
                    Text("Each person gets their own postcard, posted from your phone. Nothing goes out until you tap send.")
                }
                Section {
                    Button("Throw it away", systemImage: "trash", role: .destructive) { confirmThrow = true }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.paper.ignoresSafeArea())
        .navigationTitle("Address it")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button("Post it") { onPost() }
                .buttonStyle(AirmailButtonStyle())
                .disabled(card?.recipients.isEmpty != false)
                .opacity(card?.recipients.isEmpty != false ? 0.5 : 1)
                .padding(.horizontal, 20).padding(.vertical, 10)
        }
        .confirmationDialog("Throw this postcard away?", isPresented: $confirmThrow, titleVisibility: .visible) {
            Button("Throw it away", role: .destructive) {
                if let card { store.throwAway(card) }
                dismiss()
            }
        }
        .sheet(isPresented: $choosing) {
            AddressBookView(initial: Set(card?.recipients.compactMap(\.contactId) ?? [])) { added, removed in
                card?.recipients.removeAll { $0.contactId.map(removed.contains) ?? false }
                card?.recipients += added.map(Recipient.init)
            }
        }
        .onAppear { card = store.card(id) }
        .onChange(of: card) { _, new in
            guard var new, new != store.card(id) else { return }
            store.unpost(&new) // who it's for changed before anyone got it: upload again
            card = new
            store.save(new)
        }
    }
}

/// "Don't you want to write something?" in the card's own look instead of a system alert. A sheet, so it drags down to close.
private struct AskNote: View {
    let write: () -> Void
    let skip: () -> Void
    @State private var height: CGFloat = 300

    var body: some View {
        VStack(spacing: 14) {
            Theme.label("The back is blank")
            Text("Don’t you want to write something?")
                .font(Theme.serif(.title2)).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
            Text("A few words make it a postcard. The card is turned over, tap it to write.")
                .font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            Button("Write something", action: write).buttonStyle(AirmailButtonStyle()).padding(.top, 6)
            Button("Post it without a note", action: skip).font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink)
        }
        .padding(.horizontal, 24).padding(.top, 30).padding(.bottom, 12)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .presentationDetents([.height(height)])
        .presentationBackground(Theme.paper)
        .presentationCornerRadius(28)
    }
}
