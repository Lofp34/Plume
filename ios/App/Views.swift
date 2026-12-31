import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

private enum Panel: String, Identifiable {
    case guide, dictionary, history, original
    var id: String { rawValue }
}

private final class Screen: ObservableObject {
    @Published var panel: Panel?
    @Published var copied = false
    @Published var rule = Rule(from:"",to:"")
    @Published var pairing = ""
    @Published var deletion: Draft?
    private var hold: Timer?
    private var down = false
    private var repeated = false
    private var previous = Date.distantPast
    func begin(_ studio: Studio) {
        guard !down else { return }
        down = true
        repeated = false
        hold = Timer.scheduledTimer(withTimeInterval:0.46,repeats:false) { [weak self,weak studio] _ in
            guard let self, self.down else { return }
            self.repeated = true
            self.previous = .distantPast
            studio?.undo()
            self.hold = Timer.scheduledTimer(withTimeInterval:0.24,repeats:true) { [weak studio] _ in studio?.undo() }
        }
    }
    func end(_ studio: Studio) {
        if !repeated && down {
            let double = Date().timeIntervalSince(previous)<0.32
            previous = double ? .distantPast : Date()
            studio.undo(double:double)
        }
        cancel()
    }
    func cancel() { hold?.invalidate(); hold=nil; down=false }
    func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType:.string)
        #endif
        copied = true
        DispatchQueue.main.asyncAfter(deadline:.now()+1.6) { [weak self] in self?.copied=false }
    }
}

struct ContentView: View {
    @ObservedObject var studio: Studio
    @StateObject private var screen = Screen()
    @FocusState private var writing: Bool
    @Environment(\.scenePhase) private var scenePhase
    #if os(iOS)
    @Environment(\.verticalSizeClass) private var vertical
    private var small: Bool { vertical == .compact }
    #else
    private var small: Bool { false }
    #endif
    private var heading: some View {
        HStack(spacing:4) {
            Image(systemName:"feather").foregroundStyle(.blue)
            VStack(alignment:.leading, spacing:0) {
                Text("Plume").font(.system(size:28,weight:.bold,design:.serif))
                Text("Version \(PlumeVersion.number)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .accessibilityIdentifier("plume.version")
            }
            Spacer()
            Button { screen.panel = .guide } label: { Image(systemName:"info.circle").frame(width:40,height:44) }.accessibilityLabel("Aide")
            Button { screen.rule=Rule(from:"",to:"");screen.panel = .dictionary } label: { Image(systemName:"book").frame(width:40,height:44) }.accessibilityLabel("Mon lexique")
            Button { screen.panel = .history } label: { Image(systemName:"clock.arrow.circlepath").frame(width:40,height:44) }.accessibilityLabel("Mes brouillons")
            Button { studio.open() } label: { Image(systemName:"square.and.pencil").frame(width:40,height:44) }.accessibilityLabel("Nouveau texte")
        }.disabled(studio.busy)
    }
    private var recorder: some View {
        let live = studio.phase == .live
        return HStack(spacing:16) {
            Group {
                if live { Text(studio.duration).font(.body.monospacedDigit()).foregroundStyle(.red) }
                else { Image(systemName:"waveform").font(.title2).foregroundStyle(.blue) }
            }.frame(maxWidth:.infinity)
            Button {
                if live { studio.stop() } else { studio.start() }
            } label:{
                Image(systemName:live ? "stop.fill" : "mic.fill")
                    .font(.system(size:27)).foregroundStyle(.white)
                    .frame(width:small ? 52:72,height:small ? 52:72)
                    .background(live ? Color.red : Color.blue,in:Circle())
            }.disabled(studio.phase == .preparing || studio.phase == .finishing)
                .accessibilityLabel(live ? "Arrêter la dictée" : "Dicter")
            Group {
                if live {
                    Image(systemName:"delete.left").font(.title2).foregroundStyle(.blue)
                        .frame(width:60,height:50).background(Color.blue.opacity(0.10),in:RoundedRectangle(cornerRadius:14))
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance:0).onChanged { _ in screen.begin(studio) }.onEnded { _ in screen.end(studio) })
                        .onDisappear {screen.cancel()}
                        .accessibilityElement().accessibilityLabel("Effacer le dernier mot").accessibilityAddTraits(.isButton)
                        .accessibilityAction {studio.undo()}.accessibilityAction(named:"Effacer la dernière phrase") {studio.undo(sentence:true)}
                } else { Image(systemName:"waveform").font(.title2).foregroundStyle(.blue) }
            }.frame(maxWidth:.infinity)
        }
    }
    private var status: String {
        switch studio.phase {
        case .idle: return studio.draft.text.isEmpty ? "Dicter" : "Continuer à dicter"
        case .preparing: return "Préparation du micro…"
        case .live: return "Micro actif · Arrêter la dictée"
        case .finishing: return "Relecture…"
        }
    }
    var body: some View {
        VStack(spacing:small ? 6:14) {
            if !writing && !small { heading }
            if !writing {
                Picker("Format",selection:Binding(get:{studio.draft.mode},set:{studio.format(mode:$0)})) {
                    ForEach(Mode.allCases,id:\.self) { Text($0.label).tag($0) }
                }.pickerStyle(.segmented).disabled(studio.busy)
            }
            if studio.busy {
                ScrollViewReader { reader in
                    ScrollView {
                        Text(studio.text.isEmpty ? "Je t’écoute…" : studio.text).frame(maxWidth:.infinity,alignment:.leading)
                        Color.clear.frame(height:1).id("fin")
                    }.onChange(of:studio.preview) { _,_ in reader.scrollTo("fin",anchor:.bottom) }
                }
            } else {
                TextEditor(text:Binding(get:{studio.draft.text},set:{studio.edit($0)}))
                    .focused($writing).autocorrectionDisabled().scrollContentBackground(.hidden)
                    .overlay(alignment:.topLeading) {
                        if studio.draft.text.isEmpty { Text("Écris ou dicte ton texte…").italic().foregroundStyle(.secondary).padding(6).allowsHitTesting(false) }
                    }.frame(minHeight:56)
            }
            if !studio.banner.isEmpty && !writing { Text(studio.banner).font(.footnote).foregroundStyle(.secondary) }
            if !small || writing {
                HStack {
                    Toggle("Mise en forme auto",isOn:Binding(get:{studio.auto},set:{studio.format(automatic:$0)})).toggleStyle(.switch).fixedSize().tint(.blue).disabled(studio.busy)
                    Spacer()
                    if writing { Button("Terminé"){ writing=false;studio.format() } }
                    else { Text("\(studio.text.count) car.").foregroundStyle(.secondary) }
                }.font(.subheadline)
            }
            if !writing {
                Divider()
                recorder
                Text(status).font(.subheadline.weight(.semibold))
                if !small && studio.phase == .live { Text("Tu peux passer dans X et sélectionner le clavier Plume.").font(.footnote).foregroundStyle(.secondary) }
                if !studio.busy {
                    HStack {
                        Button("Original") {screen.panel = .original}.disabled(studio.draft.raw.isEmpty).buttonStyle(.bordered)
                        Button {studio.shareDraft()} label:{Image(systemName:"keyboard")}.accessibilityLabel("Transmettre le texte au clavier Plume").buttonStyle(.bordered).disabled(!studio.canShare || studio.draft.text.isEmpty)
                        Button {studio.format();screen.copy(studio.draft.text)} label: {Label(screen.copied ? "Copié":"Copier",systemImage:screen.copied ? "checkmark":"doc.on.doc").frame(maxWidth:.infinity)}.buttonStyle(.borderedProminent).disabled(studio.draft.text.isEmpty)
                    }.controlSize(.large)
                }
            }
        }
        .font(.body).padding(.horizontal,16).padding(.vertical,small ? 4:14)
        .onChange(of:writing) { _,active in if !active {studio.format()} }
        .onChange(of:scenePhase, initial:true) { _,phase in
            if phase == .active { studio.refreshLexicon() }
        }
        .sheet(item:$screen.panel) { panel in
            NavigationStack {
                Group {
                    switch panel {
                    case .guide: guide
                    case .dictionary: dictionary
                    case .history: history
                    case .original:
                        ScrollView { Text(studio.draft.raw).textSelection(.enabled).padding() }
                        Button(screen.copied ? "Copié":"Copier l’original") {screen.copy(studio.draft.raw)}.padding()
                    }
                }
                .toolbar { ToolbarItem(placement:.confirmationAction){Button("Fermer"){screen.panel=nil}} }
            }
        }
    }

    private var history: some View {
        List {
            if studio.drafts.isEmpty {Text("Aucun brouillon enregistré.")}
            ForEach(studio.drafts) { item in
                HStack {
                    Button { studio.open(item);screen.panel=nil } label:{
                        VStack(alignment:.leading) {
                            Text(item.text.isEmpty ? item.raw:item.text).lineLimit(3)
                            Text(item.date,style:.date).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button(role:.destructive) { screen.deletion=item } label:{Image(systemName:"trash")}.accessibilityLabel("Supprimer le brouillon")
                }.buttonStyle(.borderless)
            }
        }.navigationTitle("Mes brouillons")
        .alert("Supprimer ce brouillon et son original ?",isPresented:Binding(get:{screen.deletion != nil},set:{if !$0 {screen.deletion=nil}}),presenting:screen.deletion) { draft in
            Button("Supprimer",role:.destructive){studio.removeDraft(draft)}
            Button("Annuler",role:.cancel){}
        }
    }
    private var syncSection: some View {
        Section("Synchronisation") {
            if studio.linked {
                Button("Synchroniser maintenant") { studio.refreshLexicon() }.disabled(studio.syncing)
                Button("Déconnecter cet appareil") { studio.disconnectLexicon() }
            } else {
                SecureField("Code personnel",text:$screen.pairing)
                    .autocorrectionDisabled()
                    .disabled(studio.syncing)
                Button("Relier cet appareil") {
                    studio.refreshLexicon(screen.pairing)
                    screen.pairing = ""
                }.disabled(studio.syncing || screen.pairing.isEmpty)
            }
            if !studio.syncMessage.isEmpty {
                Text(studio.syncMessage).font(.subheadline).accessibilityLabel(studio.syncMessage)
            }
            Text(studio.linked
                 ? "Seul le lexique chiffré est synchronisé. Les modifications hors ligne seront reprises à la prochaine ouverture de Plume."
                 : "Colle le code de ton lexique Plume pour réunir tes corrections. Les brouillons et l’audio restent sur l’appareil.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
    private var dictionary: some View {
        Form {
            if LexiconAPI.endpoint != nil { syncSection }
            Section("Correction") {
                TextField("Ce que Plume entend",text:$screen.rule.from)
                TextField("Ce que Plume doit écrire",text:$screen.rule.to)
                Button("Enregistrer") {
                    var r=screen.rule
                    r.from=Rule.clean(r.from)
                    r.to=Rule.clean(r.to)
                    if !r.from.isEmpty && !r.to.isEmpty {
                        studio.saveLexicon([r]+studio.lexicon.filter{$0.id != r.id && $0.key != r.key})
                        screen.rule=Rule(from:"",to:"")
                    }
                }.disabled(screen.rule.from.isEmpty || screen.rule.to.isEmpty || screen.rule.from.utf16.count>100 || screen.rule.to.utf16.count>100)
            }.autocorrectionDisabled().disabled(studio.syncing && !studio.linked)
            Section("Touche une ligne pour la modifier") {
                ForEach(studio.lexicon) { rule in
                    HStack {
                        Button {var changes=studio.lexicon; if let i=changes.firstIndex(where:{$0.id==rule.id}) {changes[i].enabled.toggle();studio.saveLexicon(changes)}} label:{Image(systemName:rule.enabled ? "checkmark.circle.fill":"circle")}.accessibilityLabel("Activer la règle")
                        Button(rule.from+" → "+rule.to){screen.rule=rule}
                        Spacer()
                        Button(role:.destructive){studio.saveLexicon(studio.lexicon.filter{$0.id != rule.id})} label:{ Image(systemName:"trash") }.accessibilityLabel("Supprimer la règle")
                    }.buttonStyle(.borderless)
                }
            }.disabled(studio.syncing && !studio.linked)
        }.navigationTitle("Mon lexique")
            .onAppear { studio.refreshLexicon() }
            .onDisappear { screen.pairing = "" }
    }
    private var guide: some View {
        List {
            LabeledContent("Version de Plume", value: PlumeVersion.number)
                .textSelection(.enabled)
            Section("Depuis X ou une autre app") {
                Text("Ajoute Plume dans Réglages › Général › Clavier › Claviers. Pour enregistrer les corrections depuis le clavier, arrêter la prise et effacer un mot dicté, autorise l’accès complet de Plume. Cet accès est facultatif pour corriger et insérer le texte.")
                Text("Démarre la dictée dans Plume. Dès que « Micro actif » apparaît, passe dans X. Choisis Plume avec le globe de l’iPhone. Touche le texte pour placer le curseur et écrire, même si la zone est vide. Le carré rouge arrête la dictée. Sans accès complet, arrête-la dans Plume. Relis, puis touche « Insérer ».")
                Text("Pour retenir une orthographe, touche deux fois le mot dans l’aperçu ou place le curseur dans le mot et touche « Corriger ». Tape la bonne orthographe puis choisis « Corriger et retenir ». Le livre ouvre le lexique.")
                Text("Après insertion, tu écris directement dans la réponse. Tu peux aussi toucher l’icône du clavier pour ce mode. Sélectionne un mot dans la réponse, puis touche « Corriger la sélection » pour le mémoriser. La touche avec l’onde sonore te ramène à la dictée.")
                Text("La dernière prise est disponible pendant dix minutes. Le bouton clavier de l’app transmet tout le brouillon à la place. Plume ne publie rien.")
            }
            Section("Pendant la dictée") {
                Text("Un appui à droite du micro efface un mot. Maintiens pour continuer, ou touche deux fois pour retirer la dernière phrase. Le micro s’arrête après cinq minutes ou si iOS interrompt la session. Dans ce cas, tu peux insérer ce qui a déjà été reconnu et démarrer une nouvelle prise dans Plume.")
            }
            Section("Traitement local") {
                Text("Tes brouillons et ta voix restent sur l’appareil. Le clavier reçoit la dernière prise et le lexique. Il lit uniquement la sélection que tu lui demandes de corriger dans l’autre app. Il ne conserve pas tes frappes et ne contacte aucun serveur. La synchronisation du lexique chiffré est facultative et nécessite un serveur configuré dans l’app.")
                if let url=Bundle.main.url(forResource:"licences",withExtension:"txt"),let notice=try? String(contentsOf:url,encoding:.utf8){
                    DisclosureGroup("Licences et crédits"){Text(notice).font(.footnote)}
                }
            }
        }.navigationTitle("Utiliser Plume")
    }
}

@main
struct PlumeApp: App {
    @StateObject private var studio = Studio()
    var body: some Scene { WindowGroup { ContentView(studio:studio) } }
}
