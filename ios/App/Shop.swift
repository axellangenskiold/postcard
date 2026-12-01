import StoreKit

/// Paid stamps: one non-consumable product each ("stamp.<id>"), priced in App Store Connect
/// (Postcard.storekit mirrors them for testing in Xcode).
@MainActor @Observable final class StampShop {
    static let shared = StampShop()
    private(set) var products: [String: Product] = [:] // stamp id → product
    private(set) var owned: Set<String> = []

    func owns(_ stamp: String) -> Bool { !Stamps.paid.contains(stamp) || owned.contains(stamp) }

    /// Prices and what you already own. Then keeps listening for purchases made elsewhere (another device, Ask to Buy).
    func start() async {
        if let list = try? await Product.products(for: Stamps.paid.map { "stamp.\($0)" }) {
            products = Dictionary(uniqueKeysWithValues: list.map { (String($0.id.dropFirst(6)), $0) })
        }
        for await result in Transaction.currentEntitlements { await unlock(result) }
        for await result in Transaction.updates { await unlock(result, finish: true) }
    }

    /// True when you own the stamp afterwards.
    func buy(_ stamp: String) async -> Bool {
        guard let product = products[stamp], case .success(let result)? = try? await product.purchase() else { return false }
        await unlock(result, finish: true)
        return owned.contains(stamp)
    }

    private func unlock(_ result: VerificationResult<Transaction>, finish: Bool = false) async {
        guard case .verified(let t) = result else { return }
        if t.revocationDate == nil, t.productID.hasPrefix("stamp.") { owned.insert(String(t.productID.dropFirst(6))) }
        if finish { await t.finish() }
    }
}
