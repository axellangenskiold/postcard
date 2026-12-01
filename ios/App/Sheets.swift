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
        vc.recipients = Phone.international(phone).map { [$0] }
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

    /// wa.me needs an international number; when we can't tell the country, the user picks the chat in WhatsApp.
    static func whatsapp(phone: String?, text: String) -> URL {
        let international = Phone.international(phone).flatMap { $0.hasPrefix("+") ? $0.filter(\.isNumber) : nil } ?? ""
        return URL(string: "https://wa.me/\(international)?text=\(text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")")!
    }
}

/// Phone numbers in international form ("070-123 45 67" → "+46701234567"), so Messages can find the
/// person's iMessage and wa.me can open their chat. Local numbers get this phone's country code.
enum Phone {
    // ponytail: calling codes for the most common countries; numbers from elsewhere pass through unchanged.
    static let codes: [String: String] = [
        "SE": "46", "NO": "47", "DK": "45", "FI": "358", "IS": "354", "DE": "49", "AT": "43", "CH": "41", "NL": "31", "BE": "32",
        "LU": "352", "FR": "33", "ES": "34", "PT": "351", "IT": "39", "GB": "44", "IE": "353", "PL": "48", "CZ": "420", "SK": "421",
        "HU": "36", "RO": "40", "BG": "359", "GR": "30", "HR": "385", "SI": "386", "RS": "381", "EE": "372", "LV": "371", "LT": "370",
        "UA": "380", "TR": "90", "US": "1", "CA": "1", "MX": "52", "BR": "55", "AR": "54", "CL": "56", "CO": "57", "PE": "51",
        "AU": "61", "NZ": "64", "JP": "81", "KR": "82", "CN": "86", "HK": "852", "TW": "886", "SG": "65", "MY": "60", "TH": "66",
        "VN": "84", "PH": "63", "ID": "62", "IN": "91", "PK": "92", "AE": "971", "SA": "966", "IL": "972", "EG": "20", "ZA": "27",
        "NG": "234", "KE": "254", "MA": "212",
    ]

    static func international(_ phone: String?, region: String? = Locale.current.region?.identifier) -> String? {
        guard let phone else { return nil }
        var digits = phone.filter { $0.isNumber || $0 == "+" }
        if digits.hasPrefix("+") { return digits }
        if digits.hasPrefix("00") { return "+" + digits.dropFirst(2) }
        guard let region, let code = codes[region], !digits.isEmpty else { return phone }
        if code == "1" { return digits.count == 11 && digits.hasPrefix("1") ? "+" + digits : "+1" + digits }
        if digits.hasPrefix("0") && region != "IT" { digits.removeFirst() } // the trunk 0 goes; Italy keeps it
        return "+" + code + digits
    }

    #if DEBUG
    /// Runs once at launch in debug builds.
    static func check() {
        assert(international("070-123 45 67", region: "SE") == "+46701234567")
        assert(international("+46 70 123 45 67", region: "US") == "+46701234567")
        assert(international("0046 70 123", region: "SE") == "+4670123")
        assert(international("(555) 564-8583", region: "US") == "+15555648583")
        assert(international("06 12 34 56 78", region: "ZZ") == "06 12 34 56 78")
    }
    #endif
}
