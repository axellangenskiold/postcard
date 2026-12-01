import Contacts
import ContactsUI
import SwiftUI

/// Your address book, read on this phone only (nothing is uploaded). Search it, star favourites,
/// and the people you post to most show up under Favourites by themselves.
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
                    let learned = contacts.filter { !favourites.contains($0.identifier) && Memory.score($0.identifier) >= 1.5 }.sorted(by: often).prefix(8)
                    if !starred.isEmpty { Section("Favourites") { rows(starred) } }
                    if !learned.isEmpty { Section("You often post to") { rows(Array(learned)) } }
                    if starred.isEmpty && learned.isEmpty {
                        Text("Tap the star next to someone to keep them here. People you post to often show up here by themselves.")
                            .font(.footnote).foregroundStyle(Theme.muted).listRowBackground(Color.clear)
                    }
                } else {
                    Section { rows(contacts) }
                    moreAccess
                }
            }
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
            request.sortOrder = .userDefault
            var all: [CNContact] = []
            try? CNContactStore().enumerateContacts(with: request) { c, _ in if !c.givenName.isEmpty || !c.familyName.isEmpty || !c.phoneNumbers.isEmpty { all.append(c) } }
            return all
        }.value
        if favouritesOnly && !contacts.contains(where: { favourites.contains($0.identifier) || Memory.score($0.identifier) >= 1.5 }) { favouritesOnly = false }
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
