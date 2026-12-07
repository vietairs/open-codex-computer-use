// Text input fixture for the type_text smoke legs (M-U1, M-U2, M-U5; M-U6 runs in Lark/Feishu).
//
// Build and run:
//
//   tmp="$(mktemp -d)"
//   swiftc -o "$tmp/TextInputFixture" TextInputFixture.swift
//   "$tmp/TextInputFixture" "$tmp/text-state.json" "$tmp/text-command.json" &
//
// The fixture writes its state to the first path every 30 ms and applies a command whenever the command file holds
// a new "serial". Write a command with, for example:
//
//   echo '{"serial": 1, "reset": true, "target": "view", "selection": [6, 5]}' > "$tmp/text-command.json"
//
// Command keys (all optional except "serial"):
//   reset                 true restores every input and flag: view "hello world", field "hello", secure "hunter2".
//   target                "view" (Document input, an NSTextView), "field" (Secondary input, an NSTextField),
//                         "secure" (Password input, an NSSecureTextField), "sheet" (Sheet input, in a sheet).
//                         The target becomes the window's first responder.
//   text                  replaces the target's text before focusing it.
//   selection             [location, length] set on the target after focusing it (UTF-16 units).
//   valueWritable         false makes the view report AXValue as not settable.
//   selectedWritable      false makes the view report AXSelectedText as not settable.
//   rejectSelectedWrite   true makes the view refuse AXSelectedText writes.
//   rejectValueWrite      true makes the view refuse AXValue writes.
//   rejectCaretWrite      true makes the view refuse AXSelectedTextRange writes.
//   exposeSecureValue     true makes the password field answer AXValue and AXSelectedText in clear, like a
//                         misbehaving app. The secret must still never appear in get_app_state or find_elements.
//
// State keys: serial, target, view, field, secure, sheet, selection (the view's), fieldSelection, valueWrites,
// selectedWrites, keyEvents (key-down events the view and the field received).
//
// Legs (fill FIELD_INDEX from the first get_app_state of each calls file, as a string):
//
// M-U1  click, then type. `{"serial": N, "reset": true, "target": "view"}`, then
//       `open-computer-use call --calls-file m-u1-click-then-type.calls.json --sleep 0.5` and
//       `m-u1-click-accessibility-then-type.calls.json`. Record "field": "X" (AppKit selected all on focus, so the
//       replacement followed that selection) or "helloX" for each click method. Reset between the two runs.
// M-U2  replace a selection. `{"serial": N, "reset": true, "target": "view", "selection": [6, 5]}`, then
//       m-u2-type-into-view.calls.json: expect "view": "hello X", "selection": [7, 0], "selectedWrites": 1.
//       Value-only path: add "selectedWritable": false; expect "hello X", "selection": [7, 0], "valueWrites": 1.
//       Rejected write: add "selectedWritable": false and "rejectValueWrite": true; expect an error that says
//       "Read the current text before retrying", "view": "hello world", "valueWrites": 1 and "keyEvents": 0.
// M-U5  password field. `{"serial": N, "reset": true, "target": "secure", "selection": [7, 0]}`, then
//       m-u5-secure-field.calls.json with the fixture frontmost, and again after clicking another app so the
//       fixture is in the background. Expect "secure": "hunter2X". Repeat with "exposeSecureValue": true. In every
//       run, no "hunter2" appears in the get_app_state or find_elements output.
// M-U6  Electron rich text (merge gate). In Lark/Feishu, click a message input so it holds focus, then run
//       m-u6-electron-type.calls.json (change "app" for another Electron app). The text either lands once or the
//       call returns an error. It never reports success with an empty input and never types the text twice.
//
// Quit with `kill %1` (the fixture also exits after 10 minutes).

import AppKit

final class TextInputApplication: NSApplication {}

/// Counts key-down events, so a leg can prove that a refused write sent no keystrokes.
final class KeyCounter {
    var keyEvents = 0
}

/// A real NSTextView whose accessibility capabilities can be narrowed and whose writes can be refused, through the
/// legacy attribute methods that the accessibility server still calls.
final class ProbeTextView: NSTextView {
    var valueWritable = true
    var selectedWritable = true
    var rejectSelectedWrite = false
    var rejectValueWrite = false
    var rejectCaretWrite = false
    var valueWrites = 0
    var selectedWrites = 0

    override func accessibilityAttributeValue(_ attribute: NSAccessibility.Attribute) -> Any? {
        if attribute == .value {
            return string
        }
        if attribute == .selectedTextRange {
            return NSValue(range: selectedRange())
        }
        return super.accessibilityAttributeValue(attribute)
    }

    override func accessibilityIsAttributeSettable(_ attribute: NSAccessibility.Attribute) -> Bool {
        switch attribute {
        case .value:
            return valueWritable
        case .selectedTextRange:
            return true
        case .selectedText:
            return selectedWritable
        default:
            return super.accessibilityIsAttributeSettable(attribute)
        }
    }

    override func accessibilitySetValue(_ value: Any?, forAttribute attribute: NSAccessibility.Attribute) {
        if attribute == .value, let value = value as? String {
            valueWrites += 1
            if rejectValueWrite {
                NSException(name: .invalidArgumentException, reason: "The fixture refuses value writes", userInfo: nil).raise()
                return
            }
            string = value
        } else if attribute == .selectedTextRange, let value = value as? NSValue {
            if rejectCaretWrite {
                NSException(name: .invalidArgumentException, reason: "The fixture refuses caret writes", userInfo: nil).raise()
                return
            }
            setSelectedRange(value.rangeValue)
        } else if attribute == .selectedText, let value = value as? String {
            selectedWrites += 1
            if rejectSelectedWrite {
                NSException(name: .invalidArgumentException, reason: "The fixture refuses selected text writes", userInfo: nil).raise()
                return
            }
            insertText(value, replacementRange: selectedRange())
        } else {
            super.accessibilitySetValue(value, forAttribute: attribute)
        }
    }
}

/// A password field that can answer its value in clear, like a misbehaving app.
final class ProbeSecureTextField: NSSecureTextField {
    var exposeValue = false

    override func accessibilityAttributeValue(_ attribute: NSAccessibility.Attribute) -> Any? {
        if exposeValue, attribute == .value || attribute == .selectedText {
            return stringValue
        }
        return super.accessibilityAttributeValue(attribute)
    }
}

/// Counts every key-down the window delivers, whatever view holds focus. A sheet's keys are not counted.
final class CountingWindow: NSWindow {
    var counter: KeyCounter?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            counter?.keyEvents += 1
        }
        super.sendEvent(event)
    }
}

final class Controller {
    let counter = KeyCounter()
    let window = CountingWindow(
        contentRect: NSRect(x: 180, y: 180, width: 500, height: 370),
        styleMask: [.titled],
        backing: .buffered,
        defer: false
    )
    let view = ProbeTextView(frame: NSRect(x: 20, y: 140, width: 460, height: 190))
    let field = NSTextField(frame: NSRect(x: 20, y: 80, width: 460, height: 30))
    let secure = ProbeSecureTextField(frame: NSRect(x: 20, y: 30, width: 460, height: 30))
    let sheetField = NSTextField(frame: NSRect(x: 20, y: 45, width: 320, height: 30))
    var sheet: NSPanel?
    let stateURL: URL
    let commandURL: URL
    var serial = 0
    var target = "view"

    init(stateURL: URL, commandURL: URL) {
        self.stateURL = stateURL
        self.commandURL = commandURL
        window.title = "Text Input Fixture"
        window.isReleasedWhenClosed = false
        window.counter = counter
        view.isRichText = false
        view.setAccessibilityLabel("Document input")
        field.setAccessibilityLabel("Secondary input")
        secure.setAccessibilityLabel("Password input")
        sheetField.setAccessibilityLabel("Sheet input")
        window.contentView!.addSubview(view)
        window.contentView!.addSubview(field)
        window.contentView!.addSubview(secure)
        reset()
        window.makeKeyAndOrderFront(nil)
        Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    func reset() {
        if let sheet {
            window.endSheet(sheet)
            sheet.orderOut(nil)
            self.sheet = nil
        }
        view.valueWritable = true
        view.selectedWritable = true
        view.rejectSelectedWrite = false
        view.rejectValueWrite = false
        view.rejectCaretWrite = false
        view.valueWrites = 0
        view.selectedWrites = 0
        view.string = "hello world"
        field.stringValue = "hello"
        secure.stringValue = "hunter2"
        secure.exposeValue = false
        sheetField.stringValue = "save.txt"
        counter.keyEvents = 0
    }

    func apply(_ command: [String: Any]) {
        if command["reset"] as? Bool == true {
            reset()
        }
        if let flag = command["valueWritable"] as? Bool { view.valueWritable = flag }
        if let flag = command["selectedWritable"] as? Bool { view.selectedWritable = flag }
        if let flag = command["rejectSelectedWrite"] as? Bool { view.rejectSelectedWrite = flag }
        if let flag = command["rejectValueWrite"] as? Bool { view.rejectValueWrite = flag }
        if let flag = command["rejectCaretWrite"] as? Bool { view.rejectCaretWrite = flag }
        if let flag = command["exposeSecureValue"] as? Bool { secure.exposeValue = flag }

        target = command["target"] as? String ?? "view"
        if target == "sheet", sheet == nil {
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 360, height: 130),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            panel.isReleasedWhenClosed = false
            panel.contentView!.addSubview(sheetField)
            window.beginSheet(panel)
            sheet = panel
        }

        let owner: NSWindow = target == "sheet" ? sheet! : window
        let input: NSView
        switch target {
        case "field": input = field
        case "secure": input = secure
        case "sheet": input = sheetField
        default: input = view
        }
        if let text = command["text"] as? String {
            if input === view {
                view.string = text
            } else if let textField = input as? NSTextField {
                textField.stringValue = text
            }
        }
        owner.makeFirstResponder(input)
        if let range = command["selection"] as? [Int], range.count == 2 {
            let selection = NSRange(location: range[0], length: range[1])
            if input === view {
                view.setSelectedRange(selection)
            } else if let textField = input as? NSTextField {
                textField.currentEditor()?.selectedRange = selection
            }
        }
    }

    func tick() {
        if let data = try? Data(contentsOf: commandURL),
           let command = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let next = command["serial"] as? Int,
           next != serial
        {
            apply(command)
            serial = next
        }

        let range = view.selectedRange()
        let fieldRange = field.currentEditor()?.selectedRange ?? NSRange(location: NSNotFound, length: 0)
        let state: [String: Any] = [
            "serial": serial,
            "target": target,
            "view": view.string,
            "field": field.stringValue,
            "secure": secure.stringValue,
            "sheet": sheetField.stringValue,
            "selection": [range.location, range.length],
            "fieldSelection": fieldRange.location == NSNotFound ? [] : [fieldRange.location, fieldRange.length],
            "valueWrites": view.valueWrites,
            "selectedWrites": view.selectedWrites,
            "keyEvents": counter.keyEvents,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: state, options: [.sortedKeys]) {
            try? data.write(to: stateURL, options: .atomic)
        }
    }
}

guard CommandLine.arguments.count >= 3 else {
    FileHandle.standardError.write(Data("usage: TextInputFixture <state.json> <command.json>\n".utf8))
    exit(2)
}

let app = TextInputApplication.shared
app.setActivationPolicy(.accessory)
let controller = Controller(
    stateURL: URL(fileURLWithPath: CommandLine.arguments[1]),
    commandURL: URL(fileURLWithPath: CommandLine.arguments[2])
)
Timer.scheduledTimer(withTimeInterval: 600, repeats: false) { _ in
    app.terminate(nil)
}
app.run()
