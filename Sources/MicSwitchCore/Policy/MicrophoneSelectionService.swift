import Foundation

public enum SelectionOutcome: Equatable, Sendable {
    /// The target was already the default input. Nothing changed.
    case alreadySelected(AudioDevice)
    /// We changed it, and CoreAudio confirms the new default.
    case switched(from: String?, to: AudioDevice)
    /// No usable target (missing, ambiguous, …). Retrying won't help, so callers shouldn't.
    case targetUnavailable(TargetInputError)
    /// We had a target but the switch didn't take.
    case failed(reason: String)
}

/// Switches the default input and double-checks that it stuck.
@MainActor
public final class MicrophoneSelectionService {
    private let hardware: AudioHardwareClient

    public init(hardware: AudioHardwareClient) {
        self.hardware = hardware
    }

    public func selectTarget(in devices: [AudioDevice], settings: Configuration.TargetInput) -> SelectionOutcome {
        let target: AudioDevice
        switch AudioDeviceClassifier.targetInput(in: devices, settings: settings) {
        case .success(let device): target = device
        case .failure(let error): return .targetUnavailable(error)
        }

        do {
            let previous = try hardware.defaultInputDeviceUID()
            if previous == target.uid {
                return .alreadySelected(target)
            }
            try hardware.setDefaultInputDevice(uid: target.uid)

            // Read it back. If something else grabbed the default in between, we want to know.
            let confirmed = try hardware.defaultInputDeviceUID()
            guard confirmed == target.uid else {
                return .failed(reason: "Asked for \(target.name) but CoreAudio reports \(confirmed ?? "no device") as the default input.")
            }
            return .switched(from: previous, to: target)
        } catch {
            return .failed(reason: String(describing: error))
        }
    }
}
