import CarPlay
import UIKit

/// Quiet in the car: the agents' faces, a tap on one calls it, and under
/// them the chat to go on with. Jobs and the voice to use stay on the
/// iPhone.
@MainActor
enum QuietCar {
    struct Face: Equatable {
        /// Its place in the coordinator's list of agents.
        let index: Int
        let name: String
        let picture: CarPlayVoicePicture?
    }

    static let tabs: [CarPlayHomeTab] = [.talk, .chats]

    static func sections(
        faces: [Face],
        continuing chat: CarPlayChatRow?,
        shortcuts: [CarPlayShortcut],
        call: @escaping (Int) -> Void,
        handlers: CarPlayBrowseHandlers
    ) -> [CPListSection] {
        let faces = Array(faces.prefix(8))
        var sections = [CPListSection(items: rows(faces, call: call))]
        var items: [CPListItem] = []
        if let chat {
            items.append(item(chat.title, detail: AppLocalization.string("Continue"), symbol: chat.symbol) { handlers.openChat(chat) })
        }
        for (index, shortcut) in shortcuts.prefix(CarPlayPreferences.maximumShortcuts).enumerated() {
            items.append(item(shortcut.title, symbol: CarPlayBrowse.shortcutSymbol(at: index)) { handlers.runShortcut(shortcut) })
        }
        if !items.isEmpty { sections.append(CPListSection(items: items)) }
        return sections
    }

    private static func rows(_ faces: [Face], call: @escaping (Int) -> Void) -> [any CPListTemplateItem] {
        guard #available(iOS 26, *) else {
            return faces.map { face in
                let item = CPListItem(text: face.name, detailText: nil, image: QuietCarFaces.round(face, side: 44))
                item.handler = { _, completion in
                    CarPlayMainThread.run {
                        call(face.index)
                        completion()
                    }
                }
                return item
            }
        }
        let side = CPListImageRowItemRowElement.maximumImageSize.height
        let row = CPListImageRowItem(
            text: nil,
            elements: faces.map {
                CPListImageRowItemRowElement(image: QuietCarFaces.round($0, side: side > 0 ? side : 120), title: $0.name, subtitle: nil)
            },
            allowsMultipleLines: true
        )
        row.listImageRowHandler = { _, index, completion in
            CarPlayMainThread.run {
                if faces.indices.contains(index) { call(faces[index].index) }
                completion()
            }
        }
        return [row]
    }

    private static func item(_ title: String, detail: String? = nil, symbol: String, action: @escaping () -> Void) -> CPListItem {
        let item = CPListItem(text: title, detailText: detail, image: CarPlayBrowseTemplateFactory.symbolImage(symbol))
        item.handler = { _, completion in
            CarPlayMainThread.run {
                action()
                completion()
            }
        }
        return item
    }
}

/// The faces the car shows. A bot without a picture of its own gets its
/// drawn face, or its letter, as a file like the others': the car's screens
/// know a picture by its file.
@MainActor
enum QuietCarFaces {
    static func picture(of agent: CarPlayAgent, in appState: AppState) -> CarPlayVoicePicture? {
        let bot = agent.dashboardID == nil ? AppState.linkedBot(named: agent.profile, in: appState.shownBotRoster) : nil
        let name = CarPlayVoiceCoordinator.agentTitle(agent, in: appState)
        let face = bot?.faceLook
        let key = "\(name)|\(face.map { "\($0.hue)\($0.antenna)\($0.bolts)\($0.head)\($0.eyes)" } ?? "")|\(bot?.shownColor ?? "")"
        let hash = key.utf8.reduce(UInt64(5381)) { $0 &* 33 &+ UInt64($1) }
        let file = URL.cachesDirectory.appending(path: "car-face-\(hash).png")
        if let kept = CarPlayVoicePicture.at(file) { return kept }
        let image = face.flatMap { StarterFaces.image($0, color: bot?.shownColor) } ?? letter(name)
        try? image.pngData()?.write(to: file, options: .atomic)
        return .at(file)
    }

    private static let grey = UIColor(white: 0.24, alpha: 1)

    private static func letter(_ name: String) -> UIImage {
        let side: CGFloat = 256
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            grey.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            let text = String(name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased() as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: side * 0.5, weight: .semibold), .foregroundColor: UIColor.white,
            ]
            let size = text.size(withAttributes: attributes)
            text.draw(at: CGPoint(x: (side - size.width) / 2, y: (side - size.height) / 2), withAttributes: attributes)
        }
    }

    static func round(_ face: QuietCar.Face, side: CGFloat) -> UIImage {
        let photo = face.picture.flatMap { UIImage(contentsOfFile: $0.url.path) } ?? letter(face.name)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            draw(photo, in: CGRect(x: 0, y: 0, width: side, height: side), context.cgContext)
        }
    }

    /// Fills a circle, on grey: a picture can be see-through.
    private static func draw(_ photo: UIImage, in circle: CGRect, _ context: CGContext) {
        guard photo.size.width > 0, photo.size.height > 0 else { return }
        context.saveGState()
        context.addEllipse(in: circle)
        context.clip()
        grey.setFill()
        context.fill(circle)
        let fill = max(circle.width / photo.size.width, circle.height / photo.size.height)
        let size = CGSize(width: photo.size.width * fill, height: photo.size.height * fill)
        photo.draw(in: CGRect(x: circle.midX - size.width / 2, y: circle.midY - size.height / 2, width: size.width, height: size.height))
        context.restoreGState()
    }

    // MARK: The call

    private static let blue = UIColor(red: 0.27, green: 0.55, blue: 1, alpha: 1)

    /// The voice screen's picture: the face, and a ring that says what the
    /// call is doing. `phase` runs from 0 to 1.
    static func drawCall(_ state: CarPlayVoiceState, photo: UIImage, phase: CGFloat, side: CGFloat, in context: CGContext) {
        let swell = (sin(phase * 2 * .pi) + 1) / 2
        let center = CGPoint(x: side / 2, y: side / 2)
        let face = side * 0.42
        draw(photo, in: CGRect(x: center.x - face, y: center.y - face, width: face * 2, height: face * 2), context)
        let color: UIColor = switch state {
        case .ready: UIColor(white: 0.5, alpha: 1)
        case .error: .systemRed
        case .listening, .processing, .responding: blue
        }
        let width = side * (state == .responding ? 0.03 + 0.03 * swell : 0.035)
        let radius = side * 0.46
        context.setLineWidth(width)
        context.setLineCap(.round)
        context.setStrokeColor(color.withAlphaComponent(state == .listening ? 0.55 + 0.45 * swell : 1).cgColor)
        if state == .processing {
            let start = phase * 2 * .pi
            context.addArc(center: center, radius: radius, startAngle: start, endAngle: start + .pi * 0.7, clockwise: false)
        } else {
            context.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
        context.strokePath()
    }
}
