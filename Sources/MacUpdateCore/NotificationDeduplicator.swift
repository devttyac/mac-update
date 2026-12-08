import Foundation

public struct NotificationDeduplicator: Sendable {
    public private(set) var lastNotifiedFingerprints: Set<String>

    public init(lastNotifiedFingerprints: Set<String> = []) {
        self.lastNotifiedFingerprints = lastNotifiedFingerprints
    }

    public mutating func newPackagesToNotify(
        from current: [OutdatedPackage],
        failedManagers: Set<PackageManagerKind> = []
    ) -> [OutdatedPackage] {
        // Preserve previously notified fingerprints for any manager whose checker failed transiently.
        let preservedFromFailed = lastNotifiedFingerprints.filter { fingerprint in
            guard let prefix = fingerprint.split(separator: "|", maxSplits: 1).first,
                  let kind = PackageManagerKind(rawValue: String(prefix)) else {
                return false
            }
            return failedManagers.contains(kind)
        }

        let currentFingerprints = Set(current.map(Self.fingerprint(for:)))
        let newlyOutdated = current.filter { !lastNotifiedFingerprints.contains(Self.fingerprint(for: $0)) }
        lastNotifiedFingerprints = currentFingerprints.union(preservedFromFailed)
        return newlyOutdated
    }

    public static func fingerprint(for package: OutdatedPackage) -> String {
        "\(package.manager.rawValue)|\(package.name)|\(package.latestVersion)"
    }
}
