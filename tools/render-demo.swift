// Renders docs/demo.png, the animated "how it works" picture in the README.
//
//   swiftc -swift-version 5 tools/render-demo.swift -o /tmp/render-demo
//   /tmp/render-demo docs/roger.png docs/demo.png docs/chat.png docs/dot.png
//
// demo.png shows the double-click fix, chat.png the right-click chat, dot.png the click-to-dot
// and drag. The dog comes from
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
    var label: Double = 0  // 0…1 opacity of the "Double-click" label
    var mood: Mood
    var dogTime: Double  // seconds of dog animation played so far
}

let textStart = CGPoint(x: 52, y: 122)
let textEnd = CGPoint(x: 470, y: 122)
let dogCenter = CGPoint(x: 668, y: 178)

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
    case ..<2.4:  // move to the dog
        f.selected = 1
        f.cursor = lerp(textEnd, dogCenter, ease((t - 1.6) / 0.8))
    case ..<2.9:  // double-click
        f.selected = 1
        f.cursor = dogCenter
        f.clicks = [(t - 2.4) / 0.35, (t - 2.58) / 0.35].filter { $0 >= 0 && $0 <= 1 }
    case ..<4.3:  // Roger is thinking
        f.selected = 1
        f.cursor = dogCenter
        f.mood = .thinking
    default:  // fixed
        f.text = scene.after
        f.fixedGlow = max(0, 1 - (t - 4.3) / 1.2)
        f.cursor = dogCenter
        f.mood = .happy
    }
    // "Double-click" label: fades in as the cursor reaches the dog, out once Roger starts thinking.
    f.label = min(ease((t - 2.1) / 0.3), 1 - ease((t - 3.3) / 0.4))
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

            DogView(dog: dog, mood: frame.mood)
                .frame(width: 150, height: 150)
                .position(x: dogCenter.x, y: dogCenter.y)

            ForEach(Array(frame.clicks.enumerated()), id: \.offset) { _, p in
                Circle()
                    .stroke(Color.white.opacity(0.7 * (1 - p)), lineWidth: 2)
                    .frame(width: 10 + 40 * p, height: 10 + 40 * p)
                    .position(frame.cursor)
            }
            if frame.label > 0 {
                Text("Double-click")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.accentColor, in: Capsule())
                    .opacity(frame.label)
                    .position(x: dogCenter.x - 24, y: dogCenter.y - 92)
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

// MARK: - Chat scene (right-click)

let chatLength = 8.0
let question = "How do I politely say I'll be 10 minutes late?"
let answer = "Try: **\"Hi all, running about 10 minutes late. Sorry! Please go ahead and start without me.\"**\n\nSend it as early as possible, and keep it short."
let chatDog = CGPoint(x: 668, y: 362)

struct ChatFrame {
    var cursor: CGPoint
    var clicks: [Double] = []
    var label: Double = 0
    var open: Double = 0  // 0…1 bubble appearing
    var typed = 0  // characters of the question in the input box
    var sent = false
    var answered = 0.0  // 0…1 answer fading in
    var mood = Mood.idle
}

func chatFrame(at t: Double) -> ChatFrame {
    let rest = CGPoint(x: 260, y: 380)
    var f = ChatFrame(cursor: rest)
    f.label = min(ease((t - 1.2) / 0.3), 1 - ease((t - 2.6) / 0.4))
    switch t {
    case ..<0.6: break
    case ..<1.5: f.cursor = lerp(rest, chatDog, ease((t - 0.6) / 0.9))
    default:
        f.cursor = chatDog
        f.clicks = [(t - 1.6) / 0.4].filter { $0 >= 0 && $0 <= 1 }
        f.open = ease((t - 1.9) / 0.35)
        f.typed = Int(Double(question.count) * min(max((t - 2.5) / 1.5, 0), 1))
        f.sent = t >= 4.3
        if f.sent && t < 5.5 { f.mood = .thinking }
        if t >= 5.5 { f.mood = .happy; f.answered = ease((t - 5.5) / 0.4) }
    }
    return f
}

struct ChatView: View {
    let frame: ChatFrame
    let dog: CGImage

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(white: 0.13)
            if frame.open > 0 {
                bubble
                    .scaleEffect(0.85 + 0.15 * frame.open, anchor: .bottomTrailing)
                    .opacity(frame.open)
                    .offset(x: 140, y: 18)
            }
            DogView(dog: dog, mood: frame.mood)
                .frame(width: 130, height: 130)
                .position(chatDog)
            ForEach(Array(frame.clicks.enumerated()), id: \.offset) { _, p in
                Circle()
                    .stroke(Color.white.opacity(0.7 * (1 - p)), lineWidth: 2)
                    .frame(width: 10 + 40 * p, height: 10 + 40 * p)
                    .position(frame.cursor)
            }
            if frame.label > 0 {
                Text("Right-click")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.accentColor, in: Capsule())
                    .opacity(frame.label)
                    .position(x: chatDog.x - 130, y: chatDog.y + 10)
            }
            Image(systemName: "cursorarrow")
                .font(.system(size: 22))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.6), radius: 1.5)
                .position(x: frame.cursor.x + 6, y: frame.cursor.y + 10)
        }
        .frame(width: 760, height: 440)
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

// MARK: - Dot scene (click, drag, click)

let dotLength = 7.0
let dotStart = CGPoint(x: 560, y: 140)
let dotEnd = CGPoint(x: 230, y: 140)
let dogSize: CGFloat = 150
let dotSize: CGFloat = 55  // the app's 44 pt dot next to its 120 pt dog, at this scale

struct DotFrame {
    var cursor: CGPoint
    var clicks: [Double] = []
    var label = ""
    var labelOpacity = 0.0
    var center = dotStart  // where the dog or dot is
    var shrunk = 0.0  // 0 dog … 1 dot
}

func dotFrame(at t: Double) -> DotFrame {
    let rest = CGPoint(x: 400, y: 215)
    var f = DotFrame(cursor: rest)
    func show(_ text: String, from: Double, to: Double) {
        let o = min(ease((t - from) / 0.25), 1 - ease((t - to) / 0.3))
        if o > 0 { f.label = text; f.labelOpacity = o }
    }
    show("Click", from: 1.0, to: 2.1)
    show("Drag", from: 2.6, to: 4.1)
    show("Click", from: 4.4, to: 5.6)
    switch t {
    case ..<0.4: break
    case ..<1.2: f.cursor = lerp(rest, dotStart, ease((t - 0.4) / 0.8))
    case ..<2.6:
        f.cursor = dotStart
        f.clicks = [(t - 1.3) / 0.35].filter { $0 >= 0 && $0 <= 1 }
        f.shrunk = ease((t - 1.75) / 0.45)
    case ..<4.1:
        let p = ease((t - 2.6) / 1.5)
        f.cursor = lerp(dotStart, dotEnd, p)
        f.center = f.cursor
        f.shrunk = 1
    default:
        f.cursor = dotEnd
        f.center = dotEnd
        f.clicks = [(t - 4.6) / 0.35].filter { $0 >= 0 && $0 <= 1 }
        f.shrunk = 1 - ease((t - 5.0) / 0.5)
    }
    return f
}

struct DotView: View {
    let frame: DotFrame
    let dog: CGImage

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(white: 0.13)
            ZStack {
                DogView(dog: dog, mood: .idle)
                    .frame(width: dogSize, height: dogSize)
                    .scaleEffect(1 - frame.shrunk * (1 - dotSize / dogSize))
                    .blur(radius: 4 * frame.shrunk)
                    .opacity(1 - frame.shrunk)
                Circle()
                    .fill(Color(red: 0xE0 / 255, green: 0x72 / 255, blue: 0x54 / 255).gradient)
                    .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
                    .frame(width: dotSize, height: dotSize)
                    .scaleEffect(1 + (1 - frame.shrunk) * (dogSize / dotSize * 0.6 - 1))
                    .blur(radius: 8 * (1 - frame.shrunk))
                    .opacity(frame.shrunk)
            }
            .position(frame.center)
            ForEach(Array(frame.clicks.enumerated()), id: \.offset) { _, p in
                Circle()
                    .stroke(Color.white.opacity(0.7 * (1 - p)), lineWidth: 2)
                    .frame(width: 10 + 40 * p, height: 10 + 40 * p)
                    .position(frame.cursor)
            }
            if frame.labelOpacity > 0 {
                Text(frame.label)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.accentColor, in: Capsule())
                    .opacity(frame.labelOpacity)
                    .position(x: frame.cursor.x, y: frame.cursor.y - 100)
            }
            Image(systemName: "cursorarrow")
                .font(.system(size: 22))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.6), radius: 1.5)
                .position(x: frame.cursor.x + 6, y: frame.cursor.y + 10)
        }
        .frame(width: 760, height: 260)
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
guard args.count == 5,
      let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil) else {
    print("usage: render-demo <docs/roger.png> <demo.png> <chat.png> <dot.png>")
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
    let dot = render(args[4], seconds: dotLength) { time, dogClock in
        dogClock += 0.5 / fps
        return AnyView(DotView(frame: dotFrame(at: time), dog: dogFrame(dogClock)))
    }
    exit(demo && chat && dot ? 0 : 1)
}
