import Foundation

public enum PackageManagerKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case homebrewFormula
    case homebrewCask
    case npmGlobal
    case pnpmGlobal
    case macOS
    case mas

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .homebrewFormula: return "Homebrew Formulae"
        case .homebrewCask: return "Homebrew Casks"
        case .npmGlobal: return "npm (Global)"
        case .pnpmGlobal: return "pnpm (Global)"
        case .macOS: return "macOS System"
        case .mas: return "Mac App Store"
        }
    }

    public var sortOrder: Int {
        switch self {
        case .homebrewFormula: return 0
        case .homebrewCask: return 1
        case .npmGlobal: return 2
        case .pnpmGlobal: return 3
        case .macOS: return 4
        case .mas: return 5
        }
    }
}

public struct OutdatedPackage: Identifiable, Hashable, Codable, Sendable {
    public let manager: PackageManagerKind
    public let name: String
    public let currentVersion: String
    public let latestVersion: String

    public var id: String {
        "\(manager.rawValue):\(name)"
    }

    public init(
        manager: PackageManagerKind,
        name: String,
        currentVersion: String,
        latestVersion: String
    ) {
        self.manager = manager
        self.name = name
        self.currentVersion = currentVersion
        self.latestVersion = latestVersion
    }
}

public enum CheckerStatus: Sendable, Equatable {
    case ok([OutdatedPackage])
    case unavailable
    case failed(String)
}

public struct CheckerReport: Sendable, Equatable {
    public let managerLabel: String
    public let managers: Set<PackageManagerKind>
    public let status: CheckerStatus

    public init(
        managerLabel: String,
        managers: Set<PackageManagerKind> = [],
        status: CheckerStatus
    ) {
        self.managerLabel = managerLabel
        self.managers = managers
        self.status = status
    }
}

public struct UpdateSnapshot: Sendable, Equatable {
    public let checkedAt: Date
    public let packages: [OutdatedPackage]
    public let reports: [CheckerReport]

    public var totalCount: Int {
        packages.count
    }

    public var errors: [(manager: String, message: String)] {
        reports.compactMap { report in
            if case let .failed(message) = report.status {
                return (report.managerLabel, message)
            }
            return nil
        }
    }

    public var failedManagers: Set<PackageManagerKind> {
        var result: Set<PackageManagerKind> = []
        for report in reports {
            if case .failed = report.status {
                result.formUnion(report.managers)
            }
        }
        return result
    }

    public var groupedByManager: [(manager: PackageManagerKind, items: [OutdatedPackage])] {
        let grouped = Dictionary(grouping: packages, by: \.manager)
        return grouped
            .map { (manager: $0.key, items: $0.value.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }) }
            .sorted { $0.manager.sortOrder < $1.manager.sortOrder }
    }

    public init(checkedAt: Date = Date(), reports: [CheckerReport]) {
        self.checkedAt = checkedAt
        self.reports = reports
        self.packages = reports.flatMap { report in
            if case let .ok(items) = report.status {
                return items
            }
            return [OutdatedPackage]()
        }
    }

    public static func == (lhs: UpdateSnapshot, rhs: UpdateSnapshot) -> Bool {
        lhs.checkedAt == rhs.checkedAt && lhs.packages == rhs.packages && lhs.reports == rhs.reports
    }
}
