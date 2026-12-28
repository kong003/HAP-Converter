import SwiftUI
import HAPConverterCore

@main
struct HAPConverterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let model = AppModel.shared

    var body: some Scene {
        Window("HAP Converter", id: "main") {
            ContentView(model: model).frame(minWidth: 860, minHeight: 520)
        }
        .defaultSize(width: 1080, height: 680)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Hinzufügen …") { model.openFiles() }.keyboardShortcut("o")
                Button("Umwandeln") { model.start() }.keyboardShortcut(.return).disabled(model.startable.isEmpty)
                Button("Anhalten") { model.stop() }.keyboardShortcut(".").disabled(!model.isRunning)
                Divider()
                Button("Fertige entfernen") { model.removeFinished() }.disabled(!model.hasFinished)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task.detached(priority: .background) { Converter.removeStaleWorkFolders() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated { AppModel.shared.add(urls) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            guard AppModel.shared.isRunning else { return .terminateNow }
            let alert = NSAlert()
            alert.messageText = "Umwandlung abbrechen und beenden?"
            alert.informativeText = "Unfertige Dateien werden gelöscht. Fertige Dateien und die Originale bleiben erhalten."
            alert.addButton(withTitle: "Abbrechen und beenden")
            alert.addButton(withTitle: "Weiter umwandeln")
            guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
            Task { @MainActor in
                await AppModel.shared.stopAndWait()
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
    }

    func applicationWillTerminate(_ notification: Notification) { FFmpeg.terminateAll() }
}
