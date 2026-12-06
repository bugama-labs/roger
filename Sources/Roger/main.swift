import AppKit
import Lottie
import NaturalLanguage
import SwiftUI
import Translation

// MARK: - Claude backend (runs the local `claude` CLI, which uses your existing Claude Code login)

enum Claude {
    static let fixPrompt = """
    You are a proofreader. Fix grammar, spelling and punctuation, and rewrite awkward \
    phrasing so the text sounds natural to a native English speaker. Keep the original \
    meaning, tone, language register and formatting (line breaks, lists, markdown, code). \
    Do not add or remove information. Output only the corrected text, with no preamble, \
    quotes or explanations.
    """

    static func translatePrompt(to language: String) -> String {
        """
        You are a professional translator. Translate the user's text into \(language). Make it \
        sound natural and idiomatic to a native \(language) speaker, not word-for-word. Keep the \
        meaning, tone, register and formatting (line breaks, lists, markdown, code). Do not \
        translate code, URLs or product names. If the text is already in \(language), fix its \
        grammar and make it sound native instead. Output only the result, with no preamble, \
        quotes or explanations.
        """
    }

    static func claudePath() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.local/bin/claude",
            "\(home)/.claude/local/claude",
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude",
        ]
        if let found = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            return found
        }
        // Fall back to the login shell's PATH (GUI apps get a minimal PATH).
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lc", "command -v claude"]
        let out = Pipe()
        p.standardOutput = out
        try? p.run()
        p.waitUntilExit()
        let path = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return path.isEmpty ? nil : path
    }

    static func run(_ text: String, systemPrompt: String) async throws -> String {
        guard let claude = claudePath() else {
            throw NSError(domain: "Roger", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "Could not find the `claude` CLI. Install Claude Code and run `claude` once to log in."])
        }
        return try await withCheckedThrowingContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: claude)
            p.arguments = [
                "-p",
                "--model", "claude-opus-5-5",
                "--effort", "low",
                "--setting-sources", "",
                "--strict-mcp-config",
                "--tools", "",
                "--disable-slash-commands",
                "--no-session-persistence",
                "--system-prompt", systemPrompt,
            ]
            // Run in a neutral directory so no project CLAUDE.md is picked up.
            p.currentDirectoryURL = URL(fileURLWithPath: NSTemporaryDirectory())
            let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
            p.standardInput = stdin
            p.standardOutput = stdout
            p.standardError = stderr
            p.terminationHandler = { proc in
                let out = String(data: stdout.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                let err = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                if proc.terminationStatus == 0 {
                    cont.resume(returning: out.trimmingCharacters(in: .whitespacesAndNewlines))
                } else {
                    let msg = (err.isEmpty ? out : err).trimmingCharacters(in: .whitespacesAndNewlines)
                    cont.resume(throwing: NSError(domain: "Roger", code: Int(proc.terminationStatus),
                        userInfo: [NSLocalizedDescriptionKey: msg.isEmpty ? "claude exited with code \(proc.terminationStatus)" : msg]))
                }
            }
            do {
                try p.run()
                stdin.fileHandleForWriting.write(text.data(using: .utf8)!)
                try? stdin.fileHandleForWriting.close()
            } catch {
                cont.resume(throwing: error)
            }
        }
    }
}

// MARK: - Offline engine (no AI service: macOS spell/grammar checker and on-device Apple Translation)

enum Offline {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    /// Apple Translation does not support this language pair (for example Hebrew).
    struct Unsupported: Error {
        let language: String
    }

    /// Applies the macOS spelling, grammar and autocorrection suggestions. Rule- and
    /// dictionary-based, so it fixes mistakes but cannot make phrasing sound more native.
    @MainActor
    static func fix(_ text: String) -> String {
        let checker = NSSpellChecker.shared
        let ns = text as NSString
        let results = checker.check(
            text, range: NSRange(location: 0, length: ns.length),
            types: NSTextCheckingResult.CheckingType.spelling.rawValue
                | NSTextCheckingResult.CheckingType.grammar.rawValue
                | NSTextCheckingResult.CheckingType.correction.rawValue,
            options: nil, inSpellDocumentWithTag: 0, orthography: nil, wordCount: nil)

        var edits: [(range: NSRange, replacement: String)] = []
        for result in results {
            switch result.resultType {
            case .correction:
                if let replacement = result.replacementString { edits.append((result.range, replacement)) }
            case .spelling:
                let word = ns.substring(with: result.range)
                if let fix = checker.correction(forWordRange: result.range, in: text, language: checker.language(),
                                                inSpellDocumentWithTag: 0)
                    ?? checker.guesses(forWordRange: result.range, in: text, language: checker.language(),
                                       inSpellDocumentWithTag: 0)?.first,
                   fix != word {
                    edits.append((result.range, fix))
                }
            case .grammar:
                for detail in result.grammarDetails ?? [] {
                    guard let range = (detail[NSGrammarRange] as? NSValue)?.rangeValue,
                          let fix = (detail[NSGrammarCorrections] as? [String])?.first else { continue }
                    // Grammar ranges are relative to the checked sentence.
                    edits.append((NSRange(location: result.range.location + range.location, length: range.length), fix))
                }
            default:
                break
            }
        }

        // Apply from the end so earlier ranges stay valid; skip edits that overlap a later one.
        let out = NSMutableString(string: text)
        var lowerBound = Int.max
        for edit in edits.sorted(by: { $0.range.location > $1.range.location })
        where NSMaxRange(edit.range) <= lowerBound {
            out.replaceCharacters(in: edit.range, with: edit.replacement)
            lowerBound = edit.range.location
        }
        return out as String
    }

    /// Translates on-device with Apple's Translation framework. The source language is detected
    /// with NaturalLanguage; both language packs must be downloaded in System Settings.
    static func translate(_ text: String, to targetName: String) async throws -> String {
        guard #available(macOS 26, *) else {
            throw Failure("Offline translation needs macOS 26 or later.")
        }
        guard let target = language(named: targetName) else {
            throw Unsupported(language: targetName)
        }
        guard let detected = NLLanguageRecognizer.dominantLanguage(for: text) else {
            throw Failure("Could not detect the language of the text.")
        }
        let source = Locale.Language(identifier: detected.rawValue)
        if source.languageCode == target.languageCode { return text }

        let availability = LanguageAvailability()
        let supported = await availability.supportedLanguages
        // Apple's language packs are regional (en-US, en-GB, …), while detection and Settings give
        // plain codes ("en", "ru"). Try every regional variant of each language.
        func variants(of language: Locale.Language) -> [Locale.Language] {
            let matches = supported.filter { $0.languageCode == language.languageCode }
            return matches.isEmpty ? [language] : matches
        }
        guard supported.contains(where: { $0.languageCode == source.languageCode }) else {
            throw Unsupported(language: name(of: source))
        }
        guard supported.contains(where: { $0.languageCode == target.languageCode }) else {
            throw Unsupported(language: targetName)
        }

        for from in variants(of: source) {
            for to in variants(of: target) where await availability.status(from: from, to: to) == .installed {
                return try await TranslationSession(installedSource: from, target: to).translate(text).targetText
            }
        }
        // The status check can lag behind a fresh download, so try once before asking for one.
        if let translated = try? await TranslationSession(installedSource: source, target: target).translate(text) {
            return translated.targetText
        }
        throw Failure("Download \(name(of: source)) and \(targetName) in System Settings → General → "
            + "Language & Region → Translation Languages, then try again.")
    }

    /// Maps an English language name from Settings, such as "Russian", to a Locale.Language.
    static func language(named name: String) -> Locale.Language? {
        let special = ["chinese (simplified)": "zh-Hans", "chinese (traditional)": "zh-Hant", "chinese": "zh-Hans"]
        if let id = special[name.lowercased()] { return Locale.Language(identifier: id) }
        let english = Locale(identifier: "en")
        for code in Locale.LanguageCode.isoLanguageCodes {
            if english.localizedString(forLanguageCode: code.identifier)?.caseInsensitiveCompare(name) == .orderedSame {
                return Locale.Language(identifier: code.identifier)
            }
        }
        return nil
    }

    static func name(of language: Locale.Language) -> String {
        language.languageCode.flatMap { Locale(identifier: "en").localizedString(forLanguageCode: $0.identifier) }
            ?? language.minimalIdentifier
    }
}

// MARK: - UI

enum Mood { case idle, thinking, happy, error }

enum Engine: String, CaseIterable {
    case claude = "Claude", offline = "Offline (no AI service)"
}

enum Mode: String, CaseIterable, Identifiable {
    case fix = "Fix", translate = "Translate"
    var id: Self { self }
}

@MainActor
final class Model: ObservableObject {
    @Published var input = ""
    @Published var output = ""
    @Published var status = ""
    @Published var busy = false
    @Published var mood = Mood.idle
    @Published var collapsed = false
    @Published var mode = Mode.fix

    /// Languages offered in the Translate tab; edited in Settings and kept in UserDefaults.
    @Published var languages: [String] {
        didSet { UserDefaults.standard.set(languages, forKey: "languages") }
    }
    @Published var targetLanguage: String {
        didSet { UserDefaults.standard.set(targetLanguage, forKey: "targetLanguage") }
    }
    @Published var engine: Engine {
        didSet { UserDefaults.standard.set(engine.rawValue, forKey: "engine") }
    }
    /// True while the offline engine has handed a request to Claude (e.g. Hebrew).
    @Published var claudeFallback = false
    /// The mascot turns orange whenever Claude handles the text.
    var usesClaude: Bool { engine == .claude || claudeFallback }

    /// Text in the "Add a language" field in Settings. Kept here because the command-line
    /// toolchain cannot expand SwiftUI's @State macro.
    @Published var newLanguage = ""

    var onOpenSettings: () -> Void = {}
    var onCollapse: () -> Void = {}
    var onExpand: () -> Void = {}
    var onMascotDrag: () -> Void = {}
    var onMascotRelease: () -> Void = {}

    init() {
        let saved = UserDefaults.standard.stringArray(forKey: "languages") ?? []
        let languages = saved.isEmpty ? ["English", "Russian", "Hebrew", "Spanish"] : saved
        self.languages = languages
        let target = UserDefaults.standard.string(forKey: "targetLanguage") ?? ""
        self.targetLanguage = languages.contains(target) ? target : languages[0]
        self.engine = Engine(rawValue: UserDefaults.standard.string(forKey: "engine") ?? "") ?? .claude
    }

    func addLanguage(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty,
              !languages.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { return }
        languages.append(name)
    }

    func removeLanguage(_ name: String) {
        guard languages.count > 1 else { return }
        languages.removeAll { $0 == name }
        if !languages.contains(targetLanguage) { targetLanguage = languages[0] }
    }

    private func settle(after seconds: Double) {
        let current = mood
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            if mood == current {
                mood = .idle
                claudeFallback = false
            }
        }
    }

    /// Fixes or translates the input, depending on the selected tab.
    func run() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy else { return }
        busy = true
        claudeFallback = false
        mood = .thinking
        let prompt: String
        switch mode {
        case .fix:
            prompt = Claude.fixPrompt
            status = "Fixing…"
        case .translate:
            prompt = Claude.translatePrompt(to: targetLanguage)
            status = "Translating to \(targetLanguage)…"
        }
        if engine == .offline { status = status.replacingOccurrences(of: "…", with: " offline…") }
        let mode = mode, engine = engine, target = targetLanguage
        var fallbackNote: String?
        Task {
            do {
                let result: String
                switch (engine, mode) {
                case (.claude, _): result = try await Claude.run(text, systemPrompt: prompt)
                case (.offline, .fix): result = Offline.fix(text)
                case (.offline, .translate):
                    do {
                        result = try await Offline.translate(text, to: target)
                    } catch let unsupported as Offline.Unsupported {
                        // Fall back to Claude only for languages Apple cannot translate offline.
                        status = "\(unsupported.language) is not available offline. Translating with Claude…"
                        claudeFallback = true
                        result = try await Claude.run(text, systemPrompt: prompt)
                        fallbackNote = "\(unsupported.language) is not available offline, so Claude translated it."
                    }
                }
                output = result
                copy()
                if let fallbackNote { status = fallbackNote + " Copied to clipboard." }
                mood = .happy
                settle(after: 2.5)
            } catch {
                status = error.localizedDescription
                mood = .error
                settle(after: 4)
            }
            busy = false
        }
    }

    /// Empties both boxes and resets the status and mood.
    func reset() {
        input = ""
        output = ""
        status = ""
        if !busy {
            mood = .idle
            claudeFallback = false
        }
    }

    func copy() {
        guard !output.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(output, forType: .string)
        status = "Copied to clipboard"
    }

}

// MARK: - Mascot

/// "Happy Dog" by Fabio, LottieFiles, Lottie Simple License: gray husky recolor for offline work,
/// the original orange when Claude handles the text.
struct MascotView: View {
    let mood: Mood
    var claude = false
    var size: CGFloat = 56

    private static let offline = loadAnimation("mascot")
    private static let orange = loadAnimation("mascot-claude")

    private var speed: Double {
        switch mood {
        case .idle: 0.5
        case .thinking: 1.2
        case .happy: 0.9
        case .error: 0.25
        }
    }

    var body: some View {
        LottieView(animation: claude ? Self.orange : Self.offline)
            .looping()
            .animationSpeed(speed)
            // The dog fills only ~30% of its 400×400 canvas; zoom in so it fills the frame.
            .scaleEffect(2.4)
            .frame(width: size, height: size)
            .overlay(alignment: .topTrailing) { badge.font(.system(size: size / 5)).offset(x: -size / 8, y: size / 8) }
            // LottieView keeps its first animation; a new identity makes it load the other color.
            .id(claude)
            .animation(.spring(duration: 0.3), value: mood)
    }

    @ViewBuilder
    private var badge: some View {
        switch mood {
        case .idle:
            EmptyView()
        case .thinking:
            Image(systemName: "ellipsis.bubble.fill")
                .symbolEffect(.pulse)
                .foregroundStyle(.yellow)
        case .happy:
            Image(systemName: "checkmark.circle.fill")
                .symbolEffect(.bounce, value: mood)
                .foregroundStyle(.green)
        case .error:
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(.red)
        }
    }
}

/// Speech bubble with a tail at the bottom-right, pointing straight down at the mascot's head.
struct BubbleShape: Shape {
    var radius: CGFloat = 16
    var tail: CGFloat = 14
    /// Distance from the bubble's right edge to the tail tip. The dog's head is centered in its
    /// frame, so this is the mascot's trailing padding plus half its width.
    var tailInset: CGFloat = ContentView.mascotTrailing + ContentView.mascotSize / 2

    func path(in rect: CGRect) -> Path {
        let body = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height - tail)
        var p = Path(roundedRect: body, cornerRadius: radius)
        let tipX = body.maxX - tailInset
        p.move(to: CGPoint(x: tipX - 9, y: body.maxY))
        p.addLine(to: CGPoint(x: tipX, y: rect.maxY))
        p.addLine(to: CGPoint(x: tipX + 9, y: body.maxY))
        p.closeSubpath()
        return p
    }
}

struct ContentView: View {
    @ObservedObject var model: Model

    static let mascotSize: CGFloat = 120
    static let mascotTrailing: CGFloat = 14

    var body: some View {
        VStack(alignment: .trailing, spacing: -6) {
            if !model.collapsed { bubble }
            MascotView(mood: model.mood, claude: model.usesClaude, size: Self.mascotSize)
                // Same padding in both states, so the mascot does not shift when it toggles.
                .padding(.trailing, Self.mascotTrailing)
                .contentShape(Rectangle())
                // One gesture for both: a click toggles collapse, a drag moves the window.
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { _ in model.onMascotDrag() }
                    .onEnded { _ in model.onMascotRelease() })
                .help(model.collapsed ? "Click to open, drag to move" : "Click to collapse, drag to move")
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
    }

    private var bubble: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Mode", selection: $model.mode) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                if model.mode == .translate {
                    Picker("To", selection: $model.targetLanguage) {
                        ForEach(model.languages, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .help("Translate to")
                }
                Spacer()
                // Settings only hold translation languages, so the gear shows on the Translate tab only.
                if model.mode == .translate {
                    Button { model.onOpenSettings() } label: { Image(systemName: "gearshape") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Translation languages (⌘,)")
                }
            }
            editor(text: $model.input, placeholder: "Paste text here… (Enter to \(model.mode.rawValue.lowercased()), Shift+Enter for a new line)")
            HStack {
                Button(model.mode.rawValue) { model.run() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(model.busy)
                Spacer()
                // Invisible: only carries the Esc shortcut. Clicking the mascot also collapses.
                Button("") { model.onCollapse() }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.escape, modifiers: [])
                    .frame(width: 0, height: 0)
                    .opacity(0)
            }
            // The trailing inset keeps a column free for the copy icon, so right-to-left text
            // (Hebrew, Arabic), which starts at the top-right, never runs under it.
            editor(text: $model.output,
                   placeholder: model.mode == .fix ? "Corrected text appears here" : "Translation appears here",
                   trailingInset: 34)
                .overlay(alignment: .topTrailing) {
                    if !model.output.isEmpty {
                        Button { model.copy() } label: {
                            Image(systemName: "doc.on.doc")
                                .padding(6)
                                .glassSurface(in: Circle(), interactive: true)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .keyboardShortcut("c", modifiers: [.command, .shift])
                        .help("Copy (⇧⌘C)")
                        .padding(6)
                    }
                }
            Text(model.status)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(12)
        .padding(.bottom, 14)
        .frame(width: 500, height: 450)
        .glassSurface(in: BubbleShape())
    }

    @ViewBuilder
    private func editor(text: Binding<String>, placeholder: String, trailingInset: CGFloat = 0) -> some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: text)
                .font(.system(size: 14))
                .scrollContentBackground(.hidden)
                .padding(4)
                .padding(.trailing, trailingInset)
            if text.wrappedValue.isEmpty {
                Text(placeholder)
                    .font(.system(size: 14))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .allowsHitTesting(false)
            }
        }
        // A faint tint instead of an opaque fill, so the glass shows through the text boxes.
        .background(Color.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.15)))
    }
}

func loadAnimation(_ name: String) -> LottieAnimation? {
    Bundle.main.path(forResource: name, ofType: "json").flatMap { LottieAnimation.filepath($0) }
}

// MARK: - Menu-bar icon

/// A still frame of the mascot, cropped to the dog, for the menu bar.
@MainActor
func mascotIcon(_ name: String, points: CGFloat = 20) -> NSImage? {
    guard let animation = loadAnimation(name) else { return nil }
    let canvas = animation.size
    // The main-thread engine draws real sublayers, so CALayer.render(in:) can capture them offscreen.
    let layer = LottieAnimationLayer(
        animation: animation, configuration: LottieConfiguration(renderingEngine: .mainThread))
    layer.frame = CGRect(origin: .zero, size: canvas)
    layer.currentProgress = 0
    layer.layoutIfNeeded()
    layer.forceDisplayUpdate()
    func drawTree(_ layer: CALayer) {
        layer.layoutIfNeeded()
        layer.displayIfNeeded()
        layer.sublayers?.forEach(drawTree)
    }
    drawTree(layer)
    CATransaction.flush()

    // The dog sits in the middle third of its canvas (same reason as the 2.4× zoom in MascotView).
    let side = canvas.width * 0.34
    let crop = CGRect(x: canvas.width * 0.495 - side / 2, y: canvas.height * 0.51 - side / 2, width: side, height: side)
    let pixels = Int(points * 2)
    guard let ctx = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    // Lottie layers use top-left (flipped) geometry; flip the bitmap context to match.
    ctx.translateBy(x: 0, y: CGFloat(pixels))
    ctx.scaleBy(x: 1, y: -1)
    let k = CGFloat(pixels) / side
    ctx.scaleBy(x: k, y: k)
    ctx.translateBy(x: -crop.minX, y: -crop.minY)
    // Offscreen, Lottie centers its content on the layer's origin; move it back to the canvas center.
    ctx.translateBy(x: canvas.width / 2, y: canvas.height / 2)
    layer.render(in: ctx)
    guard let image = ctx.makeImage() else { return nil }

    return NSImage(cgImage: image, size: NSSize(width: points, height: points))
}

// MARK: - Settings

struct SettingsView: View {
    @ObservedObject var model: Model

    private static let suggestions = [
        "Arabic", "Chinese (Simplified)", "Dutch", "English", "French", "German", "Hebrew", "Hindi",
        "Italian", "Japanese", "Korean", "Polish", "Portuguese", "Russian", "Spanish", "Turkish", "Ukrainian",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Translation languages").font(.headline)
            Text("These appear in the Translate tab. Drag to reorder.")
                .font(.caption)
                .foregroundStyle(.secondary)
            List {
                ForEach(model.languages, id: \.self) { language in
                    HStack {
                        Text(language)
                        Spacer()
                        Button { model.removeLanguage(language) } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                        .disabled(model.languages.count <= 1)
                        .help("Remove \(language)")
                    }
                }
                .onMove { model.languages.move(fromOffsets: $0, toOffset: $1) }
            }
            .listStyle(.bordered)
            HStack {
                TextField("Add a language, e.g. Italian", text: $model.newLanguage)
                    .onSubmit(add)
                Button("Add", action: add)
                    .disabled(model.newLanguage.trimmingCharacters(in: .whitespaces).isEmpty)
                Menu("Suggestions") {
                    ForEach(Self.suggestions.filter { !model.languages.contains($0) }, id: \.self) { name in
                        Button(name) { model.addLanguage(name) }
                    }
                }
                .fixedSize()
            }
        }
        .padding(16)
        .frame(width: 400, height: 360)
    }

    private func add() {
        model.addLanguage(model.newLanguage)
        model.newLanguage = ""
    }
}

extension View {
    /// Liquid Glass on macOS 26 and later; the frosted material on older systems.
    @ViewBuilder
    func glassSurface(in shape: some Shape, interactive: Bool = false) -> some View {
        if #available(macOS 26, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }

}

/// Borderless panels refuse key status by default; Roger needs it for typing.
final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Lets the first click on an inactive Roger reach the mascot instead of only activating the window.
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - App

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var panel: NSPanel!
    var statusItem: NSStatusItem!
    var settingsWindow: NSWindow?
    let model = Model()
    private var dragStart: NSPoint?
    private var dragged = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenu()
        setupStatusItem()

        panel = KeyPanel(
            contentRect: NSRect(x: 0, y: 0, width: 384, height: 422),
            styleMask: [.borderless],
            backing: .buffered, defer: false)
        panel.title = "Roger"
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.isFloatingPanel = true
        // Above normal and floating windows of other apps, including full-screen Chrome.
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.isReleasedWhenClosed = false
        let host = FirstClickHostingView(rootView: ContentView(model: model))
        host.sizingOptions = []  // Roger sets the window size itself, see resize(collapsed:).
        panel.contentView = host
        installEnterKey()
        installEditShortcuts()
        installSelectionColor()
        model.onOpenSettings = { [weak self] in self?.openSettings() }
        model.onCollapse = { [weak self] in self?.resize(collapsed: true) }
        model.onExpand = { [weak self] in self?.resize(collapsed: false) }
        model.onMascotDrag = { [weak self] in self?.mascotDragged() }
        model.onMascotRelease = { [weak self] in self?.mascotReleased() }

        showAtBottomRight()
        NSApp.activate(ignoringOtherApps: true)
    }

    static let expandedSize = NSSize(width: 524, height: 588)
    static let collapsedSize = NSSize(width: 158, height: 144)

    func showAtBottomRight() {
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let area = screen.visibleFrame
        let margin: CGFloat = 16
        let size = Self.expandedSize
        model.collapsed = false
        panel.setFrame(NSRect(x: area.maxX - size.width - margin, y: area.minY + margin,
                              width: size.width, height: size.height), display: true)
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Switches between the full bubble and the mascot alone, keeping the mascot where it is
    /// (the window's bottom-right corner stays fixed).
    func resize(collapsed: Bool) {
        let size = collapsed ? Self.collapsedSize : Self.expandedSize
        let old = panel.frame
        model.collapsed = collapsed
        panel.setFrame(NSRect(x: old.maxX - size.width, y: old.minY,
                              width: size.width, height: size.height), display: true)
        if !collapsed {
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    /// Moves the window with the mouse, in screen coordinates so the moving view does not cause jitter.
    func mascotDragged() {
        let now = NSEvent.mouseLocation
        guard let start = dragStart else {
            dragStart = now
            dragged = false
            return
        }
        let dx = now.x - start.x, dy = now.y - start.y
        if !dragged && hypot(dx, dy) < 3 { return }
        dragged = true
        panel.setFrameOrigin(NSPoint(x: panel.frame.origin.x + dx, y: panel.frame.origin.y + dy))
        dragStart = now
    }

    func mascotReleased() {
        if !dragged {
            // A click on the mascot also starts fresh.
            model.reset()
            resize(collapsed: !model.collapsed)
        }
        dragStart = nil
        dragged = false
    }

    @objc func openSettings() {
        if settingsWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 400, height: 360),
                styleMask: [.titled, .closable],
                backing: .buffered, defer: false)
            window.title = "Roger Settings"
            window.isReleasedWhenClosed = false
            // Same level as Roger, so it is not hidden behind it.
            window.level = .statusBar
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.contentView = NSHostingView(rootView: SettingsView(model: model))
            window.center()
            settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Enter in the input box runs Fix/Translate; Shift+Enter still inserts a new line.
    /// A local monitor sees the key before the text view does, unlike SwiftUI's onKeyPress.
    private func installEnterKey() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self,
                  event.keyCode == 36 || event.keyCode == 76,  // Return, keypad Enter
                  event.modifierFlags.intersection([.shift, .option, .command, .control]).isEmpty,
                  event.window === self.panel,
                  let textView = self.panel.firstResponder as? NSTextView,
                  !textView.hasMarkedText(),  // let input methods (e.g. Japanese) confirm their text
                  textView.string == self.model.input  // the input box, not the result box
            else { return event }
            self.model.run()
            return nil
        }
    }

    /// ⌘A/⌘C/⌘V/⌘X/⌘Z/⇧⌘Z for the text fields. As a menu-bar (accessory) app, Roger's Edit menu
    /// never receives these key equivalents, so send the standard actions to the focused view.
    private func installEditShortcuts() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection([.shift, .option, .command, .control])
            let action: Selector?
            switch (flags, event.charactersIgnoringModifiers?.lowercased()) {
            case ([.command], "a"): action = #selector(NSText.selectAll(_:))
            case ([.command], "c"): action = #selector(NSText.copy(_:))
            case ([.command], "v"): action = #selector(NSText.paste(_:))
            case ([.command], "x"): action = #selector(NSText.cut(_:))
            case ([.command], "z"): action = Selector(("undo:"))
            case ([.command, .shift], "z"): action = Selector(("redo:"))
            default: action = nil
            }
            guard let action, NSApp.sendAction(action, to: nil, from: nil) else { return event }
            return nil
        }
    }

    /// The default selection color is nearly invisible on the glass bubble, so give Roger's text
    /// views a clear accent-colored highlight the first time their selection changes.
    private func installSelectionColor() {
        NotificationCenter.default.addObserver(
            forName: NSTextView.didChangeSelectionNotification, object: nil, queue: .main
        ) { note in
            MainActor.assumeIsolated {
                guard let textView = note.object as? NSTextView, textView.window is KeyPanel else { return }
                textView.selectedTextAttributes = [
                    .backgroundColor: NSColor.controlAccentColor.withAlphaComponent(0.55),
                    .foregroundColor: NSColor.white,
                ]
            }
        }
    }

    @objc func selectEngine(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let engine = Engine(rawValue: raw) {
            model.engine = engine
            statusItem.button?.image = mascotIcon(engine == .claude ? "mascot-claude" : "mascot") ?? statusItem.button?.image
        }
    }

    // Keeps the checkmark in the Engine menu in sync with the current engine.
    func menuNeedsUpdate(_ menu: NSMenu) {
        for item in menu.items {
            item.state = (item.representedObject as? String) == model.engine.rawValue ? .on : .off
        }
    }

    @objc func togglePanel() {
        if !panel.isVisible || model.collapsed {
            showAtBottomRight()
        } else {
            resize(collapsed: true)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showAtBottomRight()
        return true
    }

    // Closing the window only hides it; the menu-bar icon brings it back.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = mascotIcon(model.usesClaude ? "mascot-claude" : "mascot")
            ?? NSImage(systemSymbolName: "text.badge.checkmark", accessibilityDescription: "Roger")
        let menu = NSMenu()
        menu.addItem(withTitle: "Show / Collapse Roger", action: #selector(togglePanel), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        let engineItem = NSMenuItem(title: "Engine", action: nil, keyEquivalent: "")
        let engineMenu = NSMenu()
        for engine in Engine.allCases {
            let item = NSMenuItem(title: engine.rawValue, action: #selector(selectEngine(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = engine.rawValue
            engineMenu.addItem(item)
        }
        engineMenu.delegate = self
        engineItem.submenu = engineMenu
        menu.addItem(engineItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Roger", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    private func setupMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Roger", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        // Edit menu so ⌘C / ⌘V / ⌘X / ⌘A / ⌘Z work in the text fields.
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        NSApp.mainMenu = main
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    // Accessory (menu-bar) apps may show windows over other apps' full-screen Spaces; regular Dock apps may not.
    app.setActivationPolicy(.accessory)
    app.run()
}
