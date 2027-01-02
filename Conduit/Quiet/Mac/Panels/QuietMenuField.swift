#if targetEnvironment(macCatalyst) || DEBUG
import SwiftUI

/// The field of the menu bar's window: upstream's composer, writing to the
/// chat on screen there.
struct QuietMenuField: View {
    @ObservedObject var model: QuietMenuChat
    let appState: AppState

    var body: some View {
        if let chat = model.chat, let place = model.place {
            // A chat read again after the line went is another copy, and a
            // composer listens to the one it was made with: words given back
            // to the new one never came into the old one's field.
            OneAtATime(id: [AnyHashable(place), AnyHashable(chat.sessionIDs), AnyHashable(ObjectIdentifier(chat.state))],
                       came: model.takeCursor) {
                ComposerBar(appState: appState, chat: model.composer(for: chat, at: place))
            }
        }
    }

    /// The next one comes once the last has gone: it puts its words away as
    /// it goes, and one there before that had the field as it was before them.
    private struct OneAtATime<Content: View>: View {
        let id: [AnyHashable]
        let came: () -> Void
        let content: () -> Content
        /// Nil while there is none.
        @State private var shown: [AnyHashable]?
        @State private var wanted = Wanted()
        @State private var height: CGFloat = 0

        private final class Wanted { var id: [AnyHashable] = [] }

        init(id: [AnyHashable], came: @escaping () -> Void, @ViewBuilder content: @escaping () -> Content) {
            self.id = id
            self.came = came
            self.content = content
            _shown = State(initialValue: id)
        }

        var body: some View {
            ZStack {
                if shown == id {
                    content().id(id)
                        .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
                        .onDisappear {
                            // A window put aside takes its field along, and
                            // brings the same one back.
                            Task { if wanted.id != shown { shown = nil } }
                        }
                } else {
                    Color.clear.frame(height: height)
                }
            }
            .onChange(of: id, initial: true) { wanted.id = id }
            .task(id: shown == nil) {
                guard shown == nil else { return }
                shown = id
                came()
            }
        }
    }
}
#endif
