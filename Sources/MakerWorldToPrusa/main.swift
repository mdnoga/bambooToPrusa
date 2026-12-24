import AppKit
import BridgeCore

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    private var received = false, active = 0
    private var progress: NSWindow?

    func applicationDidFinishLaunching(_ n: Notification) {
        Task {
            try? await Task.sleep(for: .seconds(1))
            if !received { welcome() }
        }
    }

    func application(_ app: NSApplication, open urls: [URL]) {
        received = true
        for url in urls {
            active += 1
            Task {
                await handle(url)
                active -= 1
                if active == 0 { NSApp.terminate(nil) }
            }
        }
    }

    private func handle(_ url: URL) async {
        let timer = Task { try await Task.sleep(for: .seconds(1)); showProgress() }
        defer { timer.cancel(); hideProgress() }
        do {
            let input: Data, fallback: String
            if url.isFileURL {
                input = try Data(contentsOf: url)
                fallback = url.lastPathComponent
            } else {
                let source = try BridgeLink.parse(url.absoluteString)
                let (data, suggested) = try await Downloader(approve: { u in DispatchQueue.main.sync { MainActor.assumeIsolated { Self.askAbout(u) } } }).fetchOffMain(source)
                input = data
                let named = URLComponents(url: source, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "name" }?.value
                fallback = named ?? suggested ?? source.lastPathComponent
            }
            let (saved, notes) = try await Task.detached(priority: .userInitiated) {
                let r = try Converter.convert(input, profiles: PrusaSlicerInstall.loadProfiles())
                let name = url.isFileURL || r.title.isEmpty ? fallback : r.title
                let saved = try OutputFile.save(r.data, name: BridgeLink.safeName(name), chosen: OutputFile.folder())
                return (saved.url, r.notes + [saved.note].compactMap { $0 })
            }.value
            timer.cancel(); hideProgress()
            let config = NSWorkspace.OpenConfiguration()
            try await NSWorkspace.shared.open([saved], withApplicationAt: PrusaSlicerInstall.app, configuration: config)
            if !notes.isEmpty { alert("Opened in PrusaSlicer, with a few things to know", notes.map { "• " + $0 }.joined(separator: "\n\n")) }
        } catch is CancellationError {
        } catch {
            timer.cancel(); hideProgress()
            alert("Couldn't open this model", error.localizedDescription)
        }
    }

    private static func askAbout(_ url: URL) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Download from \(url.host ?? "this site")?"
        a.informativeText = "This isn't an address MakerWorld is known to use. Continue only if you just clicked Open in Bambu Studio on MakerWorld."
        a.addButton(withTitle: "Cancel")
        a.addButton(withTitle: "Download")
        a.window.showOnEverySpace()
        return a.runModal() == .alertSecondButtonReturn
    }

    private func alert(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.window.showOnEverySpace()
        a.runModal()
    }

    private func welcome() {
        while true {
            NSApp.activate(ignoringOtherApps: true)
            let folder = OutputFile.folder()
            let a = NSAlert()
            a.messageText = "MakerWorld to Prusa is ready"
            a.informativeText = "On MakerWorld, click Open in Bambu Studio and the model will open in PrusaSlicer. You can also convert a Bambu 3MF file you already have.\n\nModels are saved in:\n\((folder.path as NSString).abbreviatingWithTildeInPath)"
            a.addButton(withTitle: "Done")
            a.addButton(withTitle: "Choose File…")
            a.addButton(withTitle: "Change Folder…")
            a.window.showOnEverySpace()
            switch a.runModal() {
            case .alertSecondButtonReturn:
                let p = NSOpenPanel()
                p.allowedContentTypes = [.init(filenameExtension: "3mf")!]
                p.showOnEverySpace()
                if p.runModal() == .OK, let u = p.url { application(NSApp, open: [u]); return }
            case .alertThirdButtonReturn:
                let p = NSOpenPanel()
                p.canChooseFiles = false
                p.canChooseDirectories = true
                p.canCreateDirectories = true
                p.message = "Choose where converted models are saved."
                p.prompt = "Save Here"
                p.directoryURL = folder
                p.showOnEverySpace()
                if p.runModal() == .OK, let u = p.url { OutputFile.setFolder(u) }
            default:
                NSApp.terminate(nil)
                return
            }
        }
    }

    private func showProgress() {
        guard progress == nil else { return }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 76), styleMask: [.titled], backing: .buffered, defer: false)
        w.title = "MakerWorld to Prusa"
        w.isReleasedWhenClosed = false
        w.showOnEverySpace()
        let label = NSTextField(labelWithString: "Preparing your model for PrusaSlicer…")
        label.frame = NSRect(x: 20, y: 42, width: 280, height: 18)
        let bar = NSProgressIndicator(frame: NSRect(x: 20, y: 16, width: 280, height: 18))
        bar.isIndeterminate = true
        bar.startAnimation(nil)
        w.contentView?.addSubview(label); w.contentView?.addSubview(bar)
        w.center(); w.orderFrontRegardless()
        progress = w
    }

    private func hideProgress() { progress?.close(); progress = nil }
}

extension Downloader {
    /// Runs away from the main thread, so the host question can safely wait on it.
    func fetchOffMain(_ url: URL) async throws -> (Data, String?) { try await Task.detached { try await self.fetch(url) }.value }
}

extension NSWindow {
    /// PrusaSlicer or the browser may be full screen, so follow the user to any Space.
    func showOnEverySpace() {
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
