import UIKit
import UniformTypeIdentifiers

/// iOS's own document picker, used instead of SwiftUI's `.fileImporter`.
/// `.fileImporter` can show the picker and then silently drop the chosen file
/// (especially when attached inside a List or next to other sheets).
/// `asCopy: true` makes iOS copy the file into the app first (downloading it from iCloud
/// if needed), so no security-scoped access or extra entitlements are required.
final class FilePicker: NSObject, UIDocumentPickerDelegate {
    static let shared = FilePicker()
    private var completion: (([URL]) -> Void)?

    #if TESTING
    /// In tests: the file "chosen" without opening the picker.
    static var testFile: URL?
    #endif

    func pick(_ types: [UTType] = [.item], completion: @escaping (URL) -> Void) {
        #if TESTING
        if let u = FilePicker.testFile { completion(u); return }
        #endif
        present(types, multiple: false) { urls in if let u = urls.first { completion(u) } }
    }

    /// Several files at once (tap "Select" in the picker, or long-press files).
    func pickMany(_ types: [UTType] = [.item], completion: @escaping ([URL]) -> Void) {
        present(types, multiple: true, completion: completion)
    }

    /// A folder (e.g. in iCloud Drive) the app may keep writing to.
    func pickFolder(completion: @escaping (URL) -> Void) {
        present([.folder], multiple: false, asCopy: false) { urls in if let u = urls.first { completion(u) } }
    }

    private func present(_ types: [UTType], multiple: Bool, asCopy: Bool = true, completion: @escaping ([URL]) -> Void) {
        guard let top = FilePicker.topController() else { return }
        self.completion = completion
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: asCopy)
        picker.delegate = self
        picker.allowsMultipleSelection = multiple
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
        guard !urls.isEmpty else { return }
        // Wait until the picker has fully gone, so the result alert can appear.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { done?(urls) }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        completion = nil
    }
}
