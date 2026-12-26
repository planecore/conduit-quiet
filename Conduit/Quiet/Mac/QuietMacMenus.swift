#if targetEnvironment(macCatalyst)
import UIKit

extension ConduitAppDelegate {
    /// The system offers Duplicate, Move, Rename and Export in every File
    /// menu. The chats aren't files. Its Find takes ⌘F, which searches the
    /// chats here (`QuietMacCommands`).
    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard builder.system == .main else { return }
        builder.remove(menu: .document)
        builder.remove(menu: .format)
        builder.remove(menu: .find)
    }
}
#endif
