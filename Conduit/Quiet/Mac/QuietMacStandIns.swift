#if targetEnvironment(macCatalyst)
import CoreLocation
import SwiftUI
import UIKit
import Vision

// What upstream uses and Catalyst has no version of. Upstream never reaches
// these on a Mac; they only have to be there for its files to build.

extension ProcessInfo {
    /// Upstream asks this wherever a Mac differs from an iPad: Return sends,
    /// tooltips, no Lock Screen cards. The system answers no in a Catalyst
    /// app, so the module answers for itself.
    @nonobjc var isiOSAppOnMac: Bool { true }
}

extension CLLocationManager {
    /// The iPhone's: it answers where it is while the app is closed.
    @nonobjc func startMonitoringLocationPushes(completion: ((Data?, (any Error)?) -> Void)?) {
        completion?(nil, CLError(.denied))
    }

    @nonobjc func stopMonitoringLocationPushes() {}
}

/// iOS's microphone picker. A Mac's is in System Settings and Control Center.
final class AVInputPickerInteraction: NSObject, UIInteraction {
    protocol Delegate: AnyObject {}

    weak var delegate: (any Delegate)?
    private(set) weak var view: UIView?
    let isPresented = false

    func present() {}
    func willMove(to view: UIView?) {}
    func didMove(to view: UIView?) { self.view = view }
}

extension View {
    /// iOS's "share more contacts" picker: a Mac app is allowed all or none.
    func contactAccessPicker(isPresented: Binding<Bool>, completion: @escaping ([String]) -> Void) -> some View { self }
}
/// VisionKit's live scanner. Unsupported here, so upstream's sheet says so and
/// a code or an address is typed or pasted.
final class DataScannerViewController: UIViewController {
    enum DataType {
        enum TextContentType { case URL }
        case codes([VNBarcodeSymbology]), words(TextContentType)
        static func barcode(symbologies: [VNBarcodeSymbology]) -> Self { .codes(symbologies) }
        static func text(textContentType: TextContentType) -> Self { .words(textContentType) }
    }

    enum QualityLevel { case balanced }

    static let isSupported = false
    static let isAvailable = false

    weak var delegate: (any DataScannerViewControllerDelegate)?
    let isScanning = false

    init(recognizedDataTypes: [DataType], qualityLevel: QualityLevel, recognizesMultipleItems: Bool,
         isHighFrameRateTrackingEnabled: Bool, isPinchToZoomEnabled: Bool, isGuidanceEnabled: Bool,
         isHighlightingEnabled: Bool) {
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    func startScanning() throws {}
    func stopScanning() {}
}

@MainActor protocol DataScannerViewControllerDelegate: AnyObject {}

enum RecognizedItem {
    struct Code { let payloadStringValue: String? }
    struct Words { let transcript: String }
    case barcode(Code), text(Words)
}
#endif
