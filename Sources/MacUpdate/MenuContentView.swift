import MacUpdateCore
import SwiftUI

private enum UpgradeButtonGroup: Hashable, Identifiable {
    case homebrew
    case npm
    case pnpm
    case macOS
    case mas

    var id: Self { self }

    var label: String {
        switch self {
        case .homebrew: return "Homebrew"
        case .npm: return "npm"
        case .pnpm: return "pnpm"
        case .macOS: return "macOS"
        case .mas: return "App Store"
        }
    }

    var target: UpgradeTarget {
        switch self {
        case .homebrew: return .homebrew
        case .npm: return .manager(.npmGlobal)
        case .pnpm: return .manager(.pnpmGlobal)
        case .macOS: return .manager(.macOS)
        case .mas: return .manager(.mas)
        }
    }

    static func groups(from active: Set<PackageManagerKind>) -> [UpgradeButtonGroup] {
        var result: [UpgradeButtonGroup] = []
        if active.contains(.homebrewFormula) || active.contains(.homebrewCask) {
            result.append(.homebrew)
        }
        if active.contains(.npmGlobal) {
            result.append(.npm)
        }
        if active.contains(.pnpmGlobal) {
            result.append(.pnpm)
        }
        if active.contains(.macOS) {
            result.append(.macOS)
        }
        if active.contains(.mas) {
            result.append(.mas)
        }
        return result
    }
}

struct MenuContentView: View {
    @Bindable var viewModel: UpdateViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection

            if let launchError = viewModel.launchErrorMessage {
                errorBanner(title: "Error", message: launchError)
            }

            if let errors = viewModel.snapshot?.errors, !errors.isEmpty {
                ForEach(errors, id: \.manager) { item in
                    errorBanner(title: item.manager, message: item.message)
                }
            }

            Divider()

            packageListSection

            Divider()

            actionsSection

            Divider()

            footerControls
        }
        .padding(14)
        .frame(width: 350)
    }

    private var headerSection: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(statusHeadline)
                    .font(.headline)

                if let checkedAt = viewModel.snapshot?.checkedAt {
                    Text("Last checked \(checkedAt.formatted(date: .omitted, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Not checked yet")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Button {
                Task {
                    await viewModel.checkNow()
                }
            } label: {
                if viewModel.isChecking {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Label("Check Now", systemImage: "arrow.clockwise")
                        .labelStyle(.iconOnly)
                }
            }
            .buttonStyle(.bordered)
            .disabled(viewModel.isChecking)
            .help("Check for outdated packages now")
        }
    }

    @ViewBuilder
    private var packageListSection: some View {
        if let snapshot = viewModel.snapshot {
            if snapshot.packages.isEmpty {
                if !snapshot.errors.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.yellow)
                        Text("Some package managers failed to check.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                        Text("Your system and packages are up to date.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                }
            } else if snapshot.packages.count <= 8 {
                groupedPackagesList(snapshot)
            } else {
                ScrollView {
                    groupedPackagesList(snapshot)
                }
                .frame(height: 230)
            }
        } else if viewModel.isChecking {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Checking installed package managers...")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 8)
        } else {
            Text("Click Check Now to scan for outdated packages.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private func groupedPackagesList(_ snapshot: UpdateSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(snapshot.groupedByManager, id: \.manager) { group in
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(group.manager.displayName) (\(group.items.count))")
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(.secondary)

                    ForEach(group.items) { pkg in
                        HStack(alignment: .firstTextBaseline) {
                            Text(pkg.name)
                                .font(.callout)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text("\(pkg.currentVersion) → \(pkg.latestVersion)")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .padding(.vertical, 1)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var actionsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            let active = viewModel.activeManagersWithUpdates
            let hasUpdates = !active.isEmpty
            let upgradeGroups = UpgradeButtonGroup.groups(from: active)

            Button {
                viewModel.launchUpdate(.all(
                    hasTopgrade: viewModel.hasTopgrade,
                    activeManagers: active
                ))
            } label: {
                HStack {
                    Image(systemName: "terminal")
                    Text(viewModel.hasTopgrade ? "Update All in Terminal (topgrade)" : "Update All in Terminal")
                    Spacer()
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(!hasUpdates && !viewModel.hasTopgrade)

            if upgradeGroups.count > 1 {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 84), spacing: 6)],
                    alignment: .leading,
                    spacing: 6
                ) {
                    ForEach(upgradeGroups) { group in
                        Button(group.label) {
                            viewModel.launchUpdate(group.target)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    private var footerControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Check interval")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("Check interval", selection: $viewModel.checkIntervalHours) {
                    ForEach(UpdateViewModel.intervalChoices, id: \.self) { hours in
                        Text("\(hours)h").tag(hours)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 170)
            }

            HStack {
                Toggle("Launch at Login", isOn: Binding(
                    get: { viewModel.launchAtLogin },
                    set: { viewModel.setLaunchAtLogin($0) }
                ))
                .toggleStyle(.checkbox)
                .font(.caption)
                .disabled(!viewModel.isBundledApp)

                Spacer()

                Button("Quit") {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private var statusHeadline: String {
        if viewModel.isChecking {
            return "Checking for Updates..."
        }
        guard let snapshot = viewModel.snapshot else {
            return "MacUpdate"
        }
        if snapshot.totalCount == 0 {
            return snapshot.errors.isEmpty ? "All Up to Date" : "Update Check Failed"
        }
        return snapshot.totalCount == 1
            ? "1 Update Available"
            : "\(snapshot.totalCount) Updates Available"
    }

    private func errorBanner(title: String, message: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
                .font(.caption)
            Text("\(title): \(message)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
        .help(message)
    }
}
