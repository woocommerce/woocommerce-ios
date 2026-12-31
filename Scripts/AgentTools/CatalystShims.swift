// Members that Mac Catalyst marks unavailable. The app must still compile for local tests.
import AVFoundation
import PermissionKit
import UIKit
extension AVCaptureSession {
    var isMultitaskingCameraAccessSupported: Bool { false }
    var isMultitaskingCameraAccessEnabled: Bool { get { false } set {} }
}
extension UITextView {
    var textFormattingConfiguration: Never? { get { nil } set {} }
}
@available(iOS 26.2, macCatalyst 26.2, *)
extension AskCenter {
    // Stop the test. There is no system prompt to show.
    func ask<Question>(_ question: Question, in viewController: UIViewController) async throws { fatalError("PermissionKit has no Mac Catalyst build") }
}
let isRunningTests = true
