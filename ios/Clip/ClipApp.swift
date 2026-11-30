import StoreKit
import SwiftUI

/// View a postcard without installing anything (§8.3): fetch → arrive → flip → "Get Postcard".
@main
struct PostcardClip: App {
    @State private var token: String?
    @State private var showStore = false

    var body: some Scene {
        WindowGroup {
            ZStack(alignment: .bottom) {
                if let token {
                    ViewerView(token: token)
                } else {
                    Theme.paper.ignoresSafeArea()
                    EmptyNote(title: "Postcard", text: "Open a postcard link to see it here.").frame(maxHeight: .infinity)
                }
                Button("Get Postcard") { showStore = true }
                    .buttonStyle(AirmailButtonStyle())
                    .padding(.horizontal, 40).padding(.bottom, 8)
            }
            .appStoreOverlay(isPresented: $showStore) { SKOverlay.AppClipConfiguration(position: .bottom) }
            .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                guard let t = activity.webpageURL.flatMap(Remote.token) else { return }
                token = t
                Config.rememberOpened(t) // the full app claims it into the mailbox after install (§18)
            }
        }
    }
}
