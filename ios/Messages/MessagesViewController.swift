import Messages
import SwiftUI

/// Renders postcards inside Messages: a flippable live bubble in the transcript (§8.2),
/// the full card when expanded.
final class MessagesViewController: MSMessagesAppViewController {
    private var host: UIViewController?

    override func willBecomeActive(with conversation: MSConversation) { show(conversation) }
    override func didTransition(to presentationStyle: MSMessagesAppPresentationStyle) { activeConversation.map(show) }

    override func contentSizeThatFits(_ size: CGSize) -> CGSize {
        CGSize(width: size.width, height: size.width / 1.5)
    }

    private func show(_ conversation: MSConversation) {
        let token = conversation.selectedMessage?.url.flatMap(Remote.token)
        if let token { Config.rememberOpened(token) }
        let root: AnyView = switch (token, presentationStyle) {
        case (let token?, .transcript): AnyView(BubbleCard(token: token))
        case (let token?, _): AnyView(ViewerView(token: token))
        default: AnyView(ZStack {
            Theme.paper.ignoresSafeArea()
            EmptyNote(title: "Write a postcard", text: "Open Postcard to write one. Cards you post to friends on Postcard flip right here in the chat.")
        })
        }
        host?.willMove(toParent: nil); host?.view.removeFromSuperview(); host?.removeFromParent()
        let h = UIHostingController(rootView: root)
        h.view.backgroundColor = .clear
        addChild(h)
        h.view.frame = view.bounds
        h.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(h.view)
        h.didMove(toParent: self)
        host = h
    }
}

private struct BubbleCard: View {
    let token: String
    @State private var card: RemoteCard?
    @State private var photos: [UIImage] = []
    @State private var flipped = false

    var body: some View {
        Group {
            if let card { CardView(content: card.content, photos: photos, flipped: $flipped, zoomable: false) } else { Theme.card }
        }
        .task {
            card = try? await Remote.card(token)
            if let card { photos = await Remote.photos(card, thumbs: true) }
        }
    }
}
