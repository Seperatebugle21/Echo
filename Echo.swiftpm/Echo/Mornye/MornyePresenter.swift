import SwiftUI

// ============================================================
// MARK: - Mornye
// ============================================================
//
// Mornye (https://github.com/mornyeapp/Mornye) is embedded in Echo as a
// Flutter module: its source is in Mornye/, Scripts/build-mornye.sh builds it
// and project.yml links it when generated with ECHO_WITH_MORNYE=YES. Builds
// without it still show the button and explain that Mornye is missing.

/// Opens Mornye full screen, from Fetch or from Mornye's own widget.
@MainActor
@Observable
final class MornyePresenter {

    static let shared = MornyePresenter()

    /// Whether this build of Echo contains Mornye.
    static var isIncluded: Bool {
        #if ECHO_WITH_MORNYE
        true
        #else
        false
        #endif
    }

    var isPresented = false
    var showsUnavailable = false

    private init() {}

    func open() {
        #if ECHO_WITH_MORNYE
        MornyeEngine.shared.start()
        isPresented = true
        #else
        showsUnavailable = true
        #endif
    }

    /// Hands Mornye the URLs that are its own: mornye:// (extension
    /// sign-in, its widget), Discord's callback and opened audio files.
    /// Returns false for every other URL.
    func handle(_ url: URL) -> Bool {
        let scheme = url.scheme?.lowercased() ?? ""
        let isMornyeLink = scheme == "mornye" || scheme.hasPrefix("discord-")
        let isAudioFile = url.isFileURL && Self.audioExtensions.contains(url.pathExtension.lowercased())
        guard isMornyeLink || isAudioFile else { return false }

        #if ECHO_WITH_MORNYE
        MornyeEngine.shared.open(url)
        if isAudioFile { isPresented = true }
        #else
        // Without Mornye, an audio file opened with Echo joins Echo's library.
        if isAudioFile { MusicLibraryManager.shared.importSong(from: url) }
        #endif
        return true
    }

    private static let audioExtensions: Set<String> = [
        "flac", "alac", "wav", "aiff", "aif", "opus", "ogg", "mp3", "aac", "m4a",
    ]
}


// ============================================================
// MARK: - Presentation
// ============================================================

private struct MornyePresentationModifier: ViewModifier {

    @Bindable private var presenter = MornyePresenter.shared

    func body(content: Content) -> some View {
        content
            #if ECHO_WITH_MORNYE
            .fullScreenCover(isPresented: $presenter.isPresented) {
                MornyeScreen {
                    presenter.isPresented = false
                }
                .ignoresSafeArea()
            }
            #endif
            .alert(
                "mornye_unavailable_title",
                isPresented: $presenter.showsUnavailable
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("mornye_unavailable_message")
            }
    }
}

extension View {

    /// Presents Mornye over Echo when it is opened.
    func mornyePresentation() -> some View {
        modifier(MornyePresentationModifier())
    }
}


// ============================================================
// MARK: - Mark
// ============================================================

/// Mornye's mark (an arrow down between two bars), drawn from its SVG so it
/// takes the foreground style like an SF Symbol.
struct MornyeMark: View {

    var body: some View {
        MornyeMarkShape()
            .aspectRatio(38 / 50, contentMode: .fit)
            .accessibilityHidden(true)
    }
}

/// The mark's strokes, from the SVG's 38 × 50 viewBox (x 31…69, y 23…73)
/// with its 7-point round stroke, scaled to the rectangle.
private struct MornyeMarkShape: Shape {

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / 38, rect.height / 50)
        let origin = CGPoint(x: rect.midX - 19 * scale, y: rect.midY - 25 * scale)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: origin.x + (x - 31) * scale, y: origin.y + (y - 23) * scale)
        }
        var path = Path()
        path.move(to: point(50, 27)); path.addLine(to: point(50, 68))
        path.move(to: point(38, 57)); path.addLine(to: point(50, 69)); path.addLine(to: point(62, 57))
        path.move(to: point(35, 36)); path.addLine(to: point(35, 46))
        path.move(to: point(65, 36)); path.addLine(to: point(65, 46))
        return path.strokedPath(StrokeStyle(lineWidth: 7 * scale, lineCap: .round, lineJoin: .round))
    }
}
