import ImageIO
import SwiftUI
import UIKit
import WidgetKit

/// Quiet's colors for the widgets, which don't have the app's assets.
enum QuietWidgetStyle {
    static let accent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.42, green: 0.61, blue: 0.96, alpha: 1)
            : UIColor(red: 0.16, green: 0.38, blue: 0.80, alpha: 1)
    })
    /// Behind a round button or a face with no picture.
    static let fill = Color(uiColor: .secondarySystemFill)

    /// The system's plain grey: light on a light phone, dark on a dark one.
    static func grey(_ scheme: ColorScheme) -> Color {
        Color(uiColor: UIColor.secondarySystemBackground.resolvedColor(
            with: UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light)
        ))
    }
}

/// An agent's face in a circle: its picture, from the copies the app leaves
/// for notifications, or the face the app draws. Its first letter until then.
struct QuietWidgetFace: View {
    let profile: String?
    let dashboardID: String?
    let name: String
    let size: CGFloat

    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.displayScale) private var displayScale

    private var picture: UIImage? {
        (NotificationAvatars.picture(profile: profile, dashboardID: dashboardID)
            ?? NotificationAvatars.picture(profile: profile, dashboardID: dashboardID, root: QuietWidgetData.faces)).flatMap { Self.fitted($0, to: size, scale: displayScale) }
    }

    /// No more pixels than are drawn: the Dynamic Island leaves out a picture
    /// larger than its place, and the circle stays empty.
    static func fitted(_ data: Data, to size: CGFloat, scale: CGFloat) -> UIImage? {
        let scale = max(1, scale)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, Int((size * scale).rounded(.down))),
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image, scale: scale, orientation: .up)
    }

    var body: some View {
        Group {
            if let image = picture {
                Image(uiImage: image)
                    .resizable()
                    .widgetAccentedRenderingMode(renderingMode == .accented ? .accentedDesaturated : .fullColor)
                    .scaledToFill()
            } else {
                Text(verbatim: String(name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased())
                    .font(.system(size: size * 0.42, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .background(QuietWidgetStyle.fill)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}
