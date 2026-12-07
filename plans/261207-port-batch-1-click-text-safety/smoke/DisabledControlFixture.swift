import AppKit

// A disabled button and a disabled slider. The first argument is a directory. The fixture writes
// <dir>/state.json as {"clicks": N, "value": V, "applied": "<last command>"} every 30 ms, and reads <dir>/command:
// "enable" enables both controls, any other text disables them. Two always-enabled buttons, "Enable in 1.5 s" and
// "Disable in 1.5 s", change the state after a delay: the tool's read-back after pressing one still sees the old
// state, so the next press on the target runs on a stale snapshot and proves the tool reads AXEnabled live.
final class DisabledController: NSObject {
    let root: URL
    let window = NSWindow(
        contentRect: NSRect(x: 160, y: 160, width: 440, height: 240),
        styleMask: [.titled],
        backing: .buffered,
        defer: false
    )
    let button = NSButton(title: "Disabled target", target: nil, action: nil)
    let slider = NSSlider(value: 20, minValue: 0, maxValue: 100, target: nil, action: nil)
    let enableLater = NSButton(title: "Enable in 1.5 s", target: nil, action: nil)
    let disableLater = NSButton(title: "Disable in 1.5 s", target: nil, action: nil)
    var clicks = 0
    var applied = ""

    init(root: URL) {
        self.root = root
    }

    func publish() {
        do {
            let data = try JSONSerialization.data(
                withJSONObject: ["clicks": clicks, "value": slider.doubleValue, "applied": applied]
            )
            try data.write(to: root.appendingPathComponent("state.json"), options: .atomic)
        } catch {
            FileHandle.standardError.write(Data("could not write state: \(error)\n".utf8))
        }
    }

    @objc func press() {
        clicks += 1
        publish()
    }

    func apply(_ command: String) {
        button.isEnabled = command == "enable"
        slider.isEnabled = command == "enable"
        applied = command
        publish()
    }

    @objc func scheduleEnable() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.apply("enable") }
    }

    @objc func scheduleDisable() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.apply("disable") }
    }

    func start() {
        window.title = "OCU Disabled Fixture"
        button.target = self
        button.action = #selector(press)
        button.frame = NSRect(x: 30, y: 150, width: 250, height: 36)
        slider.frame = NSRect(x: 30, y: 70, width: 300, height: 28)
        slider.setAccessibilityIdentifier("disabled-slider")
        button.isEnabled = false
        slider.isEnabled = false
        enableLater.target = self
        enableLater.action = #selector(scheduleEnable)
        enableLater.frame = NSRect(x: 300, y: 190, width: 130, height: 30)
        disableLater.target = self
        disableLater.action = #selector(scheduleDisable)
        disableLater.frame = NSRect(x: 300, y: 150, width: 130, height: 30)
        window.contentView?.addSubview(button)
        window.contentView?.addSubview(slider)
        window.contentView?.addSubview(enableLater)
        window.contentView?.addSubview(disableLater)
        Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in
            guard let self else { return }
            let commandURL = self.root.appendingPathComponent("command")
            if let command = try? String(contentsOf: commandURL, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines),
                command != self.applied
            {
                self.apply(command)
            }
            self.publish()
        }
        window.makeKeyAndOrderFront(nil)
        publish()
    }
}

let arguments = CommandLine.arguments
guard arguments.count >= 2 else {
    FileHandle.standardError.write(Data("usage: DisabledControlFixture <state-dir>\n".utf8))
    exit(2)
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let controller = DisabledController(root: URL(fileURLWithPath: arguments[1], isDirectory: true))
controller.start()
app.run()
