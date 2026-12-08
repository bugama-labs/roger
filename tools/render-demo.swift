// Renders docs/demo.png, the animated "how it works" picture in the README.
//
//   swiftc -swift-version 5 tools/render-demo.swift -o /tmp/render-demo
//   /tmp/render-demo docs/roger.png docs/demo.png docs/chat.png
//
// demo.png shows the fix (the dog appears next to selected text, one click fixes it) and
// chat.png the chat from the menu-bar icon. The dog comes from
// docs/roger.png (made by `Roger --render-readme`); the fixed text and the chat answer are real
// Roger output (the answer shortened). The scenes are drawn with SwiftUI and saved as animated PNGs.

import ImageIO
import SwiftUI

let fps = 10.0

struct Scene {
    let before: String
    let after: String
}

let scenes = [
    Scene(before: "i wants to go to shop yesterday but it was closing",
          after: "I wanted to go to the shop yesterday, but it was closed."),
]
let sceneLength = 6.5  // seconds per scene

enum Mood { case idle, thinking, happy }

/// Everything that changes over time, for one frame.
struct Frame {
    var text: String
    var selected: Double  // 0…1 of the text highlighted
    var fixedGlow: Double  // 0…1 green flash on the new text
    var cursor: CGPoint
    var clicks: [Double]  // 0…1 progress of click ripples on the cursor
    var label: Double = 0  // 0…1 opacity of the "Click" label
    var dogShown: Double = 0  // 0…1 the dog appearing next to the selection
    var mood: Mood
    var dogTime: Double  // seconds of dog animation played so far
}

let textStart = CGPoint(x: 52, y: 122)
let textEnd = CGPoint(x: 470, y: 122)
// The app puts its 96 pt dog just below and right of where the selection ends.
let dogCenter = CGPoint(x: textEnd.x + 58, y: textEnd.y + 62)

func ease(_ x: Double) -> Double { let x = min(max(x, 0), 1); return x * x * (3 - 2 * x) }
func lerp(_ a: CGPoint, _ b: CGPoint, _ t: Double) -> CGPoint {
    CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
}

func frame(at time: Double) -> Frame {
    let scene = scenes[Int(time / sceneLength) % scenes.count]
    let t = time.truncatingRemainder(dividingBy: sceneLength)
    var f = Frame(text: scene.before, selected: 0, fixedGlow: 0, cursor: lerp(textEnd, textStart, 0),
                  clicks: [], mood: .idle, dogTime: time * 0.5)
    switch t {
    case ..<0.8:  // cursor rests at the start of the text
        f.cursor = textStart
    case ..<1.6:  // drag to select the text
        let p = ease((t - 0.8) / 0.8)
        f.selected = p
        f.cursor = lerp(textStart, textEnd, p)
    case ..<2.5:  // the dog appears next to the selection; move to it
        f.selected = 1
        f.cursor = lerp(textEnd, dogCenter, ease((t - 1.9) / 0.6))
    case ..<2.9:  // click
        f.selected = 1
        f.cursor = dogCenter
        f.clicks = [(t - 2.5) / 0.35].filter { $0 >= 0 && $0 <= 1 }
    case ..<4.3:  // Roger is thinking
        f.selected = 1
        f.cursor = dogCenter
        f.mood = .thinking
    default:  // fixed, then the dog goes away
        f.text = scene.after
        f.fixedGlow = max(0, 1 - (t - 4.3) / 1.2)
        f.cursor = dogCenter
        f.mood = .happy
    }
    f.dogShown = min(ease((t - 1.7) / 0.3), 1 - ease((t - 5.6) / 0.4))
    // "Click" label: fades in as the cursor reaches the dog, out once Roger starts thinking.
    f.label = min(ease((t - 2.2) / 0.3), 1 - ease((t - 3.3) / 0.4))
    return f
}

// MARK: - Drawing

struct DemoView: View {
    let frame: Frame
    let dog: CGImage

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(white: 0.13)  // solid, so the animated PNG compresses well

            // A generic chat window with a message box.
            RoundedRectangle(cornerRadius: 14)
                .fill(Color(white: 0.20))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.08)))
                .frame(width: 520, height: 150)
                .offset(x: 28, y: 58)
            Text("Message")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.45))
                .offset(x: 48, y: 74)
            messageText
                .frame(width: 470, alignment: .leading)
                .offset(x: 48, y: 106)

            if frame.dogShown > 0 {
                DogView(dog: dog, mood: frame.mood)
                    .frame(width: 110, height: 110)
                    .scaleEffect(0.6 + 0.4 * frame.dogShown)
                    .opacity(frame.dogShown)
                    .position(x: dogCenter.x, y: dogCenter.y)
            }

            ForEach(Array(frame.clicks.enumerated()), id: \.offset) { _, p in
                Circle()
                    .stroke(Color.white.opacity(0.7 * (1 - p)), lineWidth: 2)
                    .frame(width: 10 + 40 * p, height: 10 + 40 * p)
                    .position(frame.cursor)
            }
            if frame.label > 0 {
                Text("Click")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.accentColor, in: Capsule())
                    .opacity(frame.label)
                    .position(x: dogCenter.x + 100, y: dogCenter.y - 10)
            }
            Image(systemName: "cursorarrow")
                .font(.system(size: 22))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.6), radius: 1.5)
                .position(x: frame.cursor.x + 6, y: frame.cursor.y + 10)
        }
        .frame(width: 760, height: 260)
    }

    private var messageText: some View {
        var text = AttributedString(frame.text)
        text.foregroundColor = .white
        let count = Int(Double(frame.text.count) * frame.selected)
        if count > 0 {
            let end = text.index(text.startIndex, offsetByCharacters: count)
            text[text.startIndex..<end].backgroundColor = Color.accentColor.opacity(0.55)
        }
        if frame.fixedGlow > 0 {
            text.backgroundColor = Color.green.opacity(0.35 * frame.fixedGlow)
        }
        return Text(text).font(.system(size: 18))
    }
}

// MARK: - Chat scene (menu-bar icon → Chat with Claude)

let chatLength = 9.0
let question = "How do I politely say I'll be 10 minutes late?"
let answer = "Try: **\"Hi all, running about 10 minutes late. Sorry! Please go ahead and start without me.\"**\n\nSend it as early as possible, and keep it short."
let chatDog = CGPoint(x: 668, y: 372)

let menuIcon = CGPoint(x: 650, y: 13)
let menuItem = CGPoint(x: 540, y: 44)

struct ChatFrame {
    var cursor: CGPoint
    var clicks: [Double] = []
    var menu: Double = 0  // 0…1 the menu-bar menu showing
    var open: Double = 0  // 0…1 bubble appearing
    var typed = 0  // characters of the question in the input box
    var sent = false
    var answered = 0.0  // 0…1 answer fading in
    var mood = Mood.idle
}

func chatFrame(at t: Double) -> ChatFrame {
    let rest = CGPoint(x: 260, y: 300)
    var f = ChatFrame(cursor: rest)
    switch t {
    case ..<0.5: break
    case ..<1.4: f.cursor = lerp(rest, menuIcon, ease((t - 0.5) / 0.9))
    case ..<1.9:  // click the icon
        f.cursor = menuIcon
        f.clicks = [(t - 1.4) / 0.4].filter { $0 <= 1 }
    case ..<2.6: f.cursor = lerp(menuIcon, menuItem, ease((t - 1.9) / 0.5))
    default:  // choose "Chat with Claude", then ask
        f.cursor = menuItem
        f.clicks = [(t - 2.6) / 0.4].filter { $0 <= 1 }
        f.open = ease((t - 2.9) / 0.35)
        f.typed = Int(Double(question.count) * min(max((t - 3.5) / 1.5, 0), 1))
        f.sent = t >= 5.3
        if f.sent && t < 6.5 { f.mood = .thinking }
        if t >= 6.5 { f.mood = .happy; f.answered = ease((t - 6.5) / 0.4) }
    }
    f.menu = min(ease((t - 1.5) / 0.15), 1 - ease((t - 2.8) / 0.15))
    return f
}

struct ChatView: View {
    let frame: ChatFrame
    let dog: CGImage

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(white: 0.13)
            menuBar
            if frame.open > 0 {
                bubble
                    .scaleEffect(0.85 + 0.15 * frame.open, anchor: .bottomTrailing)
                    .opacity(frame.open)
                    .offset(x: 140, y: 40)
                DogView(dog: dog, mood: frame.mood)
                    .frame(width: 130, height: 130)
                    .opacity(frame.open)
                    .position(chatDog)
            }
            if frame.menu > 0 {
                menu.opacity(frame.menu).offset(x: menuIcon.x - 170, y: 28)
            }
            ForEach(Array(frame.clicks.enumerated()), id: \.offset) { _, p in
                Circle()
                    .stroke(Color.white.opacity(0.7 * (1 - p)), lineWidth: 2)
                    .frame(width: 10 + 40 * p, height: 10 + 40 * p)
                    .position(frame.cursor)
            }
            Image(systemName: "cursorarrow")
                .font(.system(size: 22))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.6), radius: 1.5)
                .position(x: frame.cursor.x + 6, y: frame.cursor.y + 10)
        }
        .frame(width: 760, height: 440)
    }

    private var menuBar: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Color(white: 0.2)).frame(width: 760, height: 26)
            RoundedRectangle(cornerRadius: 4.5)
                .fill(Color(red: 0xE0 / 255, green: 0x72 / 255, blue: 0x54 / 255))
                .frame(width: 18, height: 18)
                .overlay(Text("R").font(.system(size: 13, weight: .bold).italic()).foregroundStyle(.white))
                .position(menuIcon)
            Text("Wed 12:40")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .position(x: 712, y: 13)
        }
    }

    private var menu: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(["Chat with Claude", "Engine", "Quit Roger"], id: \.self) { title in
                HStack {
                    Text(title)
                    Spacer()
                    if title == "Engine" { Image(systemName: "chevron.right").font(.system(size: 10)) }
                }
                .font(.system(size: 13))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(title == "Chat with Claude" && frame.cursor == menuItem ? Color.accentColor : .clear,
                            in: RoundedRectangle(cornerRadius: 5))
            }
        }
        .padding(5)
        .frame(width: 190)
        .background(Color(white: 0.24), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.12)))
    }

    private var bubble: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Chat with Claude")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
            VStack(spacing: 8) {
                if frame.sent {
                    message(question, fromUser: true)
                }
                if frame.answered > 0 {
                    message(answer, fromUser: false).opacity(frame.answered)
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            Text(frame.sent ? "" : String(question.prefix(frame.typed)))
                .font(.system(size: 13))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                .padding(.horizontal, 8)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
        }
        .padding(12)
        .frame(width: 580, height: 270)
        .background(Color(white: 0.21), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.white.opacity(0.1)))
    }

    private func message(_ text: String, fromUser: Bool) -> some View {
        HStack {
            if fromUser { Spacer(minLength: 60) }
            Text((try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text))
                .font(.system(size: 13))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(fromUser ? Color.accentColor.opacity(0.45) : Color.white.opacity(0.09),
                            in: RoundedRectangle(cornerRadius: 12))
            if !fromUser { Spacer(minLength: 60) }
        }
    }
}

/// The dog with its mood badge, shared by all scenes.
struct DogView: View {
    let dog: CGImage
    let mood: Mood

    var body: some View {
        Image(decorative: dog, scale: 1)
            .resizable()
            .overlay(alignment: .topTrailing) {
                switch mood {
                case .idle: EmptyView()
                case .thinking:
                    Image(systemName: "ellipsis.bubble.fill").foregroundStyle(.yellow)
                        .font(.system(size: 26)).offset(x: -12, y: 12)
                case .happy:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        .font(.system(size: 26)).offset(x: -12, y: 12)
                }
            }
    }
}

// MARK: - Main

let args = CommandLine.arguments
guard args.count == 4,
      let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil) else {
    print("usage: render-demo <docs/roger.png> <demo.png> <chat.png>")
    exit(1)
}
let dogFrames = (0..<CGImageSourceGetCount(source)).compactMap { CGImageSourceCreateImageAtIndex(source, $0, nil) }
let dogFrameDuration = 2 / 29.97  // docs/roger.png holds every second frame of the animation

/// Writes an animated PNG of `seconds` at `fps`; `draw` gets the time and how far the dog has played.
@MainActor
func render(_ path: String, seconds: Double, draw: (Double, inout Double) -> AnyView) -> Bool {
    let total = Int(seconds * fps)
    let out = URL(fileURLWithPath: path) as CFURL
    guard let file = CGImageDestinationCreateWithURL(out, "public.png" as CFString, total, nil) else { return false }
    CGImageDestinationSetProperties(file, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 0]] as CFDictionary)
    let timing = [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: 1 / fps]] as CFDictionary
    var dogClock = 0.0
    for i in 0..<total {
        let renderer = ImageRenderer(content: draw(Double(i) / fps, &dogClock))
        renderer.scale = 1
        if let image = renderer.cgImage { CGImageDestinationAddImage(file, image, timing) }
    }
    return CGImageDestinationFinalize(file)
}

func dogFrame(_ clock: Double) -> CGImage {
    dogFrames[Int(clock / dogFrameDuration) % dogFrames.count]
}

MainActor.assumeIsolated {
    let demo = render(args[2], seconds: sceneLength * Double(scenes.count)) { time, dogClock in
        var f = frame(at: time)
        // The dog moves faster while thinking, like in the app (1.2× instead of 0.5×).
        dogClock += (f.mood == .thinking ? 1.2 : 0.5) / fps
        f.dogTime = dogClock
        return AnyView(DemoView(frame: f, dog: dogFrame(dogClock)))
    }
    let chat = render(args[3], seconds: chatLength) { time, dogClock in
        let f = chatFrame(at: time)
        dogClock += (f.mood == .thinking ? 1.2 : 0.5) / fps
        return AnyView(ChatView(frame: f, dog: dogFrame(dogClock)))
    }
    exit(demo && chat ? 0 : 1)
}
