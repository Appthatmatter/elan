import SwiftUI
import Vision
import VisionKit

/// Photos of receipts, kept in the app's folder and read on the iPhone (nothing is sent anywhere).
enum Receipts {
    static var folder: URL {
        let u = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Receipts", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    static func store(_ image: UIImage) -> String? {
        let side = max(image.size.width, image.size.height), k = min(1, 1600 / max(1, side))
        let size = CGSize(width: image.size.width * k, height: image.size.height * k)
        let f = UIGraphicsImageRendererFormat(); f.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: f).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        guard let d = small.jpegData(compressionQuality: 0.6) else { return nil }
        let name = UUID().uuidString + ".jpg"
        return (try? d.write(to: folder.appendingPathComponent(name), options: .atomic)) != nil ? name : nil
    }

    struct Reading { var total: Int?; var store: String?; var date: Date? }

    static func read(_ image: UIImage) async -> Reading? {
        guard let cg = image.cgImage else { return nil }
        return await Task.detached(priority: .userInitiated) {
            let r = VNRecognizeTextRequest()
            r.recognitionLevel = .accurate
            r.usesLanguageCorrection = false
            try? VNImageRequestHandler(cgImage: cg, orientation: CGImagePropertyOrientation(image.imageOrientation)).perform([r])
            // Words on the same line come back separately: put them together again, top to bottom.
            let w = (r.results ?? []).compactMap { o in o.topCandidates(1).first.map { (text: $0.string, box: o.boundingBox) } }.sorted { $0.box.midY > $1.box.midY }
            var lines: [[(text: String, box: CGRect)]] = []
            for x in w { if let l = lines.last?.first, abs(l.box.midY - x.box.midY) < max(l.box.height, x.box.height) * 0.5 { lines[lines.count - 1].append(x) } else { lines.append([x]) } }
            return parse(lines.map { $0.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ") })
        }.value
    }

    static func parse(_ lines: [String]) -> Reading {
        var out = Reading()
        func amounts(_ s: String) -> [Int] {
            guard let re = try? NSRegularExpression(pattern: "(?<![0-9.,])[0-9]{1,3}(?:[, ]?[0-9]{3})*[.,][0-9]{2}(?![0-9])") else { return [] }
            return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { Range($0.range, in: s).flatMap { Importer.amount(String(s[$0]).replacingOccurrences(of: " ", with: "")) } }
        }
        let low = lines.map { $0.lowercased() }
        func find(_ yes: [String], _ no: [String]) -> Int? {
            for i in low.indices.reversed() where yes.contains(where: { low[i].contains($0) }) && !no.contains(where: { low[i].contains($0) }) {
                if let a = amounts(low[i]).max() { return a }
                if i + 1 < low.count, let a = amounts(low[i + 1]).max() { return a }
            }
            return nil
        }
        out.total = find(["grand total", "amount due", "total due", "balance due"], []) ?? find(["total"], ["sub", "tax", "saved", "savings", "discount", "items", "points"])
            ?? find(["visa", "mastercard", "debit", "interac"], ["change"]) ?? lines.flatMap(amounts).max()
        out.store = lines.prefix(5).first { l in
            let letters = l.filter(\.isLetter).count
            return letters >= 3 && letters * 2 > l.count && !["receipt", "welcome", "invoice", "thank"].contains { l.lowercased().contains($0) }
        }.map { $0.trimmingCharacters(in: .whitespaces) }.map { $0 == $0.uppercased() ? $0.capitalized : $0 }
        let patterns = [("[0-9]{4}[-/][0-9]{2}[-/][0-9]{2}", ["yyyy-MM-dd", "yyyy/MM/dd"]), ("[0-9]{2}[-/][0-9]{2}[-/][0-9]{4}", ["MM/dd/yyyy", "MM-dd-yyyy", "dd/MM/yyyy", "dd-MM-yyyy"])]
        for (p, formats) in patterns where out.date == nil {
            for l in lines {
                guard let r = l.range(of: p, options: .regularExpression) else { continue }
                for f in formats {
                    let d = DateFormatter(); d.locale = Locale(identifier: "en_US_POSIX"); d.dateFormat = f; d.isLenient = false
                    // Never in the future, never older than a year: that would be a misreading.
                    if let x = d.date(from: String(l[r])), x < Date(), x > Date().addingTimeInterval(-370 * 86_400) { out.date = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: x); break }
                }
                if out.date != nil { break }
            }
        }
        return out
    }
}

private extension CGImagePropertyOrientation {
    init(_ o: UIImage.Orientation) {
        switch o {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}

struct Scanner: UIViewControllerRepresentable {
    static var available: Bool { VNDocumentCameraViewController.isSupported }
    let done: (UIImage?) -> Void
    func makeCoordinator() -> C { C(done) }
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController { let v = VNDocumentCameraViewController(); v.delegate = context.coordinator; return v }
    func updateUIViewController(_ v: VNDocumentCameraViewController, context: Context) {}
    final class C: NSObject, VNDocumentCameraViewControllerDelegate {
        let done: (UIImage?) -> Void
        init(_ d: @escaping (UIImage?) -> Void) { done = d }
        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFinishWith s: VNDocumentCameraScan) { done(s.pageCount > 0 ? s.imageOfPage(at: 0) : nil) }
        func documentCameraViewControllerDidCancel(_ c: VNDocumentCameraViewController) { done(nil) }
        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFailWithError e: Error) { done(nil) }
    }
}

struct ReceiptView: View {
    @Environment(\.dismiss) private var dismiss
    let name: String
    var body: some View {
        NavigationStack {
            Group {
                if let i = UIImage(contentsOfFile: Receipts.folder.appendingPathComponent(name).path) { ScrollView([.vertical]) { Image(uiImage: i).resizable().scaledToFit() } }
                else { Text("The photo isn't on this iPhone. Backups hold entries, not photos.").foregroundStyle(.secondary).padding(30) }
            }
            .navigationTitle("Photo").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
