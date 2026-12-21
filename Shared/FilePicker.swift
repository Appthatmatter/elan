import UIKit
import UniformTypeIdentifiers

/// iOS's own document picker, used instead of SwiftUI's `.fileImporter`.
/// `.fileImporter` can show the picker and then silently drop the chosen file
/// (especially when attached inside a List or next to other sheets).
/// `asCopy: true` makes iOS copy the file into the app first (downloading it from iCloud
/// if needed), so no security-scoped access or extra entitlements are required.
final class FilePicker: NSObject, UIDocumentPickerDelegate {
    static let shared = FilePicker()
    private var completion: ((URL) -> Void)?

    func pick(_ types: [UTType] = [.item], completion: @escaping (URL) -> Void) {
        guard let top = FilePicker.topController() else { return }
        self.completion = completion
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        top.present(picker, animated: true)
    }

    static func topController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap { $0.windows }
        var top = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        let done = completion
        completion = nil
        guard let url = urls.first else { return }
        // Wait until the picker has fully gone, so the result alert can appear.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { done?(url) }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        completion = nil
    }
}
