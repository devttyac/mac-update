import Foundation
import MacUpdateCore
import Observation
import ServiceManagement

@MainActor
@Observable
final class UpdateViewModel {
    static let intervalChoices = [1, 4, 12, 24]
    private static let intervalDefaultsKey = "MacUpdate.checkIntervalHours"

    private let coordinator: UpdateCoordinator
    private let notificationService = NotificationService()
    private var deduplicator = NotificationDeduplicator()
    private var scheduleTask: Task<Void, Never>?

    private(set) var snapshot: UpdateSnapshot?
    private(set) var isChecking = false
    private(set) var launchErrorMessage: String?
    private(set) var hasTopgrade = false
    private(set) var launchAtLogin = false

    var checkIntervalHours: Int {
        didSet {
            guard oldValue != checkIntervalHours else { return }
            UserDefaults.standard.set(checkIntervalHours, forKey: Self.intervalDefaultsKey)
            restartSchedule()
        }
    }

    var isBundledApp: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    var iconState: MenuBarIconState {
        if isChecking {
            return .checking
        }
        guard let snapshot else {
            return .upToDate
        }
        if snapshot.totalCount > 0 {
            return .updatesAvailable(snapshot.totalCount)
        }
        if !snapshot.errors.isEmpty {
            return .error
        }
        return .upToDate
    }

    var activeManagersWithUpdates: Set<PackageManagerKind> {
        Set(snapshot?.packages.map(\.manager) ?? [])
    }

    init(coordinator: UpdateCoordinator = UpdateCoordinator()) {
        self.coordinator = coordinator

        let storedInterval = UserDefaults.standard.integer(forKey: Self.intervalDefaultsKey)
        self.checkIntervalHours = Self.intervalChoices.contains(storedInterval) ? storedInterval : 4

        if Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil {
            self.launchAtLogin = SMAppService.mainApp.status == .enabled
        }

        startInitialAndPeriodicChecks()
    }

    func checkNow() async {
        guard !isChecking else { return }
        isChecking = true
        launchErrorMessage = nil

        async let topgradeCheck = Self.detectTopgrade()
        async let snapshotCheck = coordinator.checkAll()

        let (foundTopgrade, result) = await (topgradeCheck, snapshotCheck)
        hasTopgrade = foundTopgrade
        snapshot = result
        isChecking = false

        let newlyOutdated = deduplicator.newPackagesToNotify(
            from: result.packages,
            failedManagers: result.failedManagers
        )
        if !newlyOutdated.isEmpty {
            let totalCount = result.totalCount
            Task {
                await notificationService.notifyOutdatedPackages(
                    newlyOutdated,
                    totalOutdatedCount: totalCount
                )
            }
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        guard isBundledApp else { return }
        launchErrorMessage = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = enabled
        } catch {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
            launchErrorMessage = "Launch at Login update failed: \(error.localizedDescription)"
        }
    }

    func launchUpdate(_ target: UpgradeTarget) {
        launchErrorMessage = nil
        Task {
            do {
                try await TerminalLauncher.runInTerminal(target)
            } catch {
                launchErrorMessage = "Failed to open Terminal: \(error.localizedDescription)"
            }
        }
    }

    private static func detectTopgrade() async -> Bool {
        await Task.detached(priority: .utility) {
            ShellCommandRunner.findExecutable("topgrade", in: ShellCommandRunner.systemSearchPaths()) != nil
        }.value
    }

    private func startInitialAndPeriodicChecks() {
        scheduleTask?.cancel()
        let intervalHours = checkIntervalHours
        scheduleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            if Task.isCancelled { return }
            if let currentSelf = self {
                Task {
                    await currentSelf.notificationService.requestAuthorizationIfNeeded()
                }
                await currentSelf.checkNow()
            } else {
                return
            }

            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(intervalHours * 3600))
                if Task.isCancelled { break }
                guard let currentSelf = self else { break }
                await currentSelf.checkNow()
            }
        }
    }

    private func restartSchedule() {
        scheduleTask?.cancel()
        let intervalHours = checkIntervalHours
        scheduleTask = Task { [weak self] in
            if let currentSelf = self, currentSelf.snapshot == nil && !currentSelf.isChecking {
                await currentSelf.checkNow()
            }

            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(intervalHours * 3600))
                if Task.isCancelled { break }
                guard let currentSelf = self else { break }
                await currentSelf.checkNow()
            }
        }
    }
}
