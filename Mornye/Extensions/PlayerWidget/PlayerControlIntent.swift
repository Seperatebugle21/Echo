import AppIntents

@available(iOS 17.0, *)
struct PlayerControlIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Control music playback"
    static var openAppWhenRun = false

    @Parameter(title: "Action") var action: String

    init() { action = "toggle" }
    init(_ action: String) { self.action = action }

    func perform() async throws -> some IntentResult {
        #if !PLAYER_WIDGET_EXTENSION
        // Inside Echo: Mornye's player runs in Echo's process.
        _ = await MornyeWidgetCommands.perform(action)
        #endif
        return .result()
    }
}
