import AppKit
import SwiftUI

/// A capture remains local to General until the user confirms it.
final class RecorderModel: ObservableObject {
    @Published private(set) var recording = false
    @Published private(set) var pending: Trigger?
    @Published private(set) var rejection: String?
    private var monitor: Any?

    func start() {
        cancel()
        recording = true
        DispatchQueue.main.async { [weak self] in
            guard let self, self.recording, self.monitor == nil else { return }
            let events: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
            self.monitor = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
                guard let self, self.recording else { return event }
                if event.type == .keyDown {
                    self.receive(.keyboard(keyCode: event.keyCode,
                                           modifiers: UInt64(event.modifierFlags.rawValue) & Trigger.modifierMask))
                } else {
                    self.receive(.mouse(button: event.buttonNumber))
                }
                return nil
            }
        }
    }

    func receive(_ input: Trigger) {
        guard recording else { return }
        switch input {
        case .keyboard(53, _): cancel()
        case .mouse(0), .mouse(1):
            rejection = "Use a side button or key. Escape cancels."
        default:
            cancel()
            pending = input
        }
    }

    func confirm(in store: PresetStore) {
        if let pending { store.setTrigger(pending) }
        cancel()
    }

    func cancel() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        pending = nil
        rejection = nil
    }
}

struct TriggerRecorder: View {
    @ObservedObject var model: RecorderModel
    @ObservedObject var store: PresetStore

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            HStack {
                Button(model.recording ? "Press a button or key…" : (model.pending ?? store.trigger).displayName,
                       action: model.start)
                    .buttonStyle(FlowerButton())
                    .help("Record a shortcut. Press Escape to cancel.")
                if let pending = model.pending {
                    Button("Cancel", action: model.cancel).keyboardShortcut(.cancelAction)
                    Button("Confirm") { model.confirm(in: store) }
                        .disabled(pending == store.trigger)
                }
            }
            if let rejection = model.rejection {
                Text(rejection).font(.caption).foregroundStyle(.secondary)
            } else if model.recording {
                Text("Escape cancels.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .onDisappear(perform: model.cancel)
    }
}
