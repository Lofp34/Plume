// Depuis ios, compiler le test par l’entrée standard pour distinguer les deux fichiers homonymes.
// cat Keyboard/DictationEdits.swift Checks/DictationEdits.swift | swiftc -swift-version 5 -parse-as-library - -o .build/ios/edits-check
import Foundation

@main
struct CheckDictationEdits {
    static func main() {
        var edits = DictationEdits()
        var checks = 0
        func verify(_ raw: String, _ expected: String, unresolved: Int = 0, line: UInt = #line) {
            let result = edits.render(raw)
            precondition(result.text == expected && result.unresolved == unresolved,
                         "Ligne \(line), obtenu «\(result.text)», \(result.unresolved) non résolue(s)")
            checks += 1
        }
        func edit(_ visible: String, _ term: String, _ replacement: String,
                  last: Bool = false, reset: Bool = true) {
            if reset { edits = DictationEdits() }
            let range = (visible as NSString).range(of: term, options: last ? .backwards : [])
            precondition(range.location != NSNotFound)
            precondition(edits.replace(in: visible, range: range, with: replacement))
            precondition(!edits.isEmpty)
        }

        let emoji = "👩🏽‍💻👨‍👩‍👧‍👦🇫🇷"
        let accents = "e\u{301}lève"
        let text = emoji + " « L’été », aujourd'hui, Jean‑Paul, \(accents), 2027 !"
        precondition(edits.isEmpty)
        verify(text, text)
        for term in ["L’été", "aujourd'hui", "Jean‑Paul", accents, "2027"] {
            let range = (text as NSString).range(of: term)
            for i in range.location..<NSMaxRange(range) {
                precondition(DictationEdits.wordRange(in: text, at: i) == range)
            }
            precondition(DictationEdits.wordRange(in: text, at: NSMaxRange(range)) == nil)
        }
        for i in -1...emoji.utf16.count {
            precondition(DictationEdits.wordRange(in: text, at: i) == nil)
        }
        for range in [NSRange(location:1,length:1), NSRange(location:NSNotFound,length:1),
                      NSRange(location:0,length:0), NSRange(location:-1,length:2),
                      (text as NSString).range(of:"Jean"), (text as NSString).range(of:"«")] {
            precondition(!edits.replace(in:text, range:range, with:"test"))
        }
        precondition(!edits.replace(in:text, range:(text as NSString).range(of:"2027"), with:" \n "))
        precondition(edits.isEmpty)

        edit(text, "Jean‑Paul", " Jean-Pierre ")
        verify(emoji + " L'été, aujourd’hui, JEAN-PAUL. Élève, 2027 ! Et après ?",
               emoji + " L'été, aujourd’hui, Jean-Pierre. Élève, 2027 ! Et après ?")
        verify("L’été, aujourd’hui, Jean Paul, élève, 2027.", "L’été, aujourd’hui, Jean-Pierre, élève, 2027.")
        edit("On parle de Charl…", "Charl", "Charlène")
        verify("On parle de Charline pour la formation.", "On parle de Charlène pour la formation.")
        verify("On parle de formation.", "On parle de formation.", unresolved:1)
        edit("bonjour charline", "charline", "Charlène")
        verify("bonjour charline", "bonjour Charlène")
        verify("Bonjour, Charline ! On se voit demain.", "Bonjour, Charlène ! On se voit demain.")
        verify("Bonjour Charlène, on se voit demain.", "Bonjour Charlène, on se voit demain.")
        verify("Bonjour.", "Bonjour.", unresolved:1)
        verify("", "", unresolved:1)
        verify("Bonjour, Charline !", "Bonjour, Charlène !")

        edit("J’appelle Marc demain", "Marc", "Max")
        verify("Euh, j'appelle Marque demain matin.", "Euh, j'appelle Max demain matin.")
        verify("J’appelle demain matin.", "J’appelle demain matin.", unresolved:1)
        verify("J’appelle mon collègue Marc demain", "J’appelle mon collègue Max demain")
        edit("Luc appelle Paul puis Paul rappelle Luc", "Paul", "Léa", last:true)
        verify("Luc appelle Paul, puis Paul rappelle Luc.", "Luc appelle Paul, puis Léa rappelle Luc.")
        verify("Ce soir, Luc appelle Paul, puis Paul rappelle Luc !", "Ce soir, Luc appelle Paul, puis Léa rappelle Luc !")
        verify("Luc appelle Paul.", "Luc appelle Paul.", unresolved:1)
        verify("Paul rappelle Luc demain.", "Léa rappelle Luc demain.")
        edit("Je dis oui oui", "oui", "non", last:true)
        verify("Je dis oui, oui et merci.", "Je dis oui, non et merci.")
        verify("Je dis oui.", "Je dis oui.", unresolved:1)
        edit("je dis oui oui demain", "oui", "non")
        verify("Je dis oui demain.", "Je dis oui demain.", unresolved:1)
        edit("Je passe par Paris et puis je passe par Nantes et puis", "Paris", "Lyon")
        verify("Demain, Paris et puis je passe par Nantes et puis…", "Demain, Lyon et puis je passe par Nantes et puis…")
        edit("je dis Marc puis je dis Luc", "Marc", "Luc")
        verify("Je dis Luc.", "Je dis Luc.", unresolved:1)
        edit("je dis Marc puis je dis Marc", "Marc", "Max", last:true)
        verify("Je dis Marc.", "Je dis Marc.", unresolved:1)
        edit("Paul", "Paul", "Jean")
        verify("Paul, Paul", "Paul, Paul", unresolved:1)

        edit("merci", "merci", "merci beaucoup")
        verify("merci beaucoup", "merci beaucoup")
        verify("merci beaucoup à tous", "merci beaucoup à tous")
        edit("Je donne dix", "dix", "10 €")
        verify("Je donne 10 € par mois.", "Je donne 10 € par mois.")
        edit("Écrire plume", "plume", "#Plume")
        verify("Écrire #Plume dès maintenant.", "Écrire #Plume dès maintenant.")
        edit("Je vois Simon lundi", "Simon", "Jean Pierre")
        edit("Je vois Jean Pierre lundi", "Pierre", "Paul", reset:false)
        verify("Je vois Simon lundi à midi.", "Je vois Jean Paul lundi à midi.")
        verify("Je vois Jean Pierre lundi à midi.", "Je vois Jean Paul lundi à midi.")
        verify("Je vois Jean Paul lundi à midi.", "Je vois Jean Paul lundi à midi.")

        edit("Je vois Léa à Lyon", "Léa", "Maëlle")
        edit("Je vois Maëlle à Lyon", "Maëlle", "Élise", reset:false)
        edit("Je vois Élise à Lyon", "Lyon", "Bordeaux", reset:false)
        verify("Je vois Léa à Lyon.", "Je vois Élise à Bordeaux.")
        verify("Je vois Maëlle à Lyon demain.", "Je vois Élise à Bordeaux demain.")
        verify("Je vois Élise à Bordeaux demain.", "Je vois Élise à Bordeaux demain.")
        verify("À Lyon.", "À Bordeaux.", unresolved:1)
        verify("", "", unresolved:2)

        print("Plages UTF-16 et \(checks) relectures vérifiées.")
    }
}
