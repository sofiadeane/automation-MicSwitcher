import AppKit
import MicSwitchCore

/// The background agent's lifecycle. No windows, no Dock icon (LSUIElement), no menu bar item.
/// After launch it just sits idle until CoreAudio or the config folder pokes it.
@MainActor
final class AgentAppDelegate: NSObject, NSApplicationDelegate {
    private let paths = AppPaths.standard
    private lazy var configurationManager = ConfigurationManager(paths: paths)
    private lazy var logger = ErrorLogger(file: paths.logFile)
    private lazy var notifier = NotificationService(logger: logger)
    private lazy var instanceLock = InstanceLock(url: paths.lockFile)
    private var coordinator: AutomationCoordinator?
    private var signalSources: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard instanceLock.acquire() else {
            // Another copy is already on duty. Bow out quietly.
            NSApp.terminate(nil)
            return
        }
        installSignalHandlers()

        let configuration = configurationManager.load()
        if case .loaded(let loaded) = configuration {
            logger.update(settings: loaded.logging)
            if loaded.notifications.enabled {
                Task { await notifier.requestAuthorizationIfNeeded() }
            }
        }

        let coordinator = AutomationCoordinator(hardware: CoreAudioHardwareClient(), notifier: notifier,
                                                logger: logger, scheduler: MainQueueScheduler())
        do {
            try coordinator.start(configuration: configuration)
        } catch {
            logger.error("Couldn't start listening for audio devices: \(error). Quitting.")
            NSApp.terminate(nil)
            return
        }
        self.coordinator = coordinator

        configurationManager.startWatching { [weak self] result in
            guard let self else { return }
            if case .loaded(let loaded) = result { self.logger.update(settings: loaded.logging) }
            self.coordinator?.apply(result)
        }

        if LoginItemManager.state != .enabled {
            logger.info("Login item status: \(LoginItemManager.explanation)")
        }
        logger.debug("MicSwitch agent started (pid \(getpid())).")
    }

    func applicationWillTerminate(_ notification: Notification) {
        shutDown()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    private func shutDown() {
        coordinator?.stop()
        coordinator = nil
        configurationManager.stopWatching()
        instanceLock.release()
    }

    /// `kill`, logout and the uninstaller all send SIGTERM. Handle it so the CoreAudio
    /// listener gets removed properly instead of the process just vanishing.
    private func installSignalHandlers() {
        for signalNumber in [SIGTERM, SIGINT, SIGHUP] {
            signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated {
                    self?.shutDown()
                    exit(0)
                }
            }
            source.resume()
            signalSources.append(source)
        }
    }
}
