import SwiftUI
import UIKit

// ============================================================
// MARK: - Launch screen
// ============================================================
//
// Continues the static launch screen exactly (the same black or white note,
// without background, on the system background, in the same place). Once
// the app has finished loading — the library and its artist index are in,
// and the app draws frames without hitches again — the note pulls back,
// springs open and the screen fades into the app.
//
// The animation runs in Core Animation, on the render server, so nothing
// the app does at that moment can make it stutter.

/// Shows the launch screen until the library is ready, then plays it out.
struct EchoLaunchOverlay: View {
    @State private var library = MusicLibraryManager.shared
    let onFinished: () -> Void

    var body: some View {
        EchoLaunchScreen(isLoading: !libraryReady, onFinished: onFinished)
    }

    private var libraryReady: Bool {
        !library.isLoadingArtists && (library.songs.isEmpty || !library.artistGroups.isEmpty)
    }
}

struct EchoLaunchScreen: View {
    let isLoading: Bool
    let onFinished: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        EchoLaunchCanvas(isLoading: isLoading, reduceMotion: reduceMotion, onFinished: onFinished)
            .ignoresSafeArea()
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: "Echo"))
    }
}

private struct EchoLaunchCanvas: UIViewRepresentable {
    let isLoading: Bool
    let reduceMotion: Bool
    let onFinished: () -> Void

    func makeUIView(context: Context) -> EchoLaunchView {
        EchoLaunchView()
    }

    func updateUIView(_ view: EchoLaunchView, context: Context) {
        view.onFinished = onFinished
        if !isLoading {
            view.exitWhenSettled(reduceMotion: reduceMotion)
        }
    }
}


// MARK: - The view

final class EchoLaunchView: UIView {

    var onFinished: (() -> Void)?

    /// The background and the note, faded out together.
    private let content = UIView()
    private let logo = UIImageView()
    private var exitScheduled = false
    private var waiter: EchoFrameSettler?

    /// The same size as the note in LaunchScreen.storyboard.
    static let logoSize: CGFloat = 92

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        content.backgroundColor = .systemBackground
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)

        logo.image = UIImage(named: "EchoLaunchMark")?.withRenderingMode(.alwaysTemplate)
        logo.tintColor = .label
        logo.contentMode = .scaleAspectFit
        logo.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(logo)

        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
            logo.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            logo.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            logo.widthAnchor.constraint(equalToConstant: Self.logoSize),
            logo.heightAnchor.constraint(equalToConstant: Self.logoSize)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Plays the exit once the app draws smoothly again after loading.
    func exitWhenSettled(reduceMotion: Bool) {
        guard !exitScheduled else { return }
        exitScheduled = true
        waiter = EchoFrameSettler { [weak self] in
            self?.waiter = nil
            self?.playExit(reduceMotion: reduceMotion)
        }
        waiter?.start()
    }

    private func playExit(reduceMotion: Bool) {
        let rate = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        let now = CACurrentMediaTime()

        if reduceMotion {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.duration = 0.3
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            fade.preferredFrameRateRange = rate
            content.layer.opacity = 0
            content.layer.add(fade, forKey: "launch.fade")
            finish(after: 0.32)
            return
        }

        // 1. A small pull back.
        let anticipation = CABasicAnimation(keyPath: "transform.scale")
        anticipation.fromValue = 1
        anticipation.toValue = 0.785
        anticipation.duration = 0.13
        anticipation.beginTime = now
        anticipation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        anticipation.fillMode = .forwards
        anticipation.isRemovedOnCompletion = false
        anticipation.preferredFrameRateRange = rate

        // 2. A quick, elastic opening (a spring with a 0.42 s response
        //    and 0.58 damping).
        let opening = CASpringAnimation(keyPath: "transform.scale")
        opening.mass = 1
        opening.stiffness = 224
        opening.damping = 17.35
        opening.fromValue = 0.785
        opening.toValue = 1.55
        opening.beginTime = now + 0.13
        opening.duration = opening.settlingDuration
        opening.fillMode = .forwards
        opening.isRemovedOnCompletion = false
        opening.preferredFrameRateRange = rate

        // 3. The app shows through while the note opens.
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.beginTime = now + 0.13
        fade.duration = 0.34
        fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
        fade.fillMode = .backwards
        fade.preferredFrameRateRange = rate

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        logo.layer.transform = CATransform3DMakeScale(1.55, 1.55, 1)
        content.layer.opacity = 0
        logo.layer.add(anticipation, forKey: "launch.anticipation")
        logo.layer.add(opening, forKey: "launch.opening")
        content.layer.add(fade, forKey: "launch.fade")
        CATransaction.commit()

        // 4. Gone once the fade has ended.
        finish(after: 0.13 + 0.38)
    }

    private func finish(after delay: TimeInterval) {
        isUserInteractionEnabled = false
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.onFinished?()
        }
    }
}


// MARK: - Waiting for smooth frames

/// Calls back once the main thread delivers a run of frames on time, so the
/// exit starts after the app's first heavy work rather than during it.
private final class EchoFrameSettler: NSObject {

    private let onSettled: () -> Void
    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private var smoothFrames = 0
    private var startedAt: CFTimeInterval = 0

    /// Frames in a row that must arrive on time.
    private let needed = 8
    /// The exit never waits longer than this once loading is done.
    private let limit: CFTimeInterval = 3

    init(onSettled: @escaping () -> Void) {
        self.onSettled = onSettled
    }

    func start() {
        startedAt = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        defer { lastTimestamp = link.timestamp }
        guard lastTimestamp > 0 else { return }
        let expected = max(link.targetTimestamp - link.timestamp, 1.0 / 120)
        let actual = link.timestamp - lastTimestamp
        smoothFrames = actual <= expected * 1.5 ? smoothFrames + 1 : 0
        if smoothFrames >= needed || link.timestamp - startedAt > limit {
            link.invalidate()
            self.link = nil
            onSettled()
        }
    }
}
