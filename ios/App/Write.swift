import Contacts
import PhotosUI
import SwiftUI

/// Write a postcard: photos on the front, a note on the back, a stamp and a postmark city (§5.1).
struct WriteView: View {
    let onAddress: (UUID) -> Void
    @Environment(Store.self) private var store
    @AppStorage("displayName") private var name = ""
    @State private var picked: [PhotosPickerItem] = []
    @State private var photos: [Data] = []
    @State private var images: [UIImage] = []
    @State private var note = ""
    @State private var stamp = Stamps.seasonal()
    @State private var city = ""
    @State private var flipped = false
    @State private var loading = false

    private var content: CardContent {
        CardContent(from: name, note: note, stamp: stamp, city: city.isEmpty ? nil : city, date: .now)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                CardView(content: content, photos: images, flipped: $flipped, note: $note, tapToFlip: false)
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

                if flipped { back } else { front }
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.paper.ignoresSafeArea())
        .navigationTitle(flipped ? "Write on the back" : "Write a postcard")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 12) {
                Button { flipped.toggle() } label: {
                    Label(flipped ? "Photos" : "Back", systemImage: "arrow.trianglehead.2.clockwise.rotate.90")
                        .padding(.vertical, 15).padding(.horizontal, 18)
                        .background(Theme.card, in: Capsule())
                        .foregroundStyle(Theme.cardInk)
                }
                .accessibilityLabel(flipped ? "Turn to the photos" : "Turn over to write on the back")
                Button("Address it") { address() }
                    .buttonStyle(AirmailButtonStyle())
                    .disabled(images.isEmpty)
                    .opacity(images.isEmpty ? 0.5 : 1)
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
            .background(Theme.paper.opacity(0.95))
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
            }
        }
        .onChange(of: picked) { _, items in Task { await load(items) } }
        .sensoryFeedback(.impact(weight: .light), trigger: images.count)
    }

    private var front: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !images.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(images.indices, id: \.self) { i in
                            Image(uiImage: images[i]).resizable().scaledToFill()
                                .frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(alignment: .bottom) {
                                    if i == 0 { Text("Cover").font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2).background(.ultraThinMaterial, in: Capsule()).padding(4) }
                                }
                                .draggable(String(i)) { Image(uiImage: images[i]).resizable().scaledToFill().frame(width: 64, height: 64) }
                                .dropDestination(for: String.self) { items, _ in
                                    guard let from = items.first.flatMap(Int.init), from != i else { return false }
                                    move(from, to: i)
                                    return true
                                }
                                .contextMenu {
                                    Button("Make it the cover", systemImage: "star") { move(i, to: 0) }
                                    Button("Remove", systemImage: "trash", role: .destructive) { photos.remove(at: i); images.remove(at: i) }
                                }
                                .accessibilityLabel(i == 0 ? "Cover photo" : "Photo \(i + 1)")
                        }
                    }
                }
                Text("Drag to reorder. The first photo is the cover.").font(.footnote).foregroundStyle(Theme.muted)
            }
            PhotosPicker(selection: $picked, maxSelectionCount: 10, matching: .images) {
                Label(images.isEmpty ? "Choose photos" : "Choose different photos", systemImage: "photo.on.rectangle")
            }
            .foregroundStyle(Theme.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var back: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(note.count > 300 ? "A little long for a postcard" : "Short and sweet, like a real postcard")
                Spacer()
                Text("\(note.count)/300").monospacedDigit()
            }
            .font(.footnote).foregroundStyle(note.count > 300 ? Theme.red : Theme.muted)

            VStack(alignment: .leading, spacing: 10) {
                Text("Add a stamp").font(.subheadline.weight(.medium))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(Stamps.all, id: \.self) { id in
                            Button { stamp = id } label: {
                                StampView(id: id, width: 46)
                                    .padding(6)
                                    .background(RoundedRectangle(cornerRadius: 8).stroke(id == stamp ? Theme.red : .clear, lineWidth: 2))
                            }
                            .accessibilityLabel("\(id) stamp")
                            .accessibilityAddTraits(id == stamp ? .isSelected : [])
                        }
                    }
                    .padding(2)
                }
            }
            .sensoryFeedback(.impact(weight: .heavy), trigger: stamp) // the thunk (§4.1)

            if name.trimmingCharacters(in: .whitespaces).isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Sign it").font(.subheadline.weight(.medium))
                    TextField("Your first name", text: $name)
                        .textContentType(.givenName)
                        .padding(12).background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(Theme.cardInk)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Postmark").font(.subheadline.weight(.medium))
                TextField("City (optional)", text: $city)
                    .textContentType(.addressCity)
                    .padding(12).background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
                    .foregroundStyle(Theme.cardInk)
                Text("City only, never an exact place.").font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .foregroundStyle(Theme.ink)
    }

    private func move(_ from: Int, to: Int) {
        withAnimation {
            photos.insert(photos.remove(at: from), at: to)
            images.insert(images.remove(at: from), at: to)
        }
    }

    private func load(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        loading = true
        defer { loading = false }
        var out: [Data] = []
        var location: CLLocation?
        for item in items {
            guard let raw = try? await item.loadTransferable(type: Data.self) else { continue }
            location = location ?? Media.location(raw)
            if let jpeg = await Task.detached(operation: { Media.jpeg(raw, maxPixel: 2048) }).value { out.append(jpeg) }
        }
        photos = out
        images = out.compactMap(UIImage.init(data:))
        if city.isEmpty, let location, let found = await Media.city(location) { city = found }
    }

    private func address() {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return flipped = true } // shows "Sign it"
        let card = LocalCard(box: .desk, content: content, photoCount: photos.count)
        store.save(card, photos: photos)
        onAddress(card.id)
    }
}

/// Who's it for? One row per person, each with how it's delivered (§5.2).
struct AddressView: View {
    let id: UUID
    let onPost: () -> Void
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var card: LocalCard?

    var body: some View {
        List {
            if let card {
                Section {
                    CardView(content: card.content, photos: store.cover(card).map { [$0] } ?? [], flipped: .constant(false), tapToFlip: false)
                        .frame(maxWidth: 220).frame(maxWidth: .infinity)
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
                    Button("Add from your address book", systemImage: "person.crop.circle.badge.plus") { Task { await addContacts() } }
                    Button("Hand-deliver a link", systemImage: "link") {
                        self.card?.recipients.append(Recipient(name: "A friend", channel: .link))
                    }
                } header: {
                    Text("Who’s it for?").font(Theme.serif(.title3)).foregroundStyle(Theme.ink).textCase(nil)
                } footer: {
                    Text("Each person gets their own postcard, posted from your phone. Nothing goes out until you tap send.")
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
        .toolbar {
            Menu {
                Button("Throw it away", systemImage: "trash", role: .destructive) {
                    if let card { store.delete(card) }
                    dismiss()
                }
            } label: { Image(systemName: "ellipsis.circle") }
        }
        .onAppear { card = store.card(id) }
        .onChange(of: card) { _, card in if let card { store.save(card) } }
    }

    private func addContacts() async {
        for c in await Sheets.shared.pickContacts() where card?.recipients.contains(where: { $0.contactId == c.identifier }) == false {
            let mobile = c.phoneNumbers.first { [CNLabelPhoneNumberMobile, CNLabelPhoneNumberiPhone].contains($0.label ?? "") } ?? c.phoneNumbers.first
            let phone = mobile?.value.stringValue
            let name = c.givenName.isEmpty ? (CNContactFormatter.string(from: c, style: .fullName) ?? "A friend") : c.givenName
            card?.recipients.append(Recipient(contactId: c.identifier, name: name, phone: phone,
                                              channel: Memory.channel(for: c.identifier) ?? (phone == nil ? .link : .messages)))
        }
    }
}
