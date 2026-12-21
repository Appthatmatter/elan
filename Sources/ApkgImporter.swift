import Compression
import Foundation
import SQLite3

/// Reads Anki .apkg packages (zip + SQLite) and turns their notes into Élan cards.
/// Supports Basic-style notes (1st field = front, 2nd = back, other fields = notes) and Cloze notes.
enum ApkgImporter {
    struct Result {
        var decks: [Deck]
        var cards: [Card]
    }

    enum ImportError: LocalizedError {
        case notZip, noCollection, newFormatOnly, database(String), empty
        var errorDescription: String? {
            switch self {
            case .notZip:
                return L("Ce fichier n'est pas un paquet Anki (.apkg) valide.", "This file is not a valid Anki package (.apkg).")
            case .noCollection:
                return L("Aucune collection trouvée dans ce paquet.", "No collection found in this package.")
            case .newFormatOnly:
                return L("Ce paquet utilise le nouveau format compressé d'Anki, que l'iPhone ne sait pas lire. Deux solutions : 1) Dans Anki : Exporter › « Paquet de cartes (.apkg) » › coche « Prendre en charge les anciennes versions d'Anki ». 2) Ou Exporter › « Notes en texte brut (.txt) » : Élan l'importe aussi.",
                         "This package uses Anki's new compressed format, which iPhones can't read. Two fixes: 1) In Anki: Export › \"Anki Deck Package (.apkg)\" › tick \"Support older Anki versions\". 2) Or Export › \"Notes in Plain Text (.txt)\": Élan imports that too.")
            case .database(let m):
                return L("Lecture impossible : ", "Could not read the deck: ") + m
            case .empty:
                return L("Aucune carte trouvée dans ce paquet.", "No cards found in this package.")
            }
        }
    }

    // MARK: Entry point

    /// Any supported file: .apkg / .colpkg (zip) or a plain-text export (.txt, .tsv, .csv).
    static func parseAny(data: Data, fileName: String) throws -> Result {
        let isZip = data.count > 4 && data[data.startIndex] == 0x50 && data[data.startIndex + 1] == 0x4B
        if isZip { return try parse(data: data, fileName: fileName) }
        // A binary file that isn't a zip must never be read as text (that produced garbage cards).
        if data.prefix(4096).contains(0) { throw ImportError.notZip }
        return try parseText(data: data, fileName: fileName)
    }

    /// Anki "Notes in Plain Text" export, or any CSV / TSV: 1st column = front, 2nd = back, others = notes.
    static func parseText(data: Data, fileName: String) throws -> Result {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw ImportError.empty
        }
        let lines = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        var sep: Character = "\t"
        for l in lines where l.hasPrefix("#separator:") {
            let v = l.dropFirst("#separator:".count).lowercased()
            if v.hasPrefix("comma") || v == "," { sep = "," } else if v.hasPrefix("semicolon") || v == ";" { sep = ";" }
        }
        let body = lines.filter { !$0.hasPrefix("#") }
        if !body.contains(where: { $0.contains("\t") }) {
            if body.contains(where: { $0.contains(";") }) { sep = ";" } else if body.contains(where: { $0.contains(",") }) { sep = "," }
        }
        let stem = (fileName as NSString).deletingPathExtension
        let deckID = "imp-\(String(UUID().uuidString.prefix(6)).lowercased())-0"
        var cards: [Card] = []
        for (i, line) in body.enumerated() {
            let fields = splitLine(line, sep).map(clean)
            guard let front = fields.first, !front.isEmpty else { continue }
            let back = fields.count > 1 ? fields[1] : ""
            let key = "imp-t-" + String(UInt64(bitPattern: Int64(truncatingIfNeeded: (stem + front).hashValueStable)), radix: 36)
            cards.append(Card(id: key + "-\(i)", note: key, deck: deckID, kind: "rec", emoji: "",
                              front: front, back: back.isEmpty ? "—" : back, exFR: "", exEN: "",
                              notes: Array(fields.dropFirst(2).filter { !$0.isEmpty }.prefix(4)),
                              gender: "", image: "", hint: "", speakFront: looksFrench(front)))
            if cards.count >= 30_000 { break }
        }
        if cards.isEmpty { throw ImportError.empty }
        return Result(decks: [Deck(id: deckID, emoji: "📥", name: stem, order: 100, kind: "imported")], cards: cards)
    }

    /// Splits one line on `sep`, honouring "quoted, fields".
    private static func splitLine(_ line: String, _ sep: Character) -> [String] {
        var out: [String] = []
        var cur = ""
        var quoted = false
        var prev: Character = " "
        for ch in line {
            if ch == "\"" {
                if quoted && prev == "\"" { cur.append("\"") }
                quoted.toggle()
            } else if ch == sep && !quoted {
                out.append(cur)
                cur = ""
            } else {
                cur.append(ch)
            }
            prev = ch
        }
        out.append(cur)
        return out
    }

    static func parse(data: Data, fileName: String) throws -> Result {
        let entries = try ZipReader.entries(of: data)
        var report: [String] = []
        // Newest format first; fall back to the older copies if one gives nothing.
        for dbName in ["collection.anki21b", "collection.anki21", "collection.anki2"] {
            guard let entry = entries[dbName] else { continue }
            do {
                var dbData = try ZipReader.extract(entry, from: data)
                if dbName.hasSuffix("b") { dbData = try zstdDecompress(dbData) }
                guard dbData.count > 100, dbData.prefix(15) == Data("SQLite format 3".utf8) else {
                    report.append("\(dbName): not SQLite (\(dbData.count) B)")
                    continue
                }
                // Anki saves collections in WAL mode; a lone WAL file can't be opened read-only on iOS
                // and every query silently returns nothing. Switch the header back to a normal journal.
                dbData[dbData.startIndex + 18] = 1
                dbData[dbData.startIndex + 19] = 1
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("import-\(UUID().uuidString).sqlite")
                try dbData.write(to: tmp)
                defer { try? FileManager.default.removeItem(at: tmp) }
                let result = try readCollection(at: tmp.path, fileName: fileName)
                let isStub = result.cards.count <= 2 && result.cards.contains {
                    $0.front.localizedCaseInsensitiveContains("update") && $0.front.localizedCaseInsensitiveContains("anki")
                }
                if !result.cards.isEmpty && !isStub { return result }
                report.append("\(dbName): \(result.cards.count) cards\(isStub ? " (placeholder)" : "")")
            } catch {
                report.append("\(dbName): \(error.localizedDescription)")
            }
        }
        if report.isEmpty { throw ImportError.noCollection }
        throw ImportError.database(L("aucune carte lisible. Détails : ", "no readable cards. Details: ")
            + report.joined(separator: " · ") + " · files: " + entries.keys.sorted().prefix(6).joined(separator: ", "))
    }

    /// zstd → raw bytes, via the bundled facebook/zstd decoder (Sources/Zstd).
    static func zstdDecompress(_ input: Data) throws -> Data {
        var out: UnsafeMutableRawPointer? = nil
        var size: Int = 0
        let rc: Int32 = input.withUnsafeBytes { (buf: UnsafeRawBufferPointer) -> Int32 in
            elan_zstd_decompress(buf.baseAddress, buf.count, &out, &size)
        }
        guard rc == 0, let p = out else { throw ImportError.database("zstd (\(rc))") }
        defer { elan_zstd_free(p) }
        return Data(bytes: p, count: size)
    }

    // MARK: SQLite

    private static func readCollection(at path: String, fileName: String) throws -> Result {
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let handle = db else {
            throw ImportError.database("open")
        }
        defer { sqlite3_close(handle) }

        // Deck names (legacy JSON in col.decks, or the newer "decks" table).
        var deckNames: [Int64: String] = [:]
        if let json = queryStrings(handle, "SELECT decks FROM col").first,
           let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] {
            for (k, v) in obj {
                if let id = Int64(k), let d = v as? [String: Any], let name = d["name"] as? String { deckNames[id] = name }
            }
        }
        if deckNames.isEmpty {
            for row in queryRows(handle, "SELECT id, name FROM decks") {
                if let id = Int64(row[0]) { deckNames[id] = row[1].replacingOccurrences(of: "\u{1f}", with: "::") }
            }
        }

        // First deck of each note.
        var noteDeck: [Int64: Int64] = [:]
        for row in queryRows(handle, "SELECT nid, did FROM cards ORDER BY ord") {
            if let nid = Int64(row[0]), let did = Int64(row[1]), noteDeck[nid] == nil { noteDeck[nid] = did }
        }

        let stem = (fileName as NSString).deletingPathExtension
        let batch = String(UUID().uuidString.prefix(6)).lowercased()
        var deckIDs: [Int64: String] = [:]
        var decks: [Deck] = []
        var cards: [Card] = []

        func deckID(for did: Int64) -> String {
            if let d = deckIDs[did] { return d }
            let id = "imp-\(batch)-\(deckIDs.count)"
            deckIDs[did] = id
            var name = deckNames[did] ?? stem
            if name == "Default" || name.isEmpty { name = stem }
            name = name.replacingOccurrences(of: "::", with: " › ")
            decks.append(Deck(id: id, emoji: "📥", name: name, order: 100 + decks.count, kind: "imported"))
            return id
        }

        var stmtCheck: OpaquePointer?
        if sqlite3_prepare_v2(handle, "SELECT count(*) FROM notes", -1, &stmtCheck, nil) != SQLITE_OK {
            throw ImportError.database(String(cString: sqlite3_errmsg(handle)))
        }
        sqlite3_finalize(stmtCheck)
        for row in queryRows(handle, "SELECT id, flds FROM notes ORDER BY id") {
            guard let nid = Int64(row[0]) else { continue }
            let fields = row[1].components(separatedBy: "\u{1f}")
            let deck = deckID(for: noteDeck[nid] ?? 0)
            let first = fields.first ?? ""
            if first.range(of: "\\{\\{c\\d+::", options: .regularExpression) != nil {
                cards += clozeCards(nid: nid, text: first, extra: fields.dropFirst().map(clean), deck: deck)
            } else {
                let front = clean(first)
                let back = fields.count > 1 ? clean(fields[1]) : ""
                guard !front.isEmpty else { continue }
                let extra = fields.dropFirst(2).map(clean).filter { !$0.isEmpty }.prefix(4)
                cards.append(Card(id: "imp-\(nid)", note: "imp-\(nid)", deck: deck, kind: "rec", emoji: "",
                                  front: front, back: back.isEmpty ? "—" : back, exFR: "", exEN: "",
                                  notes: Array(extra), gender: "", image: "", hint: "", speakFront: looksFrench(front)))
            }
            if cards.count >= 30_000 { break }
        }
        return Result(decks: decks.filter { d in cards.contains { $0.deck == d.id } }, cards: cards)
    }

    private static func queryRows(_ db: OpaquePointer, _ sql: String) -> [[String]] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return [] }
        defer { sqlite3_finalize(s) }
        var out: [[String]] = []
        let n = sqlite3_column_count(s)
        while sqlite3_step(s) == SQLITE_ROW {
            var row: [String] = []
            for i in 0..<n {
                if let c = sqlite3_column_text(s, i) { row.append(String(cString: c)) } else { row.append("") }
            }
            out.append(row)
        }
        return out
    }

    private static func queryStrings(_ db: OpaquePointer, _ sql: String) -> [String] {
        queryRows(db, sql).compactMap { $0.first }
    }

    // MARK: Cloze

    private static func clozeCards(nid: Int64, text: String, extra: [String], deck: String) -> [Card] {
        let pattern = "\\{\\{c(\\d+)::(.*?)(?:::(.*?))?\\}\\}"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return [] }
        let ns = text as NSString
        let matches = re.matches(in: text, range: NSRange(location: 0, length: ns.length))
        let numbers = Array(Set(matches.compactMap { Int(ns.substring(with: $0.range(at: 1))) })).sorted()
        var out: [Card] = []
        for n in numbers {
            var front = "", back = "", last = 0
            for m in matches {
                front += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                back += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let num = Int(ns.substring(with: m.range(at: 1))) ?? 0
                let answer = ns.substring(with: m.range(at: 2))
                let hint = m.range(at: 3).location != NSNotFound ? ns.substring(with: m.range(at: 3)) : ""
                if num == n {
                    front += hint.isEmpty ? "[…]" : "[\(hint)]"
                    back += "**\(answer)**"
                } else {
                    front += answer
                    back += answer
                }
                last = m.range.location + m.range.length
            }
            front += ns.substring(from: last)
            back += ns.substring(from: last)
            let f = clean(front), b = clean(back)
            guard !f.isEmpty else { continue }
            out.append(Card(id: "imp-\(nid)-c\(n)", note: "imp-\(nid)-c\(n)", deck: deck, kind: "rec", emoji: "",
                            front: f, back: b, exFR: "", exEN: "", notes: extra.filter { !$0.isEmpty },
                            gender: "", image: "", hint: "", speakFront: false))
        }
        return out
    }

    // MARK: Text cleanup

    /// HTML field → plain text (keeps **bold** markers for <b>/<strong>).
    static func clean(_ html: String) -> String {
        var t = html
        t = t.replacingOccurrences(of: "<(b|strong)>", with: "**", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: "</(b|strong)>", with: "**", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: "<br\\s*/?>|</div>|</p>|</li>", with: "\n", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\[sound:[^\\]]*\\]", with: "", options: .regularExpression)
        let entities = ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'"]
        for (k, v) in entities { t = t.replacingOccurrences(of: k, with: v) }
        t = t.replacingOccurrences(of: "\\*\\*\\s*\\*\\*", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\n\\s*\\n+", with: "\n", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Rough check so French fronts get the voice and others don't.
    private static func looksFrench(_ s: String) -> Bool {
        let lower = " " + s.lowercased() + " "
        if lower.range(of: "[éèêàçùâîôœ]", options: .regularExpression) != nil { return true }
        for w in [" le ", " la ", " les ", " un ", " une ", " des ", " je ", " est ", " et ", " du ", " de "] where lower.contains(w) {
            return true
        }
        return false
    }
}

/// Minimal ZIP reader (stored + deflate), enough for .apkg files.
enum ZipReader {
    struct Entry {
        let name: String
        let method: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    private static func u16(_ d: Data, _ o: Int) -> UInt16 {
        guard o + 2 <= d.count else { return 0 }
        return UInt16(d[d.startIndex + o]) | (UInt16(d[d.startIndex + o + 1]) << 8)
    }

    private static func u32(_ d: Data, _ o: Int) -> UInt32 {
        guard o + 4 <= d.count else { return 0 }
        var v: UInt32 = 0
        for i in 0..<4 { v |= UInt32(d[d.startIndex + o + i]) << (8 * UInt32(i)) }
        return v
    }

    static func entries(of d: Data) throws -> [String: Entry] {
        guard d.count >= 22 else { throw ApkgImporter.ImportError.notZip }
        var eocd = -1
        var i = d.count - 22
        let stop = max(0, d.count - 22 - 65_535)
        while i >= stop {
            if u32(d, i) == 0x06054b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw ApkgImporter.ImportError.notZip }
        let count = Int(u16(d, eocd + 10))
        var p = Int(u32(d, eocd + 16))
        var out: [String: Entry] = [:]
        for _ in 0..<count {
            guard u32(d, p) == 0x02014b50 else { break }
            let method = u16(d, p + 10)
            let csize = Int(u32(d, p + 20))
            let usize = Int(u32(d, p + 24))
            let nlen = Int(u16(d, p + 28))
            let elen = Int(u16(d, p + 30))
            let clen = Int(u16(d, p + 32))
            let off = Int(u32(d, p + 42))
            guard p + 46 + nlen <= d.count else { break }
            let nameData = d.subdata(in: (d.startIndex + p + 46)..<(d.startIndex + p + 46 + nlen))
            let name = String(decoding: nameData, as: UTF8.self)
            out[name] = Entry(name: name, method: method, compressedSize: csize, uncompressedSize: usize, localHeaderOffset: off)
            p += 46 + nlen + elen + clen
        }
        if out.isEmpty { throw ApkgImporter.ImportError.notZip }
        return out
    }

    static func extract(_ e: Entry, from d: Data) throws -> Data {
        let h = e.localHeaderOffset
        guard u32(d, h) == 0x04034b50 else { throw ApkgImporter.ImportError.notZip }
        let start = h + 30 + Int(u16(d, h + 26)) + Int(u16(d, h + 28))
        guard start + e.compressedSize <= d.count else { throw ApkgImporter.ImportError.notZip }
        let raw = d.subdata(in: (d.startIndex + start)..<(d.startIndex + start + e.compressedSize))
        if e.method == 0 { return raw }
        guard e.method == 8 else { throw ApkgImporter.ImportError.notZip }
        return try inflate(raw, expected: e.uncompressedSize)
    }

    /// Raw DEFLATE (what ZIP uses) via Apple's Compression framework (COMPRESSION_ZLIB = raw deflate).
    private static func inflate(_ input: Data, expected: Int) throws -> Data {
        let capacity = max(expected, input.count * 4, 1024)
        var output = Data(count: capacity)
        let written: Int = output.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
            input.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
                guard let d = dst.bindMemory(to: UInt8.self).baseAddress,
                      let s = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(d, capacity, s, input.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { throw ApkgImporter.ImportError.notZip }
        output.count = written
        return output
    }
}

extension String {
    /// FNV-1a hash that stays the same between app launches (Swift's hashValue does not).
    var hashValueStable: Int64 {
        var h: UInt64 = 14695981039346656037
        for b in utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return Int64(bitPattern: h)
    }
}
