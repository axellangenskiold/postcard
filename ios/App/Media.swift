import CoreLocation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// All heavy lifting happens on the phone (§15): resize, strip metadata, render the GIF and preview image.
enum Media {
    /// Downscales and re-encodes as JPEG. Re-encoding from pixels drops all EXIF/GPS/device metadata.
    static func jpeg(_ data: Data, maxPixel: Int, quality: Double = 0.8) -> Data? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixel,
              ] as CFDictionary)
        else { return nil }
        return encode(image, quality: quality)
    }

    static func encode(_ image: CGImage, quality: Double = 0.8) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }

    /// Where the photo was taken, read before the metadata is stripped. Only used to suggest a postmark city.
    static func location(_ data: Data) -> CLLocation? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any],
              var lat = gps[kCGImagePropertyGPSLatitude] as? Double,
              var lon = gps[kCGImagePropertyGPSLongitude] as? Double
        else { return nil }
        if gps[kCGImagePropertyGPSLatitudeRef] as? String == "S" { lat = -lat }
        if gps[kCGImagePropertyGPSLongitudeRef] as? String == "W" { lon = -lon }
        return CLLocation(latitude: lat, longitude: lon)
    }

    static func city(_ location: CLLocation) async -> String? {
        try? await CLGeocoder().reverseGeocodeLocation(location).first?.locality
    }

    /// Where most of the photos were taken: group them by roughly 10 km, name the biggest group's city.
    static func commonCity(_ locations: [CLLocation]) async -> String? {
        let groups = Dictionary(grouping: locations) { "\(($0.coordinate.latitude * 10).rounded()),\(($0.coordinate.longitude * 10).rounded())" }
        guard let biggest = groups.values.max(by: { $0.count < $1.count })?.first else { return nil }
        return await city(biggest)
    }

    // MARK: - The little card that plays in the chat (§15.2)

    /// ≤ 600 KB, 480 px wide, loops. Opens on the whole collage, then holds on each photo with a short crossfade between them.
    @MainActor static func gif(_ content: CardContent, photos: [UIImage]) -> Data {
        let shown = Array(photos.prefix(4))
        var frames: [(CGImage, Double)] = []
        var crossfades = shown.count > 1
        func render() -> Data {
            frames = photos.count > 1 ? [(frame(CollageFrame(content: content, photos: photos)), 2.5)] : []
            for (i, photo) in shown.enumerated() {
                frames.append((frame(GIFFrame(content: content, photo: photo, next: nil, t: 0)), shown.count > 1 ? 1.5 : 10))
                if crossfades {
                    let next = shown[(i + 1) % shown.count]
                    for t in [0.33, 0.66] { frames.append((frame(GIFFrame(content: content, photo: photo, next: next, t: t)), 0.08)) }
                }
            }
            let out = NSMutableData()
            let dest = CGImageDestinationCreateWithData(out, UTType.gif.identifier as CFString, frames.count, nil)!
            CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
            for (image, delay) in frames {
                CGImageDestinationAddImage(dest, image, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary)
            }
            CGImageDestinationFinalize(dest)
            return out as Data
        }
        var data = render()
        if data.count > 600_000 && crossfades { crossfades = false; data = render() } // drop frames before resolution
        return data
    }

    @MainActor private static func frame(_ view: some View) -> CGImage {
        let r = ImageRenderer(content: view)
        r.scale = 1
        r.isOpaque = true // an alpha channel turns into stray transparent pixels in the GIF palette
        return r.cgImage!
    }

    /// 1200×630 link preview for WhatsApp and friends (§15.3).
    @MainActor static func preview(_ content: CardContent, photos: [UIImage]) -> Data {
        let r = ImageRenderer(content: PreviewImage(content: content, photos: photos))
        r.scale = 1
        r.isOpaque = true
        return encode(r.cgImage!, quality: 0.82) ?? Data()
    }
}

/// One GIF frame: the card front as a print with a white border and the stamp in the corner.
/// (No postmark here: ink over a photo is illegible. It lives on the back.)
private struct GIFFrame: View {
    let content: CardContent
    let photo: UIImage
    let next: UIImage?
    let t: Double

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Theme.card
            ZStack {
                Image(uiImage: photo).resizable().scaledToFill()
                if let next { Image(uiImage: next).resizable().scaledToFill().opacity(t) }
            }
            .frame(width: 456, height: 296)
            .clipped()
            .padding(12)
            StampView(id: content.stamp, width: 62).padding(.top, 20).padding(.trailing, 22)
        }
        .frame(width: 480, height: 320)
        .environment(\.colorScheme, .light)
    }
}

/// The GIF's first frame: the whole card front, as the collage.
private struct CollageFrame: View {
    let content: CardContent
    let photos: [UIImage]

    var body: some View {
        CardFront(photos: photos, width: 480)
            .overlay(alignment: .topTrailing) { StampView(id: content.stamp, width: 62).padding(.top, 20).padding(.trailing, 22) }
            .frame(width: 480, height: 320)
            .environment(\.colorScheme, .light)
    }
}

private struct PreviewImage: View {
    let content: CardContent
    let photos: [UIImage]

    var body: some View {
        VStack(spacing: 18) {
            ZStack(alignment: .topTrailing) {
                Theme.card
                CardFront(photos: photos, width: 646)
                StampView(id: content.stamp, width: 86).padding(.top, 26).padding(.trailing, 28)
            }
            .frame(width: 646, height: 424)
            .shadow(color: .black.opacity(0.22), radius: 16, y: 10)
            .rotationEffect(.degrees(-2))
            Text("A postcard from \(content.from)")
                .font(.system(size: 46, weight: .semibold, design: .serif))
                .foregroundStyle(Color(hex: 0x1E2838))
        }
        .frame(width: 1200, height: 630)
        .background(Color(hex: 0xF4EEE3))
        .environment(\.colorScheme, .light)
    }
}

/// One rough fix of where you are, for the postmark when the photos don't say. Asks the first time it's needed.
@MainActor final class Here: NSObject, CLLocationManagerDelegate {
    static let shared = Here()
    private let manager = CLLocationManager()
    private var waiting: CheckedContinuation<CLLocation?, Never>?

    func location() async -> CLLocation? {
        guard waiting == nil else { return nil }
        return await withCheckedContinuation { c in
            waiting = c
            manager.desiredAccuracy = kCLLocationAccuracyKilometer
            manager.delegate = self
            check()
        }
    }

    private func check() {
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
        default: finish(nil) // said no: leave the place blank
        }
    }

    private func finish(_ location: CLLocation?) {
        waiting?.resume(returning: location)
        waiting = nil
    }

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        Task { @MainActor in if waiting != nil, manager.authorizationStatus != .notDetermined { check() } }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let last = locations.last
        Task { @MainActor in finish(last) }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in finish(nil) }
    }
}
