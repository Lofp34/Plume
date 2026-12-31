import Foundation

/// Corrections d’une seule prise. Les positions UIKit ne sont valables que sur le texte
/// affiché au moment du toucher. Chaque relecture repart du texte fourni par le moteur.
struct DictationEdits {
    private struct Word {
        let key: String
        let range: NSRange
    }

    private static func words(_ text: String) -> [Word] {
        var result: [Word] = []
        var key = "", offset = 0, start = 0, end = 0
        var connector: Character?
        func finish() {
            guard !key.isEmpty else { return }
            result.append(Word(key: key.lowercased(), range: NSRange(location: start, length: end - start)))
            key = ""
            connector = nil
        }
        // Parcourir les graphèmes entiers évite de sélectionner un fragment d’emoji
        // ou de perdre l’accent combiné d’une lettre quand on repasse en UTF-16.
        for c in text {
            let width = c.utf16.count
            switch c {
            case "'", "’", "ʼ", "-", "‐", "‑":
                if connector != nil { finish() }
                else if !key.isEmpty { connector = (c == "'" || c == "’" || c == "ʼ") ? "'" : "-" }
            case _ where c.isLetter || c.isNumber:
                if key.isEmpty { start = offset }
                if let join = connector { key.append(join); connector = nil }
                key.append(c)
                end = offset + width
            default:
                finish()
            }
            offset += width
        }
        finish()
        return result
    }

    static func wordRange(in text: String, at utf16Offset: Int) -> NSRange? {
        guard utf16Offset >= 0, utf16Offset < text.utf16.count else { return nil }
        return words(text).first { NSLocationInRange(utf16Offset, $0.range) }?.range
    }

    private struct Edit {
        let before: [String]
        let index: Int
        var replacement: String
        // Le lexique peut avoir appliqué la correction, y compris une version antérieure.
        var readings: [[String]]

        mutating func remember(_ keys: [String]) {
            if !readings.contains(keys) { readings.append(keys) }
            // Le moteur écrit parfois « Jean-Paul » en deux mots à la relecture.
            let split = keys.flatMap { $0.split(whereSeparator: { $0 == "-" || $0 == "'" }).map(String.init) }
            if split != keys, !readings.contains(split) { readings.append(split) }
        }

        /// Les voisins immédiats priment sur les mots éloignés. Deux côtés concordants
        /// valent davantage qu’un seul, même si le début de la dictée a été réécrit.
        private func evidence(at old: Int, for span: Range<Int>, in now: [String]) -> Int {
            func side(_ i: Int, _ j: Int, _ step: Int) -> Int {
                var i = i, j = j, hits = 0
                while hits < 5, before.indices.contains(i), now.indices.contains(j), before[i] == now[j] {
                    hits += 1
                    i += step
                    j += step
                }
                return hits == 0 ? 0 : 5 + hits
            }
            return side(old - 1, span.lowerBound - 1, -1) + side(old + 1, span.upperBound, 1)
        }

        func locate(in now: [String]) -> Range<Int>? {
            guard !now.isEmpty else { return nil }
            if now == before { return index..<(index + 1) }
            // Un ajout à droite conserve aussi le rang des répétitions intérieures.
            // Une correction longue peut, elle, déborder sur cette nouvelle fin.
            if before.count > 1, now.count > before.count, now.starts(with: before),
               now[before.count] != before.last, readings.allSatisfy({ $0.count == 1 }) {
                return index..<(index + 1)
            }
            var matches: [(range: Range<Int>, score: Int)] = []
            var inferred: [(range: Range<Int>, score: Int)] = []
            for i in now.indices {
                for reading in readings where reading.first == now[i] && now[i...].starts(with: reading) {
                    let span = i..<(i + reading.count)
                    matches.append((span, evidence(at: index, for: span, in: now)))
                }
                // Au milieu, exiger les deux voisins. Le dernier mot en direct peut
                // être encore incomplet, mais sa suite doit garder le même début.
                let left = index > 0 && i > 0 && before[index-1] == now[i-1]
                let right = index + 1 < before.count && i + 1 < now.count && before[index+1] == now[i+1]
                let continued = index + 1 == before.count && (left || (index == 0 && i == 0)) &&
                    before[index].count >= 3 && now[i].hasPrefix(before[index])
                if ((left && right) || continued) && !readings.contains(where: { $0.first == now[i] }) {
                    let span = i..<(i + 1)
                    inferred.append((span, evidence(at: index, for: span, in: now)))
                }
            }
            // Une autre phrase peut présenter les mêmes voisins. Ne jamais
            // sacrifier un mot reconnu au profit d’une simple déduction.
            if matches.isEmpty { matches = inferred }
            else if !inferred.isEmpty && matches.allSatisfy({ $0.score == 0 }) { return nil }
            guard let best = matches.map(\.score).max() else { return nil }
            let tied = matches.filter { $0.score == best }
            // « merci » → « merci beaucoup » : si la version longue est déjà là,
            // elle englobe la courte. Deux plages distinctes restent ambiguës.
            guard let winner = tied.max(by: { $0.range.count < $1.range.count })?.range,
                  tied.allSatisfy({ winner.lowerBound <= $0.range.lowerBound && winner.upperBound >= $0.range.upperBound })
            else { return nil }

            // Contrôle inverse : si la relecture a fusionné deux occurrences, le
            // seul mot restant peut tout aussi bien appartenir à une autre place.
            for other in before.indices where other != index {
                let same = before[other] == before[index]
                if same && abs(other - index) == 1 && now[winner.lowerBound] == before[index] {
                    let neighbour = winner.lowerBound + (other - index)
                    if !now.indices.contains(neighbour) || now[neighbour] != before[index] { return nil }
                }
                if same || before[other] == now[winner.lowerBound] {
                    if evidence(at: other, for: winner, in: now) >= best { return nil }
                }
            }
            return winner
        }
    }

    private var edits: [Edit] = []
    init() {}
    var isEmpty: Bool { edits.isEmpty }

    private static func range(of span: Range<Int>, in tokens: [Word], text: String, edit: Edit) -> NSRange {
        let range = NSUnionRange(tokens[span.lowerBound].range, tokens[span.upperBound - 1].range)
        // Les symboles extérieurs ne font pas partie des mots. Éviter de doubler
        // un « # » ou un « € » déjà présent dans la correction apprise.
        let value = edit.replacement
        let parts = words(value)
        guard let first = parts.first, let last = parts.last, parts.count == span.count,
              first.range.location > 0 || NSMaxRange(last.range) < value.utf16.count else { return range }
        let start = range.location - first.range.location
        let whole = NSRange(location: start, length: value.utf16.count)
        if start >= 0, NSMaxRange(whole) >= NSMaxRange(range), NSMaxRange(whole) <= text.utf16.count,
           (text as NSString).substring(with: whole) == value { return whole }
        return range
    }

    mutating func replace(in text: String, range: NSRange, with replacement: String) -> Bool {
        let tokens = Self.words(text)
        let value = replacement.trimmingCharacters(in: .whitespacesAndNewlines)
        let newWords = Self.words(value).map(\.key)
        guard !newWords.isEmpty, let index = tokens.firstIndex(where: { $0.range == range }) else { return false }
        let keys = tokens.map(\.key)
        // Une seconde retouche d’un même mot modifie la correction initiale.
        // Elle n’ajoute donc ni dépendance fragile, ni deuxième erreur à résoudre.
        for n in edits.indices.reversed() {
            guard let span = edits[n].locate(in: keys), span.contains(index) else { continue }
            let old = Self.range(of: span, in: tokens, text: text, edit: edits[n])
            guard (text as NSString).substring(with: old) == edits[n].replacement else { continue }
            let relative = NSRange(location: range.location - old.location, length: range.length)
            let updated = (edits[n].replacement as NSString).replacingCharacters(in: relative, with: value)
            edits[n].replacement = updated
            edits[n].remember(Self.words(updated).map(\.key))
            return true
        }
        var edit = Edit(before: keys, index: index, replacement: value, readings: [])
        edit.remember([keys[index]])
        edit.remember(newWords)
        edits.append(edit)
        return true
    }

    func render(_ source: String) -> (text: String, unresolved: Int) {
        guard !isEmpty else { return (source, 0) }
        var text = source, unresolved = 0
        for edit in edits {
            let tokens = Self.words(text)
            guard let span = edit.locate(in: tokens.map(\.key)) else {
                unresolved += 1
                continue
            }
            let range = Self.range(of: span, in: tokens, text: text, edit: edit)
            text = (text as NSString).replacingCharacters(in: range, with: edit.replacement)
        }
        return (text, unresolved)
    }
}
