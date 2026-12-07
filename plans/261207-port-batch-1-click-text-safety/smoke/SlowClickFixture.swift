import AppKit

// A window with a slow button and a fast button. Each press is counted and written as JSON to the state file named
// by the first argument: {"slow": N, "fast": M}. The slow button keeps the main thread busy for the number of seconds
// in the optional second argument (default 2), longer than the accessibility messaging timeout, so an AXPress on it
// answers cannotComplete while the handler still runs.
final class SlowClickController: NSObject {
    let window = NSWindow(
        contentRect: NSRect(x: 180, y: 180, width: 420, height: 220),
        styleMask: [.titled],
        backing: .buffered,
        defer: false
    )
    let stateURL: URL
    let slowSeconds: TimeInterval
    var slowCount = 0
    var fastCount = 0

    init(stateURL: URL, slowSeconds: TimeInterval) {
        self.stateURL = stateURL
        self.slowSeconds = slowSeconds
    }

    func publish() {
        do {
            let data = try JSONSerialization.data(withJSONObject: ["slow": slowCount, "fast": fastCount])
            try data.write(to: stateURL, options: .atomic)
        } catch {
            FileHandle.standardError.write(Data("could not write state: \(error)\n".utf8))
        }
    }

    func start() {
        window.title = "OCU Slow Click Fixture"
        let buttons: [(String, CGFloat, Selector)] = [
            ("Slow action", 120, #selector(slow)),
            ("Fast action", 50, #selector(fast)),
        ]
        for (title, y, selector) in buttons {
            let button = NSButton(title: title, target: self, action: selector)
            button.frame = NSRect(x: 30, y: y, width: 300, height: 40)
            window.contentView?.addSubview(button)
        }
        publish()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func slow() {
        slowCount += 1
        publish()
        Thread.sleep(forTimeInterval: slowSeconds)
    }

    @objc func fast() {
        fastCount += 1
        publish()
    }
}

let arguments = CommandLine.arguments
guard arguments.count >= 2 else {
    FileHandle.standardError.write(Data("usage: SlowClickFixture <state-file> [slow-seconds]\n".utf8))
    exit(2)
}
let slowSeconds = arguments.count >= 3 ? (TimeInterval(arguments[2]) ?? 2) : 2
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let controller = SlowClickController(stateURL: URL(fileURLWithPath: arguments[1]), slowSeconds: slowSeconds)
controller.start()
app.run()
