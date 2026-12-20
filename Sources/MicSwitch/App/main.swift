import AppKit
import MicSwitchCore

// One binary, two jobs:
//   • no arguments → the invisible background agent (this is how login launches it)
//   • any arguments → a one-shot command for micswitchctl, then exit
let arguments = Array(CommandLine.arguments.dropFirst())

if arguments.isEmpty {
    let application = NSApplication.shared
    let delegate = AgentAppDelegate()
    application.delegate = delegate
    application.setActivationPolicy(.accessory) // belt and braces alongside LSUIElement
    application.run()
} else {
    // Keep the top level synchronous so the agent branch can own the run loop.
    Task { @MainActor in
        exit(await CommandLineInterface().run(arguments))
    }
    dispatchMain()
}
