import SwiftUI
import WidgetKit

@main
struct SplitflapApp: App {
    private let config = AppConfiguration.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .windowStyle(.plain)
        .windowResizability(.contentSize)
        .commands {
            // Replace the default "New Window" (Cmd+N) with our compose action.
            CommandGroup(replacing: .newItem) {
                if config.isWriteEnabled {
                    Button("New Message") {
                        NotificationCenter.default.post(name: .newMessage, object: nil)
                    }
                    .keyboardShortcut("n", modifiers: .command)
                }
            }
        }
    }
}
