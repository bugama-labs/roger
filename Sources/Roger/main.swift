import AppKit
import Lottie
import SwiftUI

// MARK: - Claude backend (runs the local `claude` CLI, which uses your existing Claude Code login)

enum Claude {
    static let fixPrompt = """
    You are a proofreader. Detect the language of the text and work in that language; do not \
    translate. Fix grammar, spelling and punctuation, and rewrite awkward phrasing so the text \
    sounds natural to a native speaker. If the text is a non-Latin-script language written in \
    Latin letters (transliteration, e.g. Russian "Zabralis'", "dom" or "privet, kak dela"), \
    rewrite it in that language's own script (Забрались, дом, привет, как дела). Treat a word \
    as transliteration when it reads as one and is not ordinary English. Keep the original \
    meaning, tone, language register and formatting (line breaks, lists, markdown, code). \
    Do not add or remove information. Output only the corrected text, with no preamble, \
    quotes or explanations.
    """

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

    static let chatPrompt = """
    You are Roger, a friendly assistant in a small chat bubble on the user's Mac. Answer \
    concisely; use short paragraphs and simple markdown. Reply in the language the user writes in.
    """

    /// One turn of a bubble chat. The first turn creates the session, later turns resume it, so
    /// Claude remembers the conversation.
    static func chat(_ text: String, session: String, resume: Bool) async throws -> String {
        try await run(text, systemPrompt: chatPrompt,
                      session: [resume ? "--resume" : "--session-id", session], effort: "medium")
    }

    /// Runs `claude -p` with no tools, settings or MCP servers. Without `session` the request is
    /// not saved (one-off fixes).
    static func run(_ text: String, systemPrompt: String, session: [String]? = nil,
                    effort: String = "low") async throws -> String {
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
                "--effort", effort,
                "--setting-sources", "",
                "--strict-mcp-config",
                "--tools", "",
                "--disable-slash-commands",
                "--system-prompt", systemPrompt,
            ] + (session ?? ["--no-session-persistence"])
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

// MARK: - Offline engine (no AI service: the macOS spelling and grammar checker)

enum Offline {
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

}

// MARK: - UI

enum Mood { case idle, thinking, happy, error }

enum Engine: String, CaseIterable {
    case claude = "Claude", offline = "Offline (no AI service)"
}

struct ChatMessage: Identifiable, Codable {
    var id = UUID()
    let fromUser: Bool
    let text: String
}

/// A saved bubble chat. `id` is its Claude session ID.
struct Conversation: Identifiable, Codable {
    let id: String
    var title: String
    var updated: Date
    var messages: [ChatMessage]
}

/// Past chats, kept in ~/Library/Application Support/Roger/chats.json.
enum ChatStore {
    static let limit = 50
    static var url: URL {
        URL.applicationSupportDirectory.appending(path: "Roger/chats.json")
    }

    static func load() -> [Conversation] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([Conversation].self, from: data)) ?? []
    }

    static func save(_ chats: [Conversation]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(Array(chats.prefix(limit))) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

@MainActor
final class Model: ObservableObject {
    @Published var input = ""
    @Published var messages: [ChatMessage] = []
    /// Past chats, newest first.
    @Published var history = ChatStore.load()
    /// The extra-large bubble, toggled by the expand button.
    @Published var large = UserDefaults.standard.bool(forKey: "extraLarge") {
        didSet { UserDefaults.standard.set(large, forKey: "extraLarge") }
    }
    var onResize: () -> Void = {}
    /// The bubble chat's Claude session; nil until the first message.
    private var session: String?
    @Published var status = ""
    @Published var busy = false
    @Published var mood = Mood.idle
    @Published var collapsed = false
    /// Roger is the small dog next to selected text in another app, instead of the chat.
    @Published var popup = false
    @Published var engine: Engine {
        didSet { UserDefaults.standard.set(engine.rawValue, forKey: "engine") }
    }
    /// The mascot is orange when Claude handles the text.
    var usesClaude: Bool { engine == .claude }

    var onCollapse: () -> Void = {}
    var onMascotDrag: () -> Void = {}
    var onMascotRelease: () -> Void = {}

    init() {
        self.engine = Engine(rawValue: UserDefaults.standard.string(forKey: "engine") ?? "") ?? .claude
    }

    private func settle(after seconds: Double) {
        let current = mood
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            if mood == current { mood = .idle }
        }
    }

    /// Sends the input box to the bubble chat. Each chat is one Claude session.
    func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy else { return }
        guard engine == .claude else {
            status = "Chat needs Claude. Switch the engine in the menu-bar menu."
            mood = .error
            settle(after: 4)
            return
        }
        input = ""
        messages.append(ChatMessage(fromUser: true, text: text))
        let resume = session != nil
        let id = session ?? UUID().uuidString
        session = id
        Task {
            busy = true
            defer { busy = false }
            mood = .thinking
            status = "Thinking…"
            do {
                let answer = try await reply(to: text, session: id, resume: resume)
                // Ignore a reply that arrives after "New chat" or opening another chat.
                guard session == id else { return }
                messages.append(ChatMessage(fromUser: false, text: answer.text))
                session = answer.session
                remember()
                status = ""
                mood = .happy
                settle(after: 2.5)
            } catch {
                if !resume, session == id { session = nil }
                status = error.localizedDescription
                mood = .error
                settle(after: 4)
            }
        }
    }

    /// Sends one chat turn. Claude Code deletes old sessions after a while; if an old chat can no
    /// longer be resumed, it continues in a new session that gets the transcript instead.
    private func reply(to text: String, session id: String, resume: Bool) async throws -> (text: String, session: String) {
        do {
            return (try await Claude.chat(text, session: id, resume: resume), id)
        } catch where resume && error.localizedDescription.contains("No conversation found") {
            let transcript = messages.dropLast().map { ($0.fromUser ? "User: " : "Assistant: ") + $0.text }
                .joined(separator: "\n\n")
            let fresh = UUID().uuidString
            let prompt = "Earlier conversation:\n\n\(transcript)\n\nContinue it. New message:\n\n\(text)"
            return (try await Claude.chat(prompt, session: fresh, resume: false), fresh)
        }
    }

    /// Saves the current chat at the top of the history.
    private func remember() {
        guard let session, let first = messages.first(where: \.fromUser) else { return }
        let old = history.firstIndex { $0.id == session || $0.messages.first?.id == first.id }
        if let old { history.remove(at: old) }
        let title = first.text.split(whereSeparator: \.isNewline).first.map(String.init) ?? first.text
        history.insert(Conversation(id: session, title: String(title.prefix(60)), updated: Date(), messages: messages), at: 0)
        ChatStore.save(history)
    }

    /// Opens a past chat; the next message continues its Claude session.
    func open(_ chat: Conversation) {
        guard !busy else { return }
        session = chat.id
        messages = chat.messages
        input = ""
        status = ""
    }

    func clearHistory() {
        history = []
        ChatStore.save(history)
    }

    /// Fixes one text with the current engine, updating mood and status. Shared by the bubble,
    /// the Services menu and the double click. Returns nil on failure; the reason is in `status`.
    func process(_ text: String) async -> String? {
        busy = true
        defer { busy = false }
        mood = .thinking
        status = engine == .offline ? "Fixing offline…" : "Fixing…"
        do {
            let result: String
            switch engine {
            case .claude: result = try await Claude.run(text, systemPrompt: Claude.fixPrompt)
            case .offline: result = Offline.fix(text)
            }
            status = "Done"
            mood = .happy
            settle(after: 2.5)
            return result
        } catch {
            status = error.localizedDescription
            mood = .error
            settle(after: 4)
            return nil
        }
    }

    /// Starts a new chat: empties the conversation and the input box.
    func reset() {
        input = ""
        messages = []
        session = nil
        status = ""
        if !busy { mood = .idle }
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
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

    static let popupSize: CGFloat = 96

    @ViewBuilder
    var body: some View {
        if model.popup {
            MascotView(mood: model.mood, claude: model.usesClaude, size: Self.popupSize)
                .mascotGestures(model)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            chat
        }
    }

    private var chat: some View {
        VStack(alignment: .trailing, spacing: -6) {
            if !model.collapsed { bubble }
            MascotView(mood: model.mood, claude: model.usesClaude, size: Self.mascotSize)
                // Same padding in both states, so the mascot does not shift when it toggles.
                .padding(.trailing, Self.mascotTrailing)
                .mascotGestures(model)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
    }

    /// Right-click opens a chat with Claude. It continues until "New chat", also after closing.
    private var bubble: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Chat with Claude").font(.headline)
                Spacer()
                historyMenu
                headerButton("square.and.pencil", help: "New chat") { model.reset() }
                    .disabled(model.messages.isEmpty)
                headerButton(model.large ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                             help: model.large ? "Smaller window" : "Bigger window") {
                    model.large.toggle()
                    model.onResize()
                }
                // Invisible: only carries the Esc shortcut. Right-clicking the mascot also closes.
                Button("") { model.onCollapse() }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.escape, modifiers: [])
                    .frame(width: 0, height: 0)
                    .opacity(0)
            }
            conversation
            editor(text: $model.input, placeholder: "Ask Claude… (Enter to send, Shift+Enter for a new line)")
                .frame(height: 72)
            Text(model.status)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(12)
        .padding(.bottom, 14)
        .frame(width: Self.bubbleSize(large: model.large).width, height: Self.bubbleSize(large: model.large).height)
        // A window-colored layer over the glass, so text behind the bubble does not show through.
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.75), in: BubbleShape())
        .glassSurface(in: BubbleShape())
    }

    /// The bubble's size, kept small enough that the window (bubble, dog and margins) fits the screen.
    static func bubbleSize(large: Bool) -> CGSize {
        let wanted = large ? CGSize(width: 1160, height: 820) : CGSize(width: 820, height: 640)
        guard let area = NSScreen.main?.visibleFrame else { return wanted }
        return CGSize(width: min(wanted.width, area.width - 24 - 32),
                      height: min(wanted.height, area.height - 138 - 32))
    }

    private func headerButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 16, height: 16)
                .padding(6)
                .glassSurface(in: Circle(), interactive: true)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(help)
    }

    /// Past chats, newest first. Picking one continues it.
    private var historyMenu: some View {
        Menu {
            if model.history.isEmpty {
                Text("No past chats")
            }
            ForEach(model.history) { chat in
                Button {
                    model.open(chat)
                } label: {
                    Text(chat.title)
                    Text(chat.updated.formatted(.relative(presentation: .named)))
                }
            }
            if !model.history.isEmpty {
                Divider()
                Button("Clear History", role: .destructive) { model.clearHistory() }
            }
        } label: {
            Image(systemName: "clock.arrow.circlepath")
                .frame(width: 16, height: 16)
                .padding(6)
                .glassSurface(in: Circle(), interactive: true)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(.secondary)
        .disabled(model.busy)
        .help("Past chats")
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 8) {
                    if model.messages.isEmpty {
                        Text("Ask anything. Roger keeps the conversation until you start a new chat.")
                            .font(.callout)
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 4)
                    }
                    ForEach(model.messages) { message in
                        messageRow(message).id(message.id)
                    }
                    if model.busy {
                        ProgressView().controlSize(.small)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id("typing")
                    }
                }
                .padding(8)
            }
            .background(Color.primary.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.15)))
            .onChange(of: model.messages.count) {
                withAnimation { proxy.scrollTo(model.messages.last?.id, anchor: .bottom) }
            }
            .onChange(of: model.busy) {
                if model.busy { withAnimation { proxy.scrollTo("typing", anchor: .bottom) } }
            }
        }
    }

    private func messageRow(_ message: ChatMessage) -> some View {
        let markdown = (try? AttributedString(
            markdown: message.text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(message.text)
        return HStack {
            if message.fromUser { Spacer(minLength: 60) }
            Text(markdown)
                .font(.system(size: 14))
                .textSelection(.enabled)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(message.fromUser ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 12))
                .contextMenu {
                    Button("Copy") { model.copy(message.text) }
                }
            if !message.fromUser { Spacer(minLength: 60) }
        }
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
/// The menu-bar icon, like Fusion's: a thin white R on a rounded square in the dog's fur color,
/// orange with Claude and gray offline. In color, so not a template image.
func menuBarIcon(claude: Bool) -> NSImage {
    let color = claude ? NSColor(red: 0xE0 / 255, green: 0x72 / 255, blue: 0x54 / 255, alpha: 1)
        : NSColor(red: 0x8F / 255, green: 0x99 / 255, blue: 0xA8 / 255, alpha: 1)
    // The size Fusion's icon has in the menu bar, which macOS scales down from 22 pt.
    let side: CGFloat = 18, square: CGFloat = 16
    return NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
        let box = NSRect(x: (side - square) / 2, y: (side - square) / 2, width: square, height: square)
        color.setFill()
        NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
        // A little shorter than the f in Fusion's icon.
        let font = NSFont.systemFont(ofSize: 13, weight: .light)
        let letter = NSAttributedString(string: "R", attributes: [.font: font, .foregroundColor: NSColor.white])
        // Center the capital itself, not its line, which has room for descenders (measured: 0.2 pt lower).
        letter.draw(at: NSPoint(x: box.midX - letter.size().width / 2,
                                y: box.midY - font.capHeight / 2 + font.descender - 0.2))
        return true
    }
}

/// Renders one frame of a mascot animation (the first by default), cropped to the dog, as a
/// square bitmap.
@MainActor
func renderMascot(_ name: String, pixels: Int, progress: Double = 0) -> CGImage? {
    guard let animation = loadAnimation(name) else { return nil }
    let canvas = animation.size
    // The main-thread engine draws real sublayers, so CALayer.render(in:) can capture them offscreen.
    let layer = LottieAnimationLayer(
        animation: animation, configuration: LottieConfiguration(renderingEngine: .mainThread))
    layer.frame = CGRect(origin: .zero, size: canvas)
    layer.currentProgress = progress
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
    return ctx.makeImage()
}

extension View {
    /// Clicks and drags on the dog. One gesture for both; AppDelegate finds double clicks.
    func mascotGestures(_ model: Model) -> some View {
        contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in model.onMascotDrag() }
                .onEnded { _ in model.onMascotRelease() })
            .help(model.popup ? "Click: fix the selected text" : "Double-click: fix selected text · Drag: move")
    }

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

// MARK: - Services ("Fix with Roger" in any app)

/// Handles the services declared under NSServices in Info.plist (see build.sh). macOS sends the
/// selected text on a pasteboard and replaces the selection with what we write back.
@MainActor
final class ServiceProvider: NSObject {
    let model: Model
    init(model: Model) { self.model = model }

    @objc func fixText(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let selection = pboard.string(forType: .string),
              !selection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            error.pointee = "Roger: no text selected." as NSString
            return
        }
        guard !model.busy else {
            error.pointee = "Roger is busy with another request." as NSString
            return
        }
        // Keep the selection's leading/trailing whitespace; the engines return trimmed text.
        let leading = selection.prefix { $0.isWhitespace || $0.isNewline }
        let trailing = String(selection.reversed().prefix { $0.isWhitespace || $0.isNewline }.reversed())
        let text = selection.trimmingCharacters(in: .whitespacesAndNewlines)

        // The service call is synchronous, so keep the main run loop turning (the dog animates,
        // the request finishes) until the result is in. Info.plist allows up to 60 s.
        var result: String?
        var done = false
        Task {
            result = await model.process(text)
            done = true
        }
        while !done {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
        }
        guard let result else {
            error.pointee = "Roger: \(model.status)" as NSString
            return
        }
        pboard.clearContents()
        pboard.setString(String(leading) + result + trailing, forType: .string)
    }
}

// MARK: - Chrome extension bridge (native messaging)

/// Chrome starts Roger's executable as a native messaging host for the extension in
/// chrome-extension/. That process only relays: it hands the text to the running Roger app
/// through the same macOS service as the Services menu, so the dog animates as usual.
enum ChromeBridge {
    static let hostName = "com.yevgeniy.roger"
    static let extensionID = "fdfpaeamnihckbkekghnilacaijgoimk"  // fixed by "key" in manifest.json

    /// Chrome passes the caller's origin as the first argument.
    static var isHostLaunch: Bool {
        CommandLine.arguments.dropFirst().contains { $0.hasPrefix("chrome-extension://") }
    }

    /// Handles one request ({"mode": "fix"|"copy", "text": …}) and exits.
    static func serveOneMessage() -> Never {
        let input = FileHandle.standardInput
        let header = input.readData(ofLength: 4)
        guard header.count == 4 else { exit(0) }
        let length = header.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))) }
        let body = input.readData(ofLength: length)
        let request = (try? JSONSerialization.jsonObject(with: body)) as? [String: String] ?? [:]
        let text = request["text"] ?? ""

        var reply: [String: String]
        switch request["mode"] {
        case "copy":
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            reply = ["text": text]
        case _?:
            let pasteboard = NSPasteboard.withUniqueName()
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            if NSPerformService("Fix with Roger", pasteboard), let result = pasteboard.string(forType: .string) {
                reply = ["text": result]
            } else {
                reply = ["error": "Roger could not process the text. Check Roger's bubble for details."]
            }
            pasteboard.releaseGlobally()
        case nil:
            reply = ["error": "Bad request"]
        }

        let data = (try? JSONSerialization.data(withJSONObject: reply)) ?? Data("{}".utf8)
        var size = UInt32(data.count).littleEndian
        FileHandle.standardOutput.write(Data(bytes: &size, count: 4) + data)
        exit(0)
    }

    /// Tells Chrome (and Chromium-based browsers that are installed) where Roger lives. Runs on
    /// every launch, so the path follows the app if it moves, e.g. into /Applications.
    static func registerHost() {
        guard let executable = Bundle.main.executablePath else { return }
        let manifest: [String: Any] = [
            "name": hostName,
            "description": "Roger grammar fixer",
            "path": executable,
            "type": "stdio",
            "allowed_origins": ["chrome-extension://\(extensionID)/"],
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .withoutEscapingSlashes]) else { return }
        let support = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        for browser in ["Google/Chrome", "Google/Chrome Beta", "Chromium", "BraveSoftware/Brave-Browser", "Arc/User Data"] {
            let root = support.appendingPathComponent(browser)
            guard FileManager.default.fileExists(atPath: root.path) else { continue }
            let dir = root.appendingPathComponent("NativeMessagingHosts")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? data.write(to: dir.appendingPathComponent("\(hostName).json"))
        }
    }
}

// MARK: - App

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var panel: NSPanel!
    var statusItem: NSStatusItem!
    let model = Model()
    lazy var services = ServiceProvider(model: model)
    private var dragStart: NSPoint?
    private var dragged = false
    /// The app the user worked in before clicking Roger; its selection is what a click fixes.
    private var lastActiveApp: NSRunningApplication?
    private var askedForAccessibility = false
    /// Set while a mascot click is being handled. The gesture can report one click twice, which
    /// pasted the fixed text twice; later clicks are ignored until the first one finishes.
    private var handlingClick = false
    /// A first click waits here for the double-click interval before it counts as a single click.
    private var pendingClick: Task<Void, Never>?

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
        host.sizingOptions = []  // Roger sets the window size itself, see openChat() and showPopup(at:).
        panel.contentView = host
        ChromeBridge.registerHost()
        trackActiveApp()
        NSApp.servicesProvider = services
        NSUpdateDynamicServices()
        installEnterKey()
        installEditShortcuts()
        installSelectionColor()
        model.onCollapse = { [weak self] in self?.closeChat() }
        model.onResize = { [weak self] in self?.resizeChat() }
        model.onMascotDrag = { [weak self] in self?.mascotDragged() }
        model.onMascotRelease = { [weak self] in self?.mascotReleased() }
        installSelectionWatch()
    }

    /// The bubble plus the dog under it and the margins around them.
    var expandedSize: NSSize {
        let bubble = ContentView.bubbleSize(large: model.large)
        return NSSize(width: bubble.width + 24, height: bubble.height + 138)
    }
    /// Opens the chat in the bottom-right corner, from the menu-bar icon.
    func openChat() {
        popupHide?.cancel()
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let area = screen.visibleFrame
        let margin: CGFloat = 16
        let size = expandedSize
        model.popup = false
        model.collapsed = false
        panel.setFrame(NSRect(x: area.maxX - size.width - margin, y: area.minY + margin,
                              width: size.width, height: size.height), display: true)
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async { [weak self] in self?.focusInput() }
    }

    func closeChat() {
        model.collapsed = true
        panel.orderOut(nil)
    }

    /// Resizes the open chat after the expand button, keeping its bottom-right corner in place.
    func resizeChat() {
        let size = expandedSize
        let old = panel.frame
        var frame = NSRect(x: old.maxX - size.width, y: old.minY, width: size.width, height: size.height)
        // A big bubble can reach past the screen's left or top edge; move it back inside.
        if let area = (panel.screen ?? NSScreen.main)?.visibleFrame {
            frame.origin.x = max(frame.minX, area.minX)
            frame.origin.y = min(frame.minY, area.maxY - frame.height)
        }
        panel.setFrame(frame, display: true)
        DispatchQueue.main.async { [weak self] in self?.focusInput() }
    }

    private func focusInput() {
        func find(_ view: NSView) -> NSTextView? {
            if let textView = view as? NSTextView, textView.isEditable { return textView }
            return view.subviews.lazy.compactMap(find).first
        }
        if let root = panel.contentView, let input = find(root) {
            panel.makeFirstResponder(input)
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

    /// The dog next to a selection fixes it with one click. The dog under the chat needs a
    /// double click, and a single click does nothing.
    func mascotReleased() {
        defer {
            dragStart = nil
            dragged = false
        }
        guard !dragged else { return }
        if model.popup {
            guard !handlingClick else { return }
            handlingClick = true
            popupHide?.cancel()
            Task {
                await fixSelection()
                handlingClick = false
                if model.popup { hidePopup(after: 1.5) }
            }
            return
        }
        if let pending = pendingClick {
            pending.cancel()
            pendingClick = nil
            guard !handlingClick else { return }
            handlingClick = true
            Task {
                await fixSelection()
                handlingClick = false
            }
            return
        }
        pendingClick = Task {
            try? await Task.sleep(for: .seconds(NSEvent.doubleClickInterval))
            guard !Task.isCancelled else { return }
            pendingClick = nil
        }
    }

    // MARK: The dog next to selected text

    private var popupHide: Task<Void, Never>?
    private var mouseDownAt: NSPoint?
    /// Apps already asked to turn on their accessibility tree (Electron apps keep it off).
    private var wokenApps: Set<pid_t> = []

    /// Shows the small dog when text is selected in another app, with the mouse or the keyboard
    /// (⌘A, Shift+arrows), and hides it on the next click, key press or scroll elsewhere.
    private func installSelectionWatch() {
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .keyDown, .scrollWheel]) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return }
                if event.type == .leftMouseDown { self.mouseDownAt = NSEvent.mouseLocation }
                if self.model.popup && !self.handlingClick { self.hidePopup() }
                // Key-down, because macOS sends no key-up for keys pressed with ⌘.
                guard event.type == .keyDown else { return }
                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                let selectAll = flags.contains(.command) && event.keyCode == 0  // A, in any keyboard layout
                let shiftArrow = flags.contains(.shift) && (123...126).contains(event.keyCode)
                if selectAll || shiftArrow { self.checkSelection(near: nil) }
            }
        }
        NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, let start = self.mouseDownAt else { return }
                let end = NSEvent.mouseLocation
                let dragged = hypot(end.x - start.x, end.y - start.y) > 4
                guard dragged || event.clickCount >= 2 else { return }
                self.checkSelection(near: end)
            }
        }
    }

    /// Shows the dog if the front app has selected text: at `point`, or at the selection itself.
    private func checkSelection(near point: NSPoint?) {
        Task {
            // Give the app a moment to update its selection.
            try? await Task.sleep(for: .milliseconds(120))
            guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            let element = AXUIElementCreateApplication(app.processIdentifier)
            var selection = self.selection(in: element)
            if selection == nil {
                // Chrome and Electron apps (Slack, VS Code) build their accessibility data only
                // when an assistive app asks for it. Ask, then look again while it is built.
                if wokenApps.insert(app.processIdentifier).inserted {
                    AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
                    AXUIElementSetAttributeValue(element, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
                }
                for delay in [300, 700, 1000] where selection == nil {
                    try? await Task.sleep(for: .milliseconds(delay))
                    selection = self.selection(in: element)
                }
            }
            guard let selection, selection.hasText else { return }
            if let at = point ?? selection.bottomRight ?? Optional(NSEvent.mouseLocation) { self.showPopup(at: at) }
        }
    }

    /// What the app's focused element says about its selection; nil when it does not say.
    private func selection(in app: AXUIElement) -> (hasText: Bool, bottomRight: NSPoint?)? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let focused = value as! AXUIElement
        func copy(_ attribute: String) -> CFTypeRef? {
            var result: CFTypeRef?
            return AXUIElementCopyAttributeValue(focused, attribute as CFString, &result) == .success ? result : nil
        }
        func copy(_ attribute: String, for parameter: CFTypeRef) -> CFTypeRef? {
            var result: CFTypeRef?
            let error = AXUIElementCopyParameterizedAttributeValue(focused, attribute as CFString, parameter, &result)
            return error == .success ? result : nil
        }
        // Text fields and native apps report the text and its range; web pages in Safari and
        // Chrome report a text-marker range instead.
        var text = copy(kAXSelectedTextAttribute) as? String
        var bounds: CFTypeRef?
        if let range = copy(kAXSelectedTextRangeAttribute) {
            bounds = copy(kAXBoundsForRangeParameterizedAttribute, for: range)
        }
        if text?.isEmpty ?? true, let markers = copy("AXSelectedTextMarkerRange") {
            text = copy("AXStringForTextMarkerRange", for: markers) as? String
            bounds = copy("AXBoundsForTextMarkerRange", for: markers)
        }
        guard let text else { return nil }
        var rect = CGRect.zero
        guard let bounds, CFGetTypeID(bounds) == AXValueGetTypeID(),
              AXValueGetValue(bounds as! AXValue, .cgRect, &rect), rect.width > 0, rect.height > 0,
              let primary = NSScreen.screens.first else {
            return (!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, nil)
        }
        // Accessibility measures from the top of the main screen; AppKit from the bottom.
        let corner = NSPoint(x: rect.maxX, y: primary.frame.maxY - rect.maxY)
        return (!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, corner)
    }

    /// Puts the small dog just below and right of where the selection ended.
    private func showPopup(at point: NSPoint) {
        // The open chat keeps the window; the dog does not replace it.
        if panel.isVisible && !model.popup { return }
        let side = ContentView.popupSize + 12
        var frame = NSRect(x: point.x + 6, y: point.y - side - 10, width: side, height: side)
        // A select-all can end below the screen; keep the dog on the screen with the mouse.
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.screens.first { $0.frame.contains(mouse) }
        if let area = screen?.visibleFrame {
            frame.origin.x = min(max(frame.minX, area.minX), area.maxX - side)
            frame.origin.y = min(max(frame.minY, area.minY), area.maxY - side)
        }
        model.popup = true
        model.mood = .idle
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        hidePopup(after: 4)
    }

    /// Hides the small dog now, or after `seconds` unless the mouse is on it.
    private func hidePopup(after seconds: Double = 0) {
        popupHide?.cancel()
        popupHide = Task {
            if seconds > 0 {
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled else { return }
                if panel.frame.contains(NSEvent.mouseLocation) || handlingClick {
                    hidePopup(after: 1)
                    return
                }
            }
            guard model.popup else { return }
            panel.orderOut(nil)
            model.popup = false
        }
    }

    /// Copies the selection in the app used last, fixes it and pastes the result over it.
    private func fixSelection() async {
        if !model.busy, let target = lastActiveApp, !target.isTerminated {
            guard canSendKeys() else {
                // Say why the selection was not fixed instead of failing silently.
                model.status = "To fix selected text, turn on Roger in System Settings → Privacy & Security → "
                    + "Accessibility. After an update, turn it off and on again."
                model.mood = .error
                openChat()
                return
            }
            if let copied = await copySelection(from: target) {
                await fixInPlace(copied.text, in: target, restoring: copied.clipboard)
            }
        }
    }

    // MARK: Fix the selection in another app

    private func trackActiveApp() {
        let mine = ProcessInfo.processInfo.processIdentifier
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != mine {
            lastActiveApp = front
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != mine else { return }
            MainActor.assumeIsolated { self?.lastActiveApp = app }
        }
    }

    /// Sending ⌘C/⌘V to other apps needs the Accessibility permission. Ask once per launch.
    private func canSendKeys() -> Bool {
        if AXIsProcessTrusted() { return true }
        if !askedForAccessibility {
            askedForAccessibility = true
            let prompt = "AXTrustedCheckOptionPrompt" as CFString
            _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
            // The prompt does not appear when an older build is already listed, so open the pane too.
            if let pane = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(pane)
            }
        }
        return false
    }

    /// Switches back to `app`, presses ⌘C and returns the copied text with the previous clipboard.
    /// Returns nil (clipboard untouched) when nothing was selected.
    private func copySelection(from app: NSRunningApplication) async -> (text: String, clipboard: [NSPasteboardItem])? {
        let pasteboard = NSPasteboard.general
        let saved = snapshot(pasteboard)
        let before = pasteboard.changeCount
        app.activate()
        try? await Task.sleep(for: .milliseconds(150))
        pressCommand(key: 8)  // C
        for _ in 0..<15 where pasteboard.changeCount == before {
            try? await Task.sleep(for: .milliseconds(30))
        }
        guard pasteboard.changeCount != before else { return nil }
        guard let text = pasteboard.string(forType: .string),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            restore(pasteboard, saved)
            return nil
        }
        return (text, saved)
    }

    private func fixInPlace(_ selection: String, in app: NSRunningApplication, restoring saved: [NSPasteboardItem]) async {
        let pasteboard = NSPasteboard.general
        // Keep the selection's leading/trailing whitespace; the engines return trimmed text.
        let leading = selection.prefix { $0.isWhitespace || $0.isNewline }
        let trailing = String(selection.reversed().prefix { $0.isWhitespace || $0.isNewline }.reversed())
        let text = selection.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let result = await model.process(text) else {
            restore(pasteboard, saved)
            return
        }
        pasteboard.clearContents()
        pasteboard.setString(String(leading) + result + trailing, forType: .string)
        app.activate()
        try? await Task.sleep(for: .milliseconds(150))
        pressCommand(key: 9)  // V
        // Give the app time to read the clipboard before putting the user's content back.
        try? await Task.sleep(for: .milliseconds(500))
        restore(pasteboard, saved)
    }

    private func pressCommand(key: CGKeyCode) {
        let source = CGEventSource(stateID: .combinedSessionState)
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: isDown)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
    }

    private func snapshot(_ pasteboard: NSPasteboard) -> [NSPasteboardItem] {
        (pasteboard.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
    }

    private func restore(_ pasteboard: NSPasteboard, _ items: [NSPasteboardItem]) {
        pasteboard.clearContents()
        if !items.isEmpty { pasteboard.writeObjects(items) }
    }

    /// Enter in the input box sends the chat message; Shift+Enter still inserts a new line.
    /// A local monitor sees the key before the text view does, unlike SwiftUI's onKeyPress.
    private func installEnterKey() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self,
                  event.keyCode == 36 || event.keyCode == 76,  // Return, keypad Enter
                  event.modifierFlags.intersection([.shift, .option, .command, .control]).isEmpty,
                  event.window === self.panel,
                  let textView = self.panel.firstResponder as? NSTextView,
                  !textView.hasMarkedText(),  // let input methods (e.g. Japanese) confirm their text
                  textView.isEditable  // the input box, not selectable chat text
            else { return event }
            self.model.send()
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
            statusItem.button?.image = menuBarIcon(claude: engine == .claude)
        }
    }

    // Keeps the checkmark in the Engine menu in sync with the current engine.
    func menuNeedsUpdate(_ menu: NSMenu) {
        for item in menu.items {
            item.state = (item.representedObject as? String) == model.engine.rawValue ? .on : .off
        }
    }

    @objc func togglePanel() {
        if panel.isVisible && !model.popup {
            closeChat()
        } else {
            openChat()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openChat()
        return true
    }

    // Closing the window only hides it; the menu-bar icon brings it back.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = menuBarIcon(claude: model.usesClaude)
        statusItem.button?.setAccessibilityLabel("Roger")
        let menu = NSMenu()
        menu.addItem(withTitle: "Chat with Claude", action: #selector(togglePanel), keyEquivalent: "").target = self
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

if ChromeBridge.isHostLaunch {
    ChromeBridge.serveOneMessage()
}

// `Roger --render-readme <file.png>` writes the animated mascot for the README as an animated PNG,
// at the app's idle speed (0.5×). APNG keeps soft transparent edges, unlike GIF.
if let flag = CommandLine.arguments.firstIndex(of: "--render-readme"), flag + 1 < CommandLine.arguments.count {
    let url = URL(fileURLWithPath: CommandLine.arguments[flag + 1]) as CFURL
    MainActor.assumeIsolated {
        let frames = 63  // every second frame of the 126-frame animation
        let delay = 2 / 29.97 / 0.5
        guard let file = CGImageDestinationCreateWithURL(url, "public.png" as CFString, frames, nil) else { exit(1) }
        let loop = [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 0]] as CFDictionary
        CGImageDestinationSetProperties(file, loop)
        let timing = [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: delay]] as CFDictionary
        for i in 0..<frames {
            // The orange Claude dog, as Roger looks with its default engine.
            if let frame = renderMascot("mascot-claude", pixels: 256, progress: Double(i) / Double(frames)) {
                CGImageDestinationAddImage(file, frame, timing)
            }
        }
        exit(CGImageDestinationFinalize(file) ? 0 : 1)
    }
}

// `Roger --render-icons <dir>` writes the extension icons (16/32/48/128 px) from the mascot.
if let flag = CommandLine.arguments.firstIndex(of: "--render-icons"), flag + 1 < CommandLine.arguments.count {
    let dir = URL(fileURLWithPath: CommandLine.arguments[flag + 1])
    MainActor.assumeIsolated {
        for size in [16, 32, 48, 128] {
            guard let image = renderMascot("mascot", pixels: size) else { continue }
            let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            try? png?.write(to: dir.appendingPathComponent("\(size).png"))
        }
    }
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    // Accessory (menu-bar) apps may show windows over other apps' full-screen Spaces; regular Dock apps may not.
    app.setActivationPolicy(.accessory)
    app.run()
}

