import Foundation

/// Texte du clavier, distinct de la dernière hypothèse reçue du micro.
/// Une nouvelle hypothèse n’a jamais priorité sur une zone retouchée.
struct DraftBuffer {
    private var source = ""
    private var positioned = false
    private(set) var text = ""
    private(set) var selection = NSRange(location: 0, length: 0)
    private(set) var conflict = false
    var isModified: Bool { text != source }

    init() {}

    mutating func reset(_ value: String) {
        source = value
        text = value
        selection = NSRange(location: value.utf16.count, length: 0)
        conflict = false
        positioned = false
    }

    mutating func edit(_ value: String, selection range: NSRange) {
        text = value
        positioned = true
        selection = Self.bounded(range, in: value)
        if !isModified { conflict = false }
    }

    private static func bounded(_ range: NSRange, in value: String) -> NSRange {
        let s = value as NSString
        let start = min(max(range.location, 0), s.length)
        let length = min(max(range.length, 0), s.length - start)
        if length > 0 { return s.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: length)) }
        let point = start == 0 ? 0 : NSMaxRange(s.rangeOfComposedCharacterSequence(at: start - 1))
        return NSRange(location: point, length: 0)
    }

    mutating func update(_ next: String) {
        guard next != source else { return }
        guard positioned || isModified else { reset(next); return }
        defer {
            source = next
            if !isModified { conflict = false }
            selection = Self.bounded(selection, in: text)
        }
        if text == next { return }
        if source.isEmpty {
            // Première hypothèse pendant une saisie commencée dans la zone vide.
            if next.hasPrefix(text) { text = next }
            else if text.hasPrefix(next) { conflict = true }
            else if !next.isEmpty {
                if text.last?.isWhitespace == false, next.first?.isWhitespace == false { text += " " }
                text += next
            }
            return
        }
        if text.hasPrefix(source), text.utf16.count > source.utf16.count, next.hasPrefix(text) {
            text = next
            return
        }
        // Cas courant du direct : éviter de recalculer deux différences sur
        // plusieurs minutes de texte chaque fois que la parole se poursuit.
        if let head = next.range(of: source, options: [.anchored, .caseInsensitive]), head.upperBound < next.endIndex {
            let tail = next[head.upperBound...]
            if !Self.letter(source.last) || !Self.letter(tail.first) || text.hasSuffix(source) {
                let prefix = String(next[head])
                if prefix != source { update(prefix) }
                append(tail)
                return
            }
        }
        if text.isEmpty {
            // Ne pas ressusciter un passage entièrement effacé à la relecture.
            let before = Self.tokens(source).filter { Self.letter($0.first) }.map { $0.lowercased() }
            let after = Self.tokens(next)
            let words = after.indices.filter { Self.letter(after[$0].first) }
            if !before.isEmpty, words.map({ after[$0].lowercased() }).starts(with: before) {
                if words.count > before.count { text = after[words[before.count]...].joined() }
            } else { conflict = !next.isEmpty }
            return
        }

        let old = Self.tokens(source), local = Self.tokens(text), incoming = Self.tokens(next)
        if isModified {
            // Des espaces communs ne sont pas des points de repère suffisants
            // dans une reformulation complète.
            let anchors = Set(old.filter { Self.letter($0.first) }.map { $0.lowercased() })
            if !anchors.isEmpty && !incoming.contains(where: { anchors.contains($0.lowercased()) }) {
                conflict = true
                return
            }
        }
        let manual = Self.changes(old, local)
        var edits = [(NSRange, String)]()
        let offsets = local.reduce(into: [0]) { $0.append(($0.last ?? 0) + $1.utf16.count) }
        for change in Self.changes(old, incoming) {
            if let overlap = manual.first(where: { $0.touches(change) }) {
                // Une majuscule automatique ne rend pas une correction incertaine.
                if change != overlap && old[change.range].joined().lowercased() != change.value.lowercased() {
                    conflict = true
                }
                continue
            }
            let shift = manual.lazy.filter { $0.range.upperBound <= change.range.lowerBound }
                .reduce(0) { $0 + $1.count - $1.range.count }
            let start = offsets[change.range.lowerBound + shift]
            let end = offsets[change.range.upperBound + shift]
            edits.append((NSRange(location: start, length: end - start), change.value))
        }
        for (range, value) in edits.reversed() {
            if range.length == 0 && range.location == text.utf16.count { append(value[...]); continue }
            // La frappe reste au même endroit, même si un passage antérieur
            // vient d’être allongé ou raccourci par le moteur.
            func moved(_ p: Int) -> Int {
                if p <= range.location { return p }
                if p < NSMaxRange(range) { return range.location + min(p - range.location, value.utf16.count) }
                return p + value.utf16.count - range.length
            }
            let start = moved(selection.location), end = moved(NSMaxRange(selection))
            selection = NSRange(location: start, length: end - start)
            text = (text as NSString).replacingCharacters(in: range, with: value)
        }
    }

    private mutating func append(_ tail: Substring) {
        if !isModified {
            text += tail
        } else if text.isEmpty {
            text = String(tail.drop(while: { $0.isWhitespace || $0.isPunctuation }))
        } else {
            var suffix = tail
            if let head = text.range(of: source, options: [.anchored, .caseInsensitive]) {
                let typed = text[head.upperBound...]
                if !typed.isEmpty, let repeated = suffix.range(of: typed, options: [.anchored, .caseInsensitive]) {
                    suffix = suffix[repeated.upperBound...]
                }
            }
            if text.last?.isPunctuation == true, source.last?.isPunctuation != true {
                let start = suffix.drop(while: { $0.isWhitespace })
                if let mark = start.first, ".,!?;:…".contains(mark) {
                    if text.last != mark { conflict = true }
                    suffix = start.dropFirst()
                }
            }
            if text.last?.isWhitespace == true { suffix = suffix.drop(while: { $0.isWhitespace }) }
            else if source.last?.isWhitespace == true && Self.letter(suffix.first) { text += " " }
            text += suffix
        }
    }

    private static func letter(_ c: Character?) -> Bool { c?.isLetter == true || c?.isNumber == true }

    // Différence par mots entiers, espaces et ponctuation. Un alignement par
    // lettres pourrait injecter la fin d’une autre orthographe dans un nom.
    private static func tokens(_ value: String) -> [String] {
        var result = [String]()
        for c in value {
            if letter(c) && letter(result.last?.last) {
                result[result.count - 1].append(c)
            } else { result.append(String(c)) }
        }
        return result
    }

    private struct Change: Equatable {
        let range: Range<Int>
        let value: String
        let count: Int
        func touches(_ other: Change) -> Bool {
            if range.isEmpty && other.range.isEmpty { return range == other.range }
            return range.lowerBound < other.range.upperBound && other.range.lowerBound < range.upperBound
        }
    }

    private static func changes(_ old: [String], _ new: [String]) -> [Change] {
        var removed = Set<Int>(), added = Set<Int>()
        for change in new.difference(from: old) {
            switch change {
            case .remove(let i, _, _): removed.insert(i)
            case .insert(let i, _, _): added.insert(i)
            }
        }
        var result = [Change](), i = 0, j = 0
        while i < old.count || j < new.count {
            let a = i, b = j
            while removed.contains(i) { i += 1 }
            while added.contains(j) { j += 1 }
            if a != i || b != j {
                // Séparer la suite de la phrase de la dernière syllabe revue.
                if i == old.count, a + 1 == i, b + 1 < j, letter(old[a].first), letter(new[b].first) {
                    result.append(Change(range: a..<i, value: new[b], count: 1))
                    result.append(Change(range: i..<i, value: new[(b + 1)..<j].joined(), count: j - b - 1))
                } else {
                    result.append(Change(range: a..<i, value: new[b..<j].joined(), count: j - b))
                }
            }
            i += 1
            j += 1
        }
        return result
    }
}
