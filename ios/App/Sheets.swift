import ContactsUI
import MessageUI
import Messages
import UIKit
import UniformTypeIdentifiers

/// System sheets as async calls. Presented from the top view controller: SwiftUI-hosted
/// CNContactPickerViewController is known to dismiss itself, so we don't wrap these in representables.
final class Sheets: NSObject, CNContactPickerDelegate, MFMessageComposeViewControllerDelegate {
    static let shared = Sheets()
    private var contacts: CheckedContinuation<[CNContact], Never>?
    private var message: CheckedContinuation<Bool, Never>?

    private var top: UIViewController? {
        var vc = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.rootViewController
        while let presented = vc?.presentedViewController { vc = presented }
        return vc
    }

    /// The system contact picker: no Contacts permission prompt, we only get who was picked (§8.6).
    @MainActor func pickContacts() async -> [CNContact] {
        let picker = CNContactPickerViewController()
        picker.delegate = self
        return await withCheckedContinuation { contacts = $0; top?.present(picker, animated: true) }
    }

    func contactPicker(_ picker: CNContactPickerViewController, didSelect contacts: [CNContact]) {
        self.contacts?.resume(returning: contacts); self.contacts = nil
    }

    func contactPickerDidCancel(_ picker: CNContactPickerViewController) {
        contacts?.resume(returning: []); contacts = nil
    }

    /// One recipient, pre-filled. The user taps send; we only learn sent / cancelled (§8.1).
    @MainActor func compose(to phone: String?, body: String, gif: Data?, bubble: MSMessage?) async -> Bool {
        let vc = MFMessageComposeViewController()
        vc.messageComposeDelegate = self
        vc.recipients = phone.map { [$0] }
        vc.body = body
        if let bubble {
            vc.message = bubble
        } else if let gif, MFMessageComposeViewController.canSendAttachments() {
            vc.addAttachmentData(gif, typeIdentifier: UTType.gif.identifier, filename: "postcard.gif")
        }
        return await withCheckedContinuation { message = $0; top?.present(vc, animated: true) }
    }

    func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) {
        controller.dismiss(animated: true)
        message?.resume(returning: result == .sent); message = nil
    }

    @MainActor func share(_ items: [Any]) async -> Bool {
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        vc.popoverPresentationController?.sourceView = top?.view
        return await withCheckedContinuation { cont in
            var resumed = false
            vc.completionWithItemsHandler = { _, completed, _, _ in
                if !resumed { resumed = true; cont.resume(returning: completed) }
            }
            top?.present(vc, animated: true)
        }
    }

    /// The interactive bubble for friends we know have Postcard (§8.2). Others would only see the static fallback.
    static func bubble(link: URL, content: CardContent, image: UIImage?) -> MSMessage {
        let layout = MSMessageTemplateLayout()
        layout.image = image
        layout.caption = "A postcard from \(content.from)"
        let message = MSMessage()
        message.url = link
        message.summaryText = layout.caption
        message.layout = MSMessageLiveLayout(alternateLayout: layout)
        return message
    }

    /// wa.me needs an international number; for local numbers we let the user pick the chat in WhatsApp.
    static func whatsapp(phone: String?, text: String) -> URL {
        let digits = phone?.filter(\.isNumber) ?? ""
        let international = phone?.hasPrefix("+") == true ? digits : phone?.hasPrefix("00") == true ? String(digits.dropFirst(2)) : ""
        return URL(string: "https://wa.me/\(international)?text=\(text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")")!
    }
}
