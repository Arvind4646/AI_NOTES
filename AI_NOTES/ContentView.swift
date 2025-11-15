//
//  ContentView.swift
//  AI_NOTES
//
//  Created by Arvind Rawat on 14/11/25.
//

import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import PDFKit

// MARK: - Models

@Model
final class Note: Identifiable {
    @Attribute(.unique) var id: UUID
    var title: String
    var content: String
    var createdAt: Date
    var updatedAt: Date
    var tags: [Tag]
    var versions: [NoteVersion]

    init(id: UUID = .init(), title: String = "", content: String = "", createdAt: Date = Date(), updatedAt: Date = Date(), tags: [Tag] = [], versions: [NoteVersion] = []) {
        self.id = id
        self.title = title
        self.content = content
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.tags = tags
        self.versions = versions
    }
}

@Model
final class Tag: Identifiable {
    @Attribute(.unique) var id: UUID
    var name: String
    var notes: [Note]

    init(id: UUID = .init(), name: String) {
        self.id = id
        self.name = name
        self.notes = []
    }
}

@Model
final class NoteVersion: Identifiable {
    @Attribute(.unique) var id: UUID
    var noteID: UUID
    var content: String
    var createdAt: Date

    init(id: UUID = .init(), noteID: UUID, content: String, createdAt: Date = Date()) {
        self.id = id
        self.noteID = noteID
        self.content = content
        self.createdAt = createdAt
    }
}

// MARK: - Persistence Container

final class PersistenceController {
    static let shared = PersistenceController()
    let container: ModelContainer

    private init() {
        container = try! ModelContainer(for: Note.self, Tag.self, NoteVersion.self)

    }
}

// MARK: - ViewModels

@MainActor
final class NotesViewModel: ObservableObject {
    @Published var notes: [Note] = []
    @Published var tags: [Tag] = []
    @Published var selectedNotes: Set<UUID> = []

    let modelContext: ModelContext

    init(context: ModelContext) {
        self.modelContext = context
        fetchNotes()
        fetchTags()
    }

    func fetchNotes() {
        let req = FetchDescriptor<Note>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        if let res = try? modelContext.fetch(req) {
            notes = res
        }
    }

    func fetchTags() {
        let req = FetchDescriptor<Tag>(sortBy: [SortDescriptor(\.name, order: .forward)])
        if let res = try? modelContext.fetch(req) {
            tags = res
        }
    }

    func createNote(title: String = "", content: String = "") -> Note {
        let note = Note(title: title, content: content)
        modelContext.insert(note)
        try? modelContext.save()
        fetchNotes()
        return note
    }

    func delete(_ note: Note) {
        modelContext.delete(note)
        try? modelContext.save()
        fetchNotes()
    }

    func addTag(name: String) -> Tag {
        if let existing = tags.first(where: { $0.name == name }) { return existing }
        let tag = Tag(name: name)
        modelContext.insert(tag)
        try? modelContext.save()
        fetchTags()
        return tag
    }
}

// Placeholder to allow @StateObject with default init while loading real VM
@MainActor
final class NotesViewModelPlaceholder: ObservableObject {
    @Published var notes: [Note] = []
    @Published var tags: [Tag] = []
    @Published var selectedNotes: Set<UUID> = []
    @Published var isReady: Bool = false

    private var realVM: NotesViewModel?

    func replace(with vm: NotesViewModel) {
        realVM = vm
        notes = vm.notes
        tags = vm.tags
        selectedNotes = vm.selectedNotes
        isReady = true
    }

    func createNote(title: String = "", content: String = "") -> Note {
        guard let realVM = realVM else { return Note() }
        let note = realVM.createNote(title: title, content: content)
        notes = realVM.notes
        return note
    }

    func delete(_ note: Note) {
        realVM?.delete(note)
        if let realVM = realVM {
            notes = realVM.notes
        }
    }
}

@MainActor
final class NoteEditorViewModel: ObservableObject {
    @Published var note: Note
    @Published var isSaving: Bool = false

    private let modelContext: ModelContext

    init(note: Note, context: ModelContext) {
        self.note = note
        self.modelContext = context
    }

    func saveSnapshotForVersion() {
        let version = NoteVersion(noteID: note.id, content: note.content, createdAt: Date())
        modelContext.insert(version)
        note.versions.append(version)
    }

    func autosave() async {
        isSaving = true
        note.updatedAt = Date()
        try? modelContext.save()
        isSaving = false
    }

    func updateTitle(_ title: String) {
        note.title = title
        note.updatedAt = Date()
        try? modelContext.save()
    }

    func updateContent(_ content: String) {
        note.content = content
        note.updatedAt = Date()
        try? modelContext.save()
    }
}

// MARK: - Rich Text Editor (UIViewRepresentable using UITextView)

struct RichTextEditor: UIViewRepresentable {
    @Binding var attributedTextData: Data

    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        tv.isEditable = true
        tv.isScrollEnabled = true
        tv.delegate = context.coordinator
        tv.font = UIFont.preferredFont(forTextStyle: .body)
        tv.adjustsFontForContentSizeCategory = true
        tv.backgroundColor = UIColor.clear

        let toolbar = UIToolbar()
        toolbar.sizeToFit()
        let flexible = UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil)
        let bold = UIBarButtonItem(title: "B", style: .plain, target: context.coordinator, action: #selector(Coordinator.boldTapped))
        let italic = UIBarButtonItem(title: "I", style: .plain, target: context.coordinator, action: #selector(Coordinator.italicTapped))
        let bullet = UIBarButtonItem(title: "•", style: .plain, target: context.coordinator, action: #selector(Coordinator.bulletTapped))
        toolbar.items = [bold, flexible, italic, flexible, bullet]
        tv.inputAccessoryView = toolbar

        if let attributed = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSAttributedString.self, from: attributedTextData) {
            tv.attributedText = attributed
        }

        return tv
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        if let attributed = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSAttributedString.self, from: attributedTextData),
        uiView.attributedText != attributed {
            uiView.attributedText = attributed
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    class Coordinator: NSObject, UITextViewDelegate {
        var parent: RichTextEditor

        init(parent: RichTextEditor) { self.parent = parent }

        func textViewDidChange(_ textView: UITextView) {
            if let data = try? NSKeyedArchiver.archivedData(withRootObject: textView.attributedText!, requiringSecureCoding: false) {
                parent.attributedTextData = data
            }
        }

        @objc func boldTapped() {
            toggleTrait(.traitBold)
        }

        @objc func italicTapped() {
            toggleTrait(.traitItalic)
        }

        @objc func bulletTapped() {
            guard let tv = UIResponder.currentFirst() as? UITextView else { return }
            let selectedRange = tv.selectedRange
            let text = tv.text as NSString
            let paragraphRange = text.paragraphRange(for: selectedRange)
            let paragraph = text.substring(with: paragraphRange)
            let bulletParagraph = paragraph.replacingOccurrences(of: "^", with: "• ", options: .regularExpression)
            tv.replace(tv.textRange(from: tv.position(from: tv.beginningOfDocument, offset: paragraphRange.location)!, to: tv.position(from: tv.beginningOfDocument, offset: paragraphRange.location + paragraphRange.length)!)!, withText: bulletParagraph)
            textViewDidChange(tv)
        }

        private func toggleTrait(_ trait: UIFontDescriptor.SymbolicTraits) {
            guard let tv = UIResponder.currentFirst() as? UITextView else { return }
            let range = tv.selectedRange
            guard range.length > 0 else { return }
            let attributed = NSMutableAttributedString(attributedString: tv.attributedText)
            attributed.enumerateAttribute(.font, in: range, options: []) { value, subRange, _ in
                if let font = value as? UIFont {
                    var traits = font.fontDescriptor.symbolicTraits
                    if traits.contains(trait) { traits.remove(trait) } else { traits.insert(trait) }
                    if let desc = font.fontDescriptor.withSymbolicTraits(traits) {
                        let newFont = UIFont(descriptor: desc, size: font.pointSize)
                        attributed.addAttribute(.font, value: newFont, range: subRange)
                    }
                }
            }
            tv.attributedText = attributed
            tv.selectedRange = range
            textViewDidChange(tv)
        }
    }
}

// Utility to find current first responder
extension UIResponder {
    private weak static var _currentFirstResponder: UIResponder? = nil
    static func currentFirst() -> UIResponder? {
        _currentFirstResponder = nil
        UIApplication.shared.sendAction(#selector(_trapFirstResponder(_:)), to: nil, from: nil, for: nil)
        return _currentFirstResponder
    }
    @objc private func _trapFirstResponder(_ sender: Any) { UIResponder._currentFirstResponder = self }
}

// MARK: - AI Service (OpenAI example)

enum AIModelProvider {
    case openAI(apiKey: String)
}

final class AIService {
    private let provider: AIModelProvider
    init(provider: AIModelProvider) { self.provider = provider }

    func rewrite(text: String, tone: String? = nil) async throws -> String {
        switch provider {
        case .openAI(let key):
            return try await openAIComplete(prompt: "Rewrite the following note to improve clarity, grammar, and structure:\n\n" + text, apiKey: key)
        }
    }

    func summarize(text: String) async throws -> String {
        switch provider {
        case .openAI(let key):
            return try await openAIComplete(prompt: "Summarize the following note in concise bullet points:\n\n" + text, apiKey: key)
        }
    }

    private func openAIComplete(prompt: String, apiKey: String) async throws -> String {
        let url = URL(string: "https://api.openai.com/v1/chat/completions")!
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.addValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.addValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": "gpt-4o-mini",
            "messages": [["role": "user", "content": prompt]],
            "max_tokens": 1000
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await URLSession.shared.data(for: req)
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
        let choices = json["choices"] as? [[String: Any]],
        let message = choices.first?["message"] as? [String: Any],
        let content = message["content"] as? String {
            return content
        }
        throw URLError(.badServerResponse)
    }
}

// MARK: - PDF Generation

struct PDFGenerator {
    static func createPDF(from notes: [Note], pageSize: CGSize = CGSize(width: 595, height: 842)) -> Data {
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: "Notes Export"]
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: pageSize), format: format)

        return renderer.pdfData { ctx in
            for note in notes {
                ctx.beginPage()
                var y: CGFloat = 40
                let sidePadding: CGFloat = 40
                let titleAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 20, weight: .bold)]
                let subtitleAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 14, weight: .semibold)]
                let bodyAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 12)]

                let title = NSAttributedString(string: note.title + "\n", attributes: titleAttrs)
                title.draw(at: CGPoint(x: sidePadding, y: y))
                y += title.size().height + 8

                let created = NSAttributedString(string: "Created: \(note.createdAt)\nUpdated: \(note.updatedAt)\n\n", attributes: subtitleAttrs)
                created.draw(at: CGPoint(x: sidePadding, y: y))
                y += created.size().height + 8

                let body = NSAttributedString(string: note.content, attributes: bodyAttrs)
                let rect = CGRect(x: sidePadding, y: y, width: pageSize.width - sidePadding * 2, height: pageSize.height - y - sidePadding)
                body.draw(in: rect)
            }
        }
    }
}

// MARK: - Views

struct NotesListView: View {
    @StateObject private var vm = NotesViewModelPlaceholder()

    var body: some View {
        NavigationView {
            if vm.isReady {
                List(selection: $vm.selectedNotes) {
                    ForEach(vm.notes) { note in
                        NavigationLink(destination: NoteEditorView(note: note)) {
                            VStack(alignment: .leading) {
                                Text(note.title).font(.headline)
                                Text(note.content.prefix(120) + "...").font(.subheadline).lineLimit(2)
                            }
                        }
                    }
                    .onDelete { indexSet in
                        indexSet.forEach { idx in
                            vm.delete(vm.notes[idx])
                        }
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        EditButton()
                    }
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button {
                            let _ = vm.createNote(title: "New Note", content: "")
                        } label: {
                            Image(systemName: "plus")
                        }
                    }
                    ToolbarItemGroup(placement: .bottomBar) {
                        Button("Export PDF") {
                            let notesToExport = vm.notes.filter { vm.selectedNotes.contains($0.id) }
                            let data = PDFGenerator.createPDF(from: notesToExport)
                            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("export.pdf")
                            do {
                                try data.write(to: tmp)
                                if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
                                let rootVC = windowScene.windows.first?.rootViewController {
                                    let av = UIActivityViewController(activityItems: [tmp], applicationActivities: nil)
                                    rootVC.present(av, animated: true)
                                }
                            } catch {
                                print("Failed to write or present PDF: \(error)")
                            }
                        }
                    }
                }
                .navigationTitle("Notes")
            } else {
                ProgressView()
                    .task {
                        await MainActor.run {
                            let context = PersistenceController.shared.container.mainContext
                            let realVM = NotesViewModel(context: context)
                            vm.replace(with: realVM)
                        }
                    }
            }
        }
    }
}

struct NoteEditorView: View {
    @ObservedObject var vm: NoteEditorViewModel
    @State private var attributedData: Data

    @State private var showAIOptions = false

    init(note: Note) {
        let context = PersistenceController.shared.container.mainContext
        let editorVM = NoteEditorViewModel(note: note, context: context)
        _vm = ObservedObject(wrappedValue: editorVM)
        if let archived = try? NSKeyedArchiver.archivedData(withRootObject: NSAttributedString(string: note.content), requiringSecureCoding: false) {
            _attributedData = State(initialValue: archived)
        } else {
            _attributedData = State(initialValue: Data())
        }
    }

    var body: some View {
        VStack {
            TextField("Title", text: Binding(
                get: { vm.note.title },
                set: { newVal in vm.updateTitle(newVal) }
            ))
            .font(.title)
            .padding()

            RichTextEditor(attributedTextData: $attributedData)
                .padding()
                .onChange(of: attributedData) { new in
                    if let attributed = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSAttributedString.self, from: new) {
                        vm.updateContent(attributed.string)
                        Task { await vm.autosave() }
                    }
                }

            HStack {
                Button("Save Version") { vm.saveSnapshotForVersion() }
                Button("AI") { showAIOptions.toggle() }
            }
            .padding()
        }
        .sheet(isPresented: $showAIOptions) {
            AIOptionsView(note: vm.note)
        }
    }
}

struct AIOptionsView: View {
    @Environment(\.dismiss) var dismiss

    var note: Note

    @StateObject private var ai = AIServiceObservable(provider: .openAI(apiKey: "REPLACE_WITH_KEY"))

    @State private var loading = false

    var body: some View {
        NavigationView {
            List {
                Button("Rewrite") { Task { await callAI(.rewrite) } }
                Button("Summarize") { Task { await callAI(.summarize) } }
                Button("Beautify") { Task { await callAI(.rewrite) } }
            }
            .navigationTitle("AI Actions")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }

    enum Action { case rewrite, summarize }

    func callAI(_ action: Action) async {
        loading = true
        do {
            switch action {
            case .rewrite:
                let out = try await ai.rewrite(text: note.content)
                note.content = out
            case .summarize:
                let out = try await ai.summarize(text: note.content)
                note.content += "\n\nSummary:\n" + out
            }
            note.updatedAt = Date()
        } catch {
            print("AI error: \(error)")
        }
        loading = false
    }
}

final class AIServiceObservable: ObservableObject {
    private let provider: AIModelProvider

    @Published var isLoading: Bool = false

    init(provider: AIModelProvider) {
        self.provider = provider
    }

    func rewrite(text: String, tone: String? = nil) async throws -> String {
        isLoading = true
        defer { isLoading = false }
        switch provider {
        case .openAI(let key):
            return try await openAIComplete(prompt: "Rewrite the following note to improve clarity, grammar, and structure:\n\n" + text, apiKey: key)
        }
    }

    func summarize(text: String) async throws -> String {
        isLoading = true
        defer { isLoading = false }
        switch provider {
        case .openAI(let key):
            return try await openAIComplete(prompt: "Summarize the following note in concise bullet points:\n\n" + text, apiKey: key)
        }
    }

    private func openAIComplete(prompt: String, apiKey: String) async throws -> String {
        let url = URL(string: "https://api.openai.com/v1/chat/completions")!
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.addValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.addValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": "gpt-4o-mini",
            "messages": [["role": "user", "content": prompt]],
            "max_tokens": 1000
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await URLSession.shared.data(for: req)
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
        let choices = json["choices"] as? [[String: Any]],
        let message = choices.first?["message"] as? [String: Any],
        let content = message["content"] as? String {
            return content
        }
        throw URLError(.badServerResponse)
    }
}

