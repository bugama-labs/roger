// Renders docs/demo.png, the animated "how it works" picture in the README.
//
//   swiftc -swift-version 5 tools/render-demo.swift -o /tmp/render-demo
//   /tmp/render-demo docs/roger.png docs/demo.png
//
// The dog comes from docs/roger.png (made by `Roger --render-readme`); the fixed texts are real
// Roger output. The scene is drawn with SwiftUI and saved as an animated PNG.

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

            dogView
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

    private var dogView: some View {
        Image(decorative: dog, scale: 1)
            .resizable()
            .overlay(alignment: .topTrailing) {
                switch frame.mood {
                case .idle: EmptyView()
                case .thinking:
                    Image(systemName: "ellipsis.bubble.fill").foregroundStyle(.yellow)
                        .font(.system(size: 28)).offset(x: -14, y: 14)
                case .happy:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        .font(.system(size: 28)).offset(x: -14, y: 14)
                }
            }
    }
}

// MARK: - Main

let args = CommandLine.arguments
guard args.count == 3,
      let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil) else {
    print("usage: render-demo <docs/roger.png> <out.png>")
    exit(1)
}
let dogFrames = (0..<CGImageSourceGetCount(source)).compactMap { CGImageSourceCreateImageAtIndex(source, $0, nil) }
let dogFrameDuration = 2 / 29.97  // docs/roger.png holds every second frame of the animation

MainActor.assumeIsolated {
    let total = Int(sceneLength * Double(scenes.count) * fps)
    let out = URL(fileURLWithPath: args[2]) as CFURL
    guard let file = CGImageDestinationCreateWithURL(out, "public.png" as CFString, total, nil) else { exit(1) }
    CGImageDestinationSetProperties(file, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 0]] as CFDictionary)
    let timing = [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: 1 / fps]] as CFDictionary

    var dogClock = 0.0
    for i in 0..<total {
        var f = frame(at: Double(i) / fps)
        // The dog moves faster while thinking, like in the app (1.2× instead of 0.5×).
        dogClock += (f.mood == .thinking ? 1.2 : 0.5) / fps
        f.dogTime = dogClock
        let dog = dogFrames[Int(f.dogTime / dogFrameDuration) % dogFrames.count]
        let renderer = ImageRenderer(content: DemoView(frame: f, dog: dog))
        renderer.scale = 1
        if let image = renderer.cgImage { CGImageDestinationAddImage(file, image, timing) }
    }
    exit(CGImageDestinationFinalize(file) ? 0 : 1)
}
