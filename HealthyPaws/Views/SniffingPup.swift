import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// The pup in its lab coat, nose to the ground, with the files being checked coming along to be sniffed.
struct SniffingPup: View {
    /// The file being checked, as it's shown. One of its kind comes along next.
    let current: String
    /// False while the scan is paused or stopping: the pup stands still, and so do the files.
    let isSniffing: Bool
    var width: CGFloat = 230

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var latest = ""
    @State private var files = ["pdf", "dmg", "zip", "pkg", "txt"].enumerated().map { PassingFile(id: $0.offset, kind: $0.element) }

    // In the animation's own pixels.
    private static let canvas = CGSize(width: 404, height: 318)
    private static let nose: CGFloat = 238
    private static let fileTop: CGFloat = 254
    private static let fileSize: CGFloat = 62
    private static let gap: CGFloat = 68

    private var moving: Bool { isSniffing && !reduceMotion }
    private var scale: CGFloat { width / Self.canvas.width }

    var body: some View {
        ZStack(alignment: .topLeading) {
            TimelineView(.animation(minimumInterval: 1 / 15, paused: !moving)) { timeline in
                if let frame = SniffingFrames.shared.frame(at: moving ? timeline.date : nil) {
                    Image(decorative: frame, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: CGFloat(frame.width) * scale, height: CGFloat(frame.height) * scale)
                }
            }
            // The first has just been sniffed and the last is on its way: neither shows.
            ForEach(Array(files.enumerated()), id: \.element.id) { place, file in
                Image(nsImage: file.icon)
                    .resizable()
                    .frame(width: Self.fileSize * scale, height: Self.fileSize * scale)
                    .offset(x: (Self.nose + CGFloat(place - 1) * Self.gap - Self.fileSize / 2) * scale, y: Self.fileTop * scale)
                    .opacity(place == 0 || place == files.count - 1 ? 0 : 1)
            }
        }
        .frame(width: width, height: Self.canvas.height * scale, alignment: .topLeading)
        .accessibilityHidden(true)
        .onChange(of: current, initial: true) { latest = current }
        .task(id: moving) {
            while moving, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.1))
                if !Task.isCancelled { withAnimation(.easeInOut(duration: 0.5)) { bringNext() } }
            }
        }
    }

    private func bringNext() {
        let next = PassingFile(id: (files.last?.id ?? 0) + 1, kind: (latest as NSString).pathExtension)
        files = files.dropFirst() + [next]
    }
}

/// A file on its way to the pup's nose. Only its icon, which comes from its kind: the file itself isn't opened.
private struct PassingFile {
    let id: Int
    let icon: NSImage

    init(id: Int, kind: String) {
        self.id = id
        icon = NSWorkspace.shared.icon(for: UTType(filenameExtension: kind) ?? .data)
    }
}

/// The animation's frames, trimmed of the empty space round the pup.
private struct SniffingFrames {
    static let shared = SniffingFrames()

    private var images: [CGImage] = []
    /// When each frame gives way to the next, from the start of the loop.
    private var ends: [TimeInterval] = []

    private init() {
        guard let url = Bundle.main.url(forResource: "Sniffing", withExtension: "gif"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return }
        let pup = CGRect(x: 40, y: 40, width: 322, height: 288)
        for index in 0..<CGImageSourceGetCount(source) {
            guard let image = CGImageSourceCreateImageAtIndex(source, index, nil)?.cropping(to: pup) else { continue }
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            images.append(image)
            ends.append((ends.last ?? 0) + (gif?[kCGImagePropertyGIFDelayTime] as? Double ?? 0.1))
        }
    }

    /// The frame showing at a time; with none, the first, where the pup has its nose down.
    func frame(at date: Date?) -> CGImage? {
        guard let date, let length = ends.last, length > 0 else { return images.first }
        let time = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: length)
        return images[ends.firstIndex { time < $0 } ?? 0]
    }
}
