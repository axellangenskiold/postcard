import Contacts
import ContactsUI
import SwiftUI

/// Your address book, read on this phone only (nothing is uploaded). Search it, or jump by letter like Contacts.
/// Favourites: people you star, plus everyone you post a card to, the ones you post to most first.
struct AddressBookView: View {
    let initial: Set<String>                                    // contacts already on the card
    let onDone: (_ added: [CNContact], _ removed: Set<String>) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String>
    @State private var contacts: [CNContact] = []
    @State private var status = CNContactStore.authorizationStatus(for: .contacts)
    @State private var search = ""
    @State private var favouritesOnly: Bool
    @State private var favourites = Memory.favourites

    init(initial: Set<String>, onDone: @escaping ([CNContact], Set<String>) -> Void) {
        self.initial = initial
        self.onDone = onDone
        _selected = State(initialValue: initial)
        _favouritesOnly = State(initialValue: !Memory.favourites.isEmpty)
    }

    var body: some View {
        NavigationStack {
            List {
                if status == .denied || status == .restricted {
                    denied
                } else if !search.isEmpty {
                    Section { rows(contacts.filter { name($0).localizedStandardContains(search) }) }
                    moreAccess
                } else if favouritesOnly {
                    let starred = contacts.filter { favourites.contains($0.identifier) }.sorted(by: often)
                    if starred.isEmpty {
                        Text("Tap the star next to someone to keep them here. Everyone you post a card to is added by itself.")
                            .font(.footnote).foregroundStyle(Theme.muted).listRowBackground(Color.clear)
                    } else {
                        Section { rows(starred) }
                    }
                } else {
                    ForEach(letters, id: \.0) { letter, people in
                        Section(letter) { rows(people) }.indexLabel(letter)
                    }
                    moreAccess
                }
            }
            .showIndex()
            .scrollContentBackground(.hidden)
            .background(Theme.paper.ignoresSafeArea())
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search your address book")
            .searchPresentationToolbarBehavior(.avoidHidingContent) // keep Done while searching
            .safeAreaInset(edge: .top) {
                if search.isEmpty {
                    Picker("Show", selection: $favouritesOnly) {
                        Text("Favourites").tag(true)
                        Text("Everyone").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 20).padding(.bottom, 6)
                }
            }
            .navigationTitle("Who’s it for?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onDone(contacts.filter { selected.contains($0.identifier) && !initial.contains($0.identifier) },
                               contacts.isEmpty ? [] : initial.subtracting(selected))
                        dismiss()
                    }
                }
            }
            .task { await load() }
        }
        .tint(Theme.ink)
    }

    @ViewBuilder private func rows(_ list: [CNContact]) -> some View {
        ForEach(list, id: \.identifier) { c in
            let id = c.identifier, on = selected.contains(id), star = favourites.contains(id)
            HStack(spacing: 12) {
                Button {
                    if on { selected.remove(id) } else { selected.insert(id) }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: on ? "checkmark.circle.fill" : "circle")
                            .font(.title3).foregroundStyle(on ? Theme.red : Theme.muted)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(name(c)).foregroundStyle(Theme.ink)
                            if let p = phone(c) { Text(p).font(.caption).foregroundStyle(Theme.muted) }
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                Button {
                    if star { favourites.remove(id) } else { favourites.insert(id) }
                    Memory.favourites = favourites
                } label: {
                    Image(systemName: star ? "star.fill" : "star").foregroundStyle(star ? Theme.red : Theme.muted)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(star ? "Remove \(name(c)) from favourites" : "Add \(name(c)) to favourites")
            }
            .listRowBackground(Theme.surface)
        }
    }

    /// With limited access (iOS 18), search can still find people you haven't shared with Postcard yet.
    @ViewBuilder private var moreAccess: some View {
        if #available(iOS 18.0, *), status == .limited {
            Section {
                ContactAccessButton(queryString: search) { _ in Task { await load() } }
            } footer: {
                Text("Postcard only sees the contacts you’ve shared with it.")
            }
        }
    }

    private var denied: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Postcard can’t see your contacts").font(.headline)
            Text("Allow it in Settings to search them here. They never leave your phone. Or pick people one by one instead.")
                .font(.subheadline).foregroundStyle(Theme.muted)
            Button("Open Settings") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
            Button("Pick from the address book") {
                Task {
                    let picked = await Sheets.shared.pickContacts()
                    onDone(picked.filter { !initial.contains($0.identifier) }, [])
                    dismiss()
                }
            }
        }
        .buttonStyle(.borderless)
        .listRowBackground(Color.clear)
    }

    private func load() async {
        if status == .notDetermined {
            _ = try? await CNContactStore().requestAccess(for: .contacts)
            status = CNContactStore.authorizationStatus(for: .contacts)
        }
        guard status != .denied, status != .restricted, status != .notDetermined else { return }
        contacts = await Task.detached {
            let request = CNContactFetchRequest(keysToFetch: [CNContactFormatter.descriptorForRequiredKeys(for: .fullName), CNContactPhoneNumbersKey as CNKeyDescriptor])
            var all: [CNContact] = []
            try? CNContactStore().enumerateContacts(with: request) { c, _ in if !c.givenName.isEmpty || !c.familyName.isEmpty || !c.phoneNumbers.isEmpty { all.append(c) } }
            return all.map { (CNContactFormatter.string(from: $0, style: .fullName) ?? $0.phoneNumbers.first?.value.stringValue ?? "", $0) }
                .sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
                .map(\.1)
        }.value
        if favouritesOnly && !contacts.contains(where: { favourites.contains($0.identifier) }) { favouritesOnly = false }
    }

    /// Everyone, A to Z in sections by first letter ("#" for the rest, last), like Contacts.
    private var letters: [(String, [CNContact])] {
        let groups = Dictionary(grouping: contacts) { c -> String in
            let first = name(c).prefix(1).uppercased()
            return first.first?.isLetter == true ? first : "#"
        }
        return groups.sorted { a, b in a.key == "#" ? false : b.key == "#" ? true : a.key.localizedStandardCompare(b.key) == .orderedAscending }
    }

    private func often(_ a: CNContact, _ b: CNContact) -> Bool { Memory.score(a.identifier) > Memory.score(b.identifier) }
    private func name(_ c: CNContact) -> String { CNContactFormatter.string(from: c, style: .fullName) ?? c.phoneNumbers.first?.value.stringValue ?? "" }
    private func phone(_ c: CNContact) -> String? { Recipient.mobile(c) }
}

extension Recipient {
    /// The number to post to: mobile first.
    static func mobile(_ c: CNContact) -> String? {
        (c.phoneNumbers.first { [CNLabelPhoneNumberMobile, CNLabelPhoneNumberiPhone].contains($0.label ?? "") } ?? c.phoneNumbers.first)?.value.stringValue
    }

    init(_ c: CNContact) {
        let phone = Recipient.mobile(c)
        let name = c.givenName.isEmpty ? (CNContactFormatter.string(from: c, style: .fullName) ?? "A friend") : c.givenName
        self.init(contactId: c.identifier, name: name, phone: phone, channel: Memory.channel(for: c.identifier) ?? (phone == nil ? .link : .messages))
    }
}

// The A–Z index down the side is iOS 26's own; older iOS gets the letter sections without it.
private extension View {
    @ViewBuilder func indexLabel(_ letter: String) -> some View {
        if #available(iOS 26, *) { sectionIndexLabel(letter) } else { self }
    }

    @ViewBuilder func showIndex() -> some View {
        if #available(iOS 26, *) { listSectionIndexVisibility(.visible) } else { self }
    }
}
