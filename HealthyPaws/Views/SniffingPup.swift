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

    var body: some View {
        PupStage(current: current, isMoving: isSniffing && !reduceMotion)
            .frame(width: width, height: width * PupStageView.canvas.height / PupStageView.canvas.width)
            .accessibilityHidden(true)
    }
}

private struct PupStage: NSViewRepresentable {
    let current: String
    let isMoving: Bool

    func makeNSView(context: Context) -> PupStageView { PupStageView() }

    func updateNSView(_ view: PupStageView, context: Context) {
        view.current = current
        view.isMoving = isMoving
    }
}

/// The pup and the files as Core Animation layers. The system animates them by itself, so the app does no drawing of
/// its own: it only wakes to send the next file along.
private final class PupStageView: NSView {
    // In the animation's own pixels.
    static let canvas = CGSize(width: 404, height: 318)
    private static let nose: CGFloat = 238
    private static let fileTop: CGFloat = 254
    private static let fileSize: CGFloat = 62
    private static let gap: CGFloat = 68

    var current = ""
    var isMoving = false {
        didSet { if isMoving != oldValue { refresh() } }
    }

    private let stage = CALayer()
    private let pup = CALayer()
    /// In order along the ground. The first has just been sniffed and the last is on its way: neither shows.
    private var files: [CALayer] = []
    private var timer: Timer?

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        stage.anchorPoint = .zero
        stage.bounds = CGRect(origin: .zero, size: Self.canvas)
        layer?.addSublayer(stage)
        if let first = SniffingFrames.shared.images.first {
            pup.frame = CGRect(x: 0, y: 0, width: first.width, height: first.height)
            pup.contents = first
            pup.minificationFilter = .trilinear
            stage.addSublayer(pup)
        }
        for (place, kind) in ["pdf", "dmg", "zip", "pkg", "txt"].enumerated() {
            let file = CALayer()
            file.bounds = CGRect(x: 0, y: 0, width: Self.fileSize, height: Self.fileSize)
            file.minificationFilter = .trilinear
            file.contents = Self.icon(kind)
            files.append(file)
            stage.addSublayer(file)
            put(file, at: place)
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let scale = bounds.width / Self.canvas.width
        stage.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        stage.position = .zero
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refresh()
    }

    /// Starts or stops the pup and the files. Out of a window, nothing runs.
    private func refresh() {
        timer?.invalidate()
        timer = nil
        pup.removeAnimation(forKey: "sniffing")
        guard isMoving, window != nil else { return }
        let frames = SniffingFrames.shared
        if let length = frames.ends.last, length > 0 {
            let animation = CAKeyframeAnimation(keyPath: "contents")
            animation.values = frames.images
            animation.keyTimes = ([0] + frames.ends).map { NSNumber(value: $0 / length) }
            animation.calculationMode = .discrete
            animation.duration = length
            animation.repeatCount = .infinity
            pup.add(animation, forKey: "sniffing")
        }
        let next = Timer(timeInterval: 1.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.bringNext() }
        }
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    private func put(_ file: CALayer, at place: Int) {
        file.position = CGPoint(x: Self.nose + CGFloat(place - 1) * Self.gap, y: Self.fileTop + Self.fileSize / 2)
        file.opacity = place == 0 || place == 4 ? 0 : 1
    }

    private func bringNext() {
        // The one just sniffed goes round to the far end, unseen, as the kind being checked now.
        let file = files.removeFirst()
        files.append(file)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        file.contents = Self.icon((current as NSString).pathExtension)
        put(file, at: files.count - 1)
        CATransaction.commit()

        CATransaction.begin()
        CATransaction.setAnimationDuration(0.5)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        for (place, file) in files.dropLast().enumerated() { put(file, at: place) }
        CATransaction.commit()
    }

    /// A file's icon comes from its kind: the file itself isn't opened.
    private static func icon(_ kind: String) -> CGImage? {
        var size = CGRect(x: 0, y: 0, width: 128, height: 128)
        return NSWorkspace.shared.icon(for: UTType(filenameExtension: kind) ?? .data)
            .cgImage(forProposedRect: &size, context: nil, hints: nil)
    }
}

/// The animation's frames, trimmed of the empty space round the pup.
private struct SniffingFrames {
    static let shared = SniffingFrames()

    private(set) var images: [CGImage] = []
    /// When each frame gives way to the next, from the start of the loop.
    private(set) var ends: [TimeInterval] = []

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
}
