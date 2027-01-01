import EncipherModels
import EncipherUtilities
import SwiftUI

extension PasswordHealth.Finding {
    var title: LocalizedStringKey {
        switch self {
        case .breached: "Passwords found in a breach"
        case .reused: "Reused passwords"
        case .weak: "Weak passwords"
        case .old: "Old passwords"
        }
    }

    var warning: LocalizedStringKey {
        switch self {
        case .breached: "This password has appeared in a data breach. Change it now."
        case .reused: "This password is used for more than one login."
        case .weak: "This password is easy to guess."
        case .old: "This password hasn't changed for over a year."
        }
    }

    var symbol: String {
        switch self {
        case .breached: "exclamationmark.triangle"
        case .reused: "square.on.square"
        case .weak: "exclamationmark.shield"
        case .old: "clock"
        }
    }
}

/// The current vault's logins with a password to change, most urgent first.
struct PasswordHealthView: View {
    @Environment(AppModel.self) private var model
    let open: (VaultDestination) -> Void

    private func items(with finding: PasswordHealth.Finding) -> [VaultItem] {
        model.allItems.filter { model.health.findings[$0.id]?.contains(finding) == true }
    }

    var body: some View {
        List {
            if model.breachChecker.didFail {
                Label("Some passwords couldn't be checked against known breaches. Encipher will try again later.", systemImage: "wifi.slash")
                    .foregroundStyle(.secondary)
            }
            ForEach(PasswordHealth.Finding.allCases, id: \.self) { finding in
                let items = items(with: finding)
                if !items.isEmpty {
                    Section {
                        ForEach(items) { item in
                            Button { open(.item(item.id)) } label: {
                                PassRow(item: item).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        HStack {
                            Label(finding.title, systemImage: finding.symbol)
                            Spacer()
                            Text(items.count, format: .number)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.paper)
        .overlay {
            if !model.allItems.contains(where: { model.health.findings[$0.id] != nil }) {
                EmptyVaultMessage(
                    title: "No Problems Found", message: "None of this vault's passwords are weak, reused or old.", systemImage: "checkmark.shield"
                )
            }
        }
        .navigationTitle("Password Health")
    }
}

/// What is wrong with this login's password, with ways to fix or dismiss it.
struct PasswordWarnings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let item: VaultItem
    let edit: () -> Void

    private var findings: [PasswordHealth.Finding] {
        PasswordHealth.Finding.allCases.filter { model.health.findings[item.id]?.contains($0) == true }
    }

    private var website: URL? {
        item.primaryHost.flatMap { URL(string: "https://\($0)") }
    }

    var body: some View {
        if !findings.isEmpty {
            Tile {
                ForEach(findings, id: \.self) { finding in
                    HStack(spacing: 10) {
                        Label(finding.warning, systemImage: finding.symbol)
                            .foregroundStyle(.orange)
                        Spacer(minLength: 0)
                        Button("Ignore") { Task { _ = await model.ignoreWarning(finding, for: item.id) } }
                            .buttonStyle(.borderless)
                    }
                    .font(.callout)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    TileDivider()
                }
                Button {
                    if let website { openURL(website) }
                    edit()
                } label: {
                    Label("Change Password", systemImage: "key")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 16)
                .accessibilityHint(website == nil ? Text("Edits this login") : Text("Opens the website and edits this login"))
            }
        }
    }
}
