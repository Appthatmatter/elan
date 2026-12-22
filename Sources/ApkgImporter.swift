import Compression
import Foundation
import SQLite3

/// Reads Anki .apkg packages (zip + SQLite) and turns their notes into Élan cards.
/// Supports Basic-style notes (1st field = front, 2nd = back, other fields = notes) and Cloze notes.
enum ApkgImporter {
    struct Result {
        var decks: [Deck]
        var cards: [Card]
        var states: [String: CardState] = [:]
        var mediaNames = Set<String>()
        var mediaCount = 0
        /// card id → note guid and card number, to recognise Élan's own deck.
        var guids: [String: (guid: String, ord: Int)] = [:]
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
    static func parseAny(data: Data, fileName: String, keepProgress: Bool = true) throws -> Result {
        let isZip = data.count > 4 && data[data.startIndex] == 0x50 && data[data.startIndex + 1] == 0x4B
        if isZip { return try parse(data: data, fileName: fileName, keepProgress: keepProgress) }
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

    static func parse(data: Data, fileName: String, keepProgress: Bool = true) throws -> Result {
        let entries = try ZipReader.entries(of: data)
        let newFormat = entries["collection.anki21b"] != nil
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
                // Anki saves new-format collections in WAL mode; iOS can't read a lone WAL file, and every query
                // silently returns nothing ("No cards found"). Switch the header back to a normal journal.
                dbData[dbData.startIndex + 18] = 1
                dbData[dbData.startIndex + 19] = 1
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("import-\(UUID().uuidString).sqlite")
                try dbData.write(to: tmp)
                defer { try? FileManager.default.removeItem(at: tmp) }
                var result = try readCollection(at: tmp.path, fileName: fileName, keepProgress: keepProgress)
                let isStub = result.cards.count <= 2 && result.cards.contains {
                    $0.front.localizedCaseInsensitiveContains("update") && $0.front.localizedCaseInsensitiveContains("anki")
                }
                if !result.cards.isEmpty && !isStub {
                    result.mediaCount = extractMedia(entries: entries, data: data, zstd: newFormat, used: result.mediaNames)
                    return result
                }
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

    // MARK: Media

    /// Copies the package's audio/images that the cards use into Documents/media.
    private static func extractMedia(entries: [String: ZipReader.Entry], data: Data, zstd: Bool, used: Set<String>) -> Int {
        guard !used.isEmpty, let mapEntry = entries["media"], var raw = try? ZipReader.extract(mapEntry, from: data) else { return 0 }
        if zstd, let d = try? zstdDecompress(raw) { raw = d }
        var map: [String: String] = [:]   // zip entry name -> real file name
        if let json = try? JSONSerialization.jsonObject(with: raw) as? [String: String] {
            map = json
        } else {
            // New format: protobuf MediaEntries { repeated MediaEntry entries = 1 } ; name = 1, legacy_zip_filename = 255
            for (i, entry) in Proto.messages(raw, field: 1).enumerated() {
                let f = Proto.parse(entry)
                guard let name = f.strings[1] else { continue }
                let zipName = f.varints[255].map { String($0) } ?? String(i)
                map[zipName] = name
            }
        }
        var count = 0
        for (zipName, fileName) in map where used.contains(fileName) {
            guard let e = entries[zipName], var bytes = try? ZipReader.extract(e, from: data) else { continue }
            if zstd, let d = try? zstdDecompress(bytes) { bytes = d }
            let safe = (fileName as NSString).lastPathComponent
            if (try? bytes.write(to: MediaStore.url(safe), options: .atomic)) != nil { count += 1 }
        }
        return count
    }

    // MARK: Note types (Anki templates)

    struct NoteType {
        var name = ""
        var isCloze = false
        var fields: [String] = []
        /// ord → (front template, back template, template name)
        var templates: [Int: (q: String, a: String, name: String)] = [:]
    }

    private static func readNoteTypes(_ db: OpaquePointer) -> [Int64: NoteType] {
        var types: [Int64: NoteType] = [:]
        // Legacy collections: col.models JSON.
        if let json = queryStrings(db, "SELECT models FROM col").first,
           let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any], !obj.isEmpty {
            for (k, v) in obj {
                guard let id = Int64(k), let m = v as? [String: Any] else { continue }
                var nt = NoteType()
                nt.name = m["name"] as? String ?? ""
                nt.isCloze = (m["type"] as? Int ?? 0) == 1
                let flds = (m["flds"] as? [[String: Any]] ?? []).sorted { ($0["ord"] as? Int ?? 0) < ($1["ord"] as? Int ?? 0) }
                nt.fields = flds.map { $0["name"] as? String ?? "" }
                for t in m["tmpls"] as? [[String: Any]] ?? [] {
                    let ord = t["ord"] as? Int ?? 0
                    nt.templates[ord] = (t["qfmt"] as? String ?? "", t["afmt"] as? String ?? "", t["name"] as? String ?? "")
                }
                types[id] = nt
            }
            if !types.isEmpty { return types }
        }
        // New collections: notetypes / fields / templates tables (configs are protobuf).
        for row in queryRowsData(db, "SELECT id, name, config FROM notetypes") {
            guard let id = Int64(row.text[0]) else { continue }
            var nt = NoteType()
            nt.name = row.text[1]
            nt.isCloze = (Proto.parse(row.blob[2]).varints[1] ?? 0) == 1
            types[id] = nt
        }
        var fieldRows: [Int64: [(Int, String)]] = [:]
        for row in queryRows(db, "SELECT ntid, ord, name FROM fields") {
            if let id = Int64(row[0]), let ord = Int(row[1]) { fieldRows[id, default: []].append((ord, row[2])) }
        }
        for (id, list) in fieldRows { types[id, default: NoteType()].fields = list.sorted { $0.0 < $1.0 }.map { $0.1 } }
        for row in queryRowsData(db, "SELECT ntid, ord, name, config FROM templates") {
            guard let id = Int64(row.text[0]), let ord = Int(row.text[1]) else { continue }
            let cfg = Proto.parse(row.blob[3])
            types[id, default: NoteType()].templates[ord] = (cfg.strings[1] ?? "", cfg.strings[2] ?? "", row.text[2])
        }
        return types
    }

    // MARK: Collection → cards

    private static func readCollection(at path: String, fileName: String, keepProgress: Bool) throws -> Result {
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let handle = db else {
            throw ImportError.database("open")
        }
        defer { sqlite3_close(handle) }
        // Anki's tables use a custom "unicase" collation; without it, iOS can't read the templates/fields tables
        // of new-format decks ("no such collation sequence"). Provide a case-insensitive one.
        sqlite3_create_collation_v2(handle, "unicase", SQLITE_UTF8, nil, { _, n1, p1, n2, p2 in
            let a = String(decoding: UnsafeRawBufferPointer(start: p1, count: Int(n1)), as: UTF8.self).lowercased()
            let b = String(decoding: UnsafeRawBufferPointer(start: p2, count: Int(n2)), as: UTF8.self).lowercased()
            return a < b ? -1 : (a > b ? 1 : 0)
        }, nil)
        var check: OpaquePointer?
        if sqlite3_prepare_v2(handle, "SELECT count(*) FROM notes", -1, &check, nil) != SQLITE_OK {
            throw ImportError.database(String(cString: sqlite3_errmsg(handle)))
        }
        sqlite3_finalize(check)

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
        let crt = Int64(queryStrings(handle, "SELECT crt FROM col").first ?? "") ?? 0
        let types = readNoteTypes(handle)

        struct Note { let mid: Int64; let fields: [String]; let tags: String; let guid: String }
        var notes: [Int64: Note] = [:]
        for row in queryRows(handle, "SELECT id, mid, flds, tags, guid FROM notes") {
            guard let id = Int64(row[0]), let mid = Int64(row[1]) else { continue }
            notes[id] = Note(mid: mid, fields: row[2].components(separatedBy: "\u{1f}"), tags: row[3].trimmingCharacters(in: .whitespaces), guid: row[4])
        }

        let stem = (fileName as NSString).deletingPathExtension
        let batch = String(UUID().uuidString.prefix(6)).lowercased()
        var deckIDs: [Int64: String] = [:]
        var decks: [Deck] = []
        var cards: [Card] = []
        var states: [String: CardState] = [:]
        var media = Set<String>()
        var guids: [String: (guid: String, ord: Int)] = [:]
        let now = Date()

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

        // One Élan card per Anki card (each template / cloze number), in Anki's order.
        let rows = queryRows(handle, "SELECT id, nid, did, odid, ord, type, queue, due, ivl, factor, reps, lapses, data FROM cards ORDER BY CASE WHEN type = 0 THEN due ELSE 0 END, nid, ord")
        for row in rows {
            guard let cid = Int64(row[0]), let nid = Int64(row[1]), let note = notes[nid] else { continue }
            let did = Int64(row[3]).flatMap { $0 != 0 ? $0 : nil } ?? Int64(row[2]) ?? 0
            let ord = Int(row[4]) ?? 0
            let deckName = deckNames[did] ?? stem
            guard let face = renderCard(note.fields, type: types[note.mid], ord: ord, tags: note.tags, deck: deckName) else { continue }
            let deck = deckID(for: did)
            let id = "imp-c\(cid)"
            var card = Card(id: id, note: "imp-\(nid)", deck: deck, kind: "rec", emoji: "",
                            front: face.front, back: face.back, exFR: face.exFR, exEN: face.exEN, notes: face.extra,
                            gender: "", image: face.backImage ?? "", hint: "", speakFront: face.frontAudio.isEmpty && (face.speaks || (ord == 0 && looksFrench(face.front))))
            card.frontAudio = face.frontAudio.isEmpty ? nil : face.frontAudio
            card.backAudio = face.backAudio.isEmpty ? nil : face.backAudio
            card.frontImage = face.frontImage
            media.formUnion(face.frontAudio + face.backAudio)
            if let i = face.frontImage { media.insert(i) }
            if let i = face.backImage { media.insert(i) }
            cards.append(card)
            guids[id] = (note.guid, ord)
            if keepProgress, let st = ankiState(type: Int(row[5]) ?? 0, queue: Int(row[6]) ?? 0, due: Int64(row[7]) ?? 0,
                                                ivl: Int(row[8]) ?? 0, factor: Int(row[9]) ?? 2500, reps: Int(row[10]) ?? 0,
                                                lapses: Int(row[11]) ?? 0, data: row[12], crt: crt, now: now) {
                states[id] = st
            }
            if cards.count >= 100_000 { break }
        }
        var r = Result(decks: decks, cards: cards)
        r.states = states
        r.mediaNames = media
        r.guids = guids
        return r
    }

    /// Anki's card state → Élan's (FSRS memory from Anki if present, otherwise estimated from the interval).
    static func ankiState(type: Int, queue: Int, due: Int64, ivl: Int, factor: Int, reps: Int, lapses: Int,
                          data: String, crt: Int64, now: Date) -> CardState? {
        var s = CardState()
        s.suspended = queue == -1
        var memS: Double? = nil, memD: Double? = nil
        if let obj = try? JSONSerialization.jsonObject(with: Data(data.utf8)) as? [String: Any] {
            memS = (obj["s"] as? NSNumber)?.doubleValue
            memD = (obj["d"] as? NSNumber)?.doubleValue
        }
        let defaultD = min(max(10 - (Double(factor) / 1000 - 1.3) * 4, 1), 10)
        func dayDate(_ n: Int64) -> Date { Date(timeIntervalSince1970: TimeInterval(crt + n * 86_400)) }
        switch type {
        case 2:
            s.phase = .review
            s.due = dayDate(due)
            s.stability = memS ?? max(Double(ivl), 0.5)
            s.difficulty = memD ?? defaultD
            s.lastReview = Calendar.current.date(byAdding: .day, value: -max(ivl, 1), to: s.due)
        case 1, 3:
            s.phase = type == 1 ? .learning : .relearning
            s.step = 0
            s.due = now
            s.stability = memS ?? (type == 3 ? max(Double(ivl) * 0.5, 0.5) : 0.5)
            s.difficulty = memD ?? defaultD
            s.lastReview = now.addingTimeInterval(-3600)
        default:
            if !s.suspended { return nil }
        }
        s.reps = reps
        s.lapses = lapses
        return s
    }

    // MARK: Template rendering (Anki's {{Field}} syntax)

    struct Face {
        var front: String
        var back: String
        var extra: [String] = []
        var frontAudio: [String] = []
        var backAudio: [String] = []
        var frontImage: String? = nil
        var backImage: String? = nil
        var exFR = ""
        var exEN = ""
        /// The deck asks for a French voice on the question side ({{tts fr_CA:Field}}).
        var speaks = false
    }

    /// Fields shown in Élan's own places instead of the answer text: examples in the example box,
    /// notes/extra behind the "Tip, trap & details" button (keeps answers short, like the built-in deck).
    static let exampleFieldNames: Set<String> = ["example", "examples", "exemple", "exemples", "sentence", "example sentence"]
    static let detailFieldNames: Set<String> = ["notes", "note", "extra", "back extra", "remarks", "details", "info", "comment", "comments"]

    static func renderCard(_ values: [String], type: NoteType?, ord: Int, tags: String, deck: String) -> Face? {
        guard let nt = type, let tmpl = nt.isCloze ? nt.templates[0] ?? nt.templates.values.first : nt.templates[ord],
              !nt.fields.isEmpty else {
            // No template info: first field = front, second = back (Basic).
            guard ord == 0, let f = values.first else { return nil }
            let front = clean(f)
            guard !front.isEmpty else { return nil }
            let back = values.count > 1 ? values[1] : ""
            var face = Face(front: front, back: clean(back).isEmpty ? "—" : clean(back))
            face.extra = Array(values.dropFirst(2).map(clean).filter { !$0.isEmpty }.prefix(4))
            face.frontAudio = sounds(f); face.backAudio = sounds(back)
            face.frontImage = images(f).first; face.backImage = images(back).first
            return face
        }
        var fields: [String: String] = [:]
        for (i, name) in nt.fields.enumerated() { fields[name] = i < values.count ? values[i] : "" }
        fields["Tags"] = tags
        fields["Deck"] = deck.replacingOccurrences(of: "\u{1f}", with: "::")
        fields["Subdeck"] = deck.components(separatedBy: "::").last ?? deck
        fields["Type"] = nt.name
        fields["Card"] = tmpl.name
        let cloze = nt.isCloze ? ord + 1 : nil
        let qHTML = render(tmpl.q, fields, cloze: cloze, answer: false)
        let aTemplate = tmpl.a.replacingOccurrences(of: "{{FrontSide}}", with: "")
        let aHTML = render(aTemplate, fields, cloze: cloze, answer: true)
        // Example / notes fields used on the answer side (but not the front) go to their own places.
        var backFields = fields
        var exampleText = "", detailText: [String] = []
        for name in nt.fields where !tmpl.q.contains(name) && aTemplate.contains(name) {
            let key = name.lowercased().trimmingCharacters(in: .whitespaces)
            if exampleFieldNames.contains(key) {
                exampleText = clean(fields[name] ?? "")
                backFields[name] = ""
            } else if detailFieldNames.contains(key) {
                detailText += clean(fields[name] ?? "").components(separatedBy: "\n").filter { !$0.isEmpty }
                backFields[name] = ""
            }
        }
        let backText = clean(render(aTemplate, backFields, cloze: cloze, answer: true))
        let front = clean(qHTML)
        // Anki doesn't make a card whose front is empty (and a cloze card whose number isn't in the text).
        guard !front.isEmpty || !images(qHTML).isEmpty || !sounds(qHTML).isEmpty else { return nil }
        let back = backText
        var face = Face(front: front.isEmpty ? "🔊" : front, back: back.isEmpty ? "—" : back)
        let exLines = exampleText.components(separatedBy: "\n").filter { !$0.isEmpty }
        face.exFR = exLines.first ?? ""
        face.exEN = exLines.dropFirst().joined(separator: " ")
        face.extra = Array(detailText.prefix(8))
        face.speaks = render(tmpl.q, fields, cloze: cloze, answer: false, markVoice: true).contains(voiceMark)
        face.frontAudio = sounds(qHTML)
        face.backAudio = sounds(aHTML)
        face.frontImage = images(qHTML).first
        face.backImage = images(aHTML).first
        return face
    }

    /// Renders an Anki template: {{Field}}, {{filter:Field}}, {{#Field}}…{{/Field}}, {{^Field}}…{{/Field}}, {{cloze:Text}}.
    static func render(_ fmt: String, _ fields: [String: String], cloze: Int?, answer: Bool,
                       markVoice: Bool = false) -> String {
        var out = fmt
        // Conditionals (repeat to resolve nesting).
        let cond = try? NSRegularExpression(pattern: "\\{\\{([#^])\\s*([^}]+?)\\s*\\}\\}(.*?)\\{\\{/\\s*\\2\\s*\\}\\}",
                                            options: [.dotMatchesLineSeparators])
        for _ in 0..<8 {
            guard let re = cond else { break }
            let ns = out as NSString
            guard let m = re.firstMatch(in: out, range: NSRange(location: 0, length: ns.length)) else { break }
            let kind = ns.substring(with: m.range(at: 1))
            let name = ns.substring(with: m.range(at: 2))
            let inner = ns.substring(with: m.range(at: 3))
            // Anki: a field is "empty" if it holds only whitespace/HTML; a [sound:] tag counts as content.
            let value = (fields[name] ?? "").replacingOccurrences(of: "<[^>]+>|&nbsp;", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let keep = kind == "#" ? !value.isEmpty : value.isEmpty
            out = ns.replacingCharacters(in: m.range, with: keep ? inner : "")
        }
        // Field tags.
        guard let tagRe = try? NSRegularExpression(pattern: "\\{\\{([^#^/{}][^{}]*)\\}\\}") else { return out }
        let ns = out as NSString
        var result = ""
        var last = 0
        for m in tagRe.matches(in: out, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let spec = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
            var parts = spec.components(separatedBy: ":")
            let name = (parts.popLast() ?? "").trimmingCharacters(in: .whitespaces)
            let filters = parts.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            var value = fields[name] ?? ""
            if filters.contains(where: { $0 == "type" || $0.hasPrefix("tts") }) {
                let french = filters.contains { $0.hasPrefix("tts fr") }
                value = markVoice && french && !value.isEmpty ? voiceMark : ""
            } else if filters.contains("cloze") {
                value = renderCloze(value, n: cloze ?? 1, answer: answer)
            } else if filters.contains(where: { ["furigana", "kanji", "kana"].contains($0) }) {
                value = value.replacingOccurrences(of: "\\[[^\\]]*\\]", with: "", options: .regularExpression)
            }
            result += value
            last = m.range.location + m.range.length
        }
        result += ns.substring(from: last)
        return result
    }

    private static let voiceMark = "\u{1}voice\u{1}"

    static func renderCloze(_ text: String, n: Int, answer: Bool) -> String {
        guard let re = try? NSRegularExpression(pattern: "\\{\\{c(\\d+)::(.*?)(?:::(.*?))?\\}\\}",
                                                options: [.dotMatchesLineSeparators]) else { return text }
        let ns = text as NSString
        var out = ""
        var last = 0
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let num = Int(ns.substring(with: m.range(at: 1))) ?? 0
            let ans = ns.substring(with: m.range(at: 2))
            let hint = m.range(at: 3).location != NSNotFound ? ns.substring(with: m.range(at: 3)) : ""
            if num == n {
                out += answer ? "<b>\(ans)</b>" : (hint.isEmpty ? "[…]" : "[\(hint)]")
            } else {
                out += ans
            }
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }

    static func sounds(_ html: String) -> [String] {
        matches(html, "\\[sound:([^\\]]+)\\]")
    }

    static func images(_ html: String) -> [String] {
        matches(html, "<img[^>]*?src\\s*=\\s*[\"']?([^\"' >]+)").map { $0.removingPercentEncoding ?? $0 }
    }

    private static func matches(_ s: String, _ pattern: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: 1)) }
    }

    // MARK: SQLite helpers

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

    private struct DataRow { var text: [String]; var blob: [Data] }

    private static func queryRowsData(_ db: OpaquePointer, _ sql: String) -> [DataRow] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return [] }
        defer { sqlite3_finalize(s) }
        var out: [DataRow] = []
        let n = sqlite3_column_count(s)
        while sqlite3_step(s) == SQLITE_ROW {
            var row = DataRow(text: [], blob: [])
            for i in 0..<n {
                if sqlite3_column_type(s, i) == SQLITE_BLOB, let p = sqlite3_column_blob(s, i) {
                    row.blob.append(Data(bytes: p, count: Int(sqlite3_column_bytes(s, i))))
                    row.text.append("")
                } else {
                    row.blob.append(Data())
                    row.text.append(sqlite3_column_text(s, i).map { String(cString: $0) } ?? "")
                }
            }
            out.append(row)
        }
        return out
    }

    private static func queryStrings(_ db: OpaquePointer, _ sql: String) -> [String] {
        queryRows(db, sql).compactMap { $0.first }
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

/// Minimal protobuf reader (enough for Anki's notetype/template configs and media list).
enum Proto {
    struct Fields {
        var strings: [Int: String] = [:]
        var varints: [Int: UInt64] = [:]
    }

    private static func varint(_ d: [UInt8], _ i: inout Int) -> UInt64? {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while i < d.count {
            let b = d[i]; i += 1
            result |= UInt64(b & 0x7F) << shift
            if b & 0x80 == 0 { return result }
            shift += 7
            if shift > 63 { return nil }
        }
        return nil
    }

    /// Walks a message; calls back with (field, wireType, payload for length-delimited, varint value).
    private static func walk(_ data: Data, _ visit: (Int, Int, ArraySlice<UInt8>, UInt64) -> Void) {
        let d = [UInt8](data)
        var i = 0
        while i < d.count {
            guard let key = varint(d, &i) else { return }
            let field = Int(key >> 3), wire = Int(key & 7)
            switch wire {
            case 0:
                guard let v = varint(d, &i) else { return }
                visit(field, 0, [], v)
            case 1: i += 8
            case 5: i += 4
            case 2:
                guard let len = varint(d, &i), i + Int(len) <= d.count else { return }
                visit(field, 2, d[i..<(i + Int(len))], 0)
                i += Int(len)
            default: return
            }
        }
    }

    static func parse(_ data: Data) -> Fields {
        var f = Fields()
        walk(data) { field, wire, payload, v in
            if wire == 0 { f.varints[field] = v }
            if wire == 2, f.strings[field] == nil { f.strings[field] = String(decoding: payload, as: UTF8.self) }
        }
        return f
    }

    static func messages(_ data: Data, field: Int) -> [Data] {
        var out: [Data] = []
        walk(data) { f, wire, payload, _ in if f == field && wire == 2 { out.append(Data(payload)) } }
        return out
    }
}

/// Audio and images from imported Anki decks live in Documents/media.
enum MediaStore {
    static var dir: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("media", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func url(_ name: String) -> URL { dir.appendingPathComponent(name) }

    static func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: url(name).path) }
}
