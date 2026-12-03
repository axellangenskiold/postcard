import AuthenticationServices
import SwiftUI

struct SignInView: View {
    @AppStorage("displayName") private var name = ""
    @Environment(\.colorScheme) private var scheme
    @State private var error: String?

    #if DEBUG
    /// Debug builds against the dev server on your Mac (simulator, or ./device.sh with a free Apple ID, which can't sign Sign in with Apple).
    private static let devServer = Config.api.scheme == "http"
    #else
    private static let devServer = false
    #endif

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            StampView(id: "airmail", width: 84)
            Text("Postcard").font(Theme.serif(.largeTitle))
            Text("No feed, no likes, no followers.\nJust postcards, posted to the people you care about.")
                .multilineTextAlignment(.center).foregroundStyle(Theme.muted)
            Spacer()
            VStack(alignment: .leading, spacing: 6) {
                Text("How do you sign your cards?").font(.subheadline.weight(.medium))
                TextField("Your first name", text: $name)
                    .textContentType(.givenName)
                    .padding(14).background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
                    .foregroundStyle(Theme.cardInk)
            }
            if Self.devServer {
                Button("Sign in for development") { Task { await devSignIn() } }.buttonStyle(AirmailButtonStyle())
            } else {
                SignInWithAppleButton(.continue) { $0.requestedScopes = [.fullName] } onCompletion: { result in
                    Task { await signIn(result) }
                }
                .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
                .frame(height: 52)
                .clipShape(Capsule())
            }
            if let error { Text(error).font(.footnote).foregroundStyle(Theme.red) }
            Text("We never see your contacts or your phone number.").font(.footnote).foregroundStyle(Theme.muted)
            Text((try? AttributedString(markdown: "By continuing you agree to the [Terms](\(Config.api.appending(path: "terms"))) and the [Privacy policy](\(Config.api.appending(path: "privacy"))).")) ?? "")
                .font(.footnote).foregroundStyle(Theme.muted).tint(Theme.ink).multilineTextAlignment(.center)
        }
        .foregroundStyle(Theme.ink)
        .padding(24)
        .background(Theme.paper.ignoresSafeArea())
    }

    private func signIn(_ result: Result<ASAuthorization, Error>) async {
        do {
            guard let credential = try result.get().credential as? ASAuthorizationAppleIDCredential,
                  let token = credential.identityToken.flatMap({ String(data: $0, encoding: .utf8) })
            else { return }
            if name.isEmpty { name = credential.fullName?.givenName ?? "" }
            let s: API.Session = try await API.call("POST", "v1/auth/apple", json: ["identityToken": token])
            API.session = s.session
        } catch ASAuthorizationError.canceled {
            // closed the sheet
        } catch { self.error = error.localizedDescription }
    }

    private func devSignIn() async {
        if name.isEmpty { name = "Dev" }
        do {
            let s: API.Session = try await API.call("POST", "v1/auth/dev", json: ["name": name])
            API.session = s.session
        } catch { self.error = error.localizedDescription }
    }
}

struct SettingsView: View {
    @AppStorage("displayName") private var name = ""
    @AppStorage("plainNotes") private var plain = false
    @Environment(Store.self) private var store
    @State private var confirmDelete = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                TextField("Your name", text: $name).textContentType(.givenName)
            } header: { Text("Signature") } footer: { Text("Your cards are signed “— \(name.isEmpty ? "you" : name)”.") }
            Section {
                Toggle("Plain handwriting", isOn: $plain)
            } footer: { Text("Shows notes in a plain font that’s easier to read.") }
            Section {
                Link("Terms", destination: Config.api.appending(path: "terms"))
                Link("Privacy", destination: Config.api.appending(path: "privacy"))
                Link("Contact us", destination: URL(string: "mailto:hello@example.com")!)
            }
            Section {
                Button("Sign out") { API.session = nil }
                Button("Delete account", role: .destructive) { confirmDelete = true }
            } footer: {
                if let error { Text(error).foregroundStyle(Theme.red) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.paper.ignoresSafeArea())
        .navigationTitle("Settings")
        .confirmationDialog("Delete your account?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete everything", role: .destructive) { Task { await deleteAccount() } }
        } message: {
            Text("This deletes every postcard you’ve posted, from our servers and this phone. Links you’ve sent stop working. It can’t be undone.")
        }
    }

    private func deleteAccount() async {
        do {
            let _: API.OK = try await API.call("DELETE", "v1/account")
            store.deleteAll()
            API.session = nil
        } catch { self.error = error.localizedDescription }
    }
}
