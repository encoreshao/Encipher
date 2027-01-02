import EncipherVault
import SwiftUI
import UniformTypeIdentifiers

struct BackupDocument: FileDocument {
    static let contentType = UTType(exportedAs: "com.ekohe.encipher.backup", conformingTo: .json)
    static let readableContentTypes = [contentType]

    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// nil means every vault.
private struct VaultScopePicker: View {
    @Environment(AppModel.self) private var model
    @Binding var vaultID: UUID?

    var body: some View {
        if model.vaults.count > 1 {
            Section {
                Picker("Vaults", selection: $vaultID) {
                    Text("All Vaults").tag(UUID?.none)
                    ForEach(model.vaults) { vault in
                        Text(verbatim: vault.name).tag(Optional(vault.id))
                    }
                }
                .accessibilityIdentifier("export.vault")
            }
        }
    }
}

struct ExportBackupView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var vaultID: UUID?
    @State private var masterPassword = ""
    @State private var backupPassword = ""
    @State private var confirmation = ""
    @State private var document: BackupDocument?
    @State private var isExporting = false
    @State private var isWorking = false
    @State private var isSaved = false
    @State private var error: String?

    private var canExport: Bool {
        !masterPassword.isEmpty && backupPassword.count >= VaultSession.minimumPasswordLength
            && backupPassword == confirmation && !isWorking
    }

    var body: some View {
        Form {
            if isSaved {
                Label("Backup saved", systemImage: "checkmark.circle")
                Text("Keep the backup password somewhere safe. Encipher can't recover it.")
                    .foregroundStyle(.secondary)
            } else {
                VaultScopePicker(vaultID: $vaultID)
                Section {
                    PasswordField("Master password", text: $masterPassword)
                } footer: {
                    Text("Required because a backup contains every password in your vault.")
                }
                Section {
                    PasswordField("Backup password", text: $backupPassword)
                    PasswordField("Confirm backup password", text: $confirmation)
                } footer: {
                    Text("At least \(VaultSession.minimumPasswordLength) characters. You'll need it to restore; it's separate from your master password.")
                }
                if model.undecryptableCount > 0 {
                    Text("\(model.undecryptableCount) item(s) can't be decrypted on this device and won't be included.")
                        .foregroundStyle(.orange)
                }
            }
            if let error {
                Text(error).foregroundStyle(.red)
            }
        }
        .paperForm()
        .navigationTitle("Export Encrypted Backup")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .settingsAction {
            if isSaved {
                Button("Done") { dismiss() }
            } else {
                Button("Export…") { Task { await export() } }
                    .disabled(!canExport)
            }
        }
        .fileExporter(
            isPresented: $isExporting,
            document: document,
            contentType: BackupDocument.contentType,
            defaultFilename: String(localized: "Encipher Backup \(Date.now.formatted(.iso8601.year().month().day()))")
        ) { result in
            switch result {
            case .success: isSaved = true
            case .failure(let failure): error = failure.localizedDescription
            }
            document = nil
        }
    }

    private func export() async {
        isWorking = true
        error = nil
        do {
            document = BackupDocument(data: try await model.exportBackup(masterPassword: masterPassword, backupPassword: backupPassword, vaultID: vaultID))
            isExporting = true
        } catch {
            self.error = UserMessage.for(error)
        }
        isWorking = false
    }
}

struct RestoreBackupView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var isPickingFile = false
    @State private var fileName: String?
    @State private var data: Data?
    @State private var password = ""
    @State private var summary: ImportSummary?
    @State private var isWorking = false
    @State private var error: String?

    var body: some View {
        Form {
            if let summary {
                Label("Restored \(summary.imported) items", systemImage: "checkmark.circle")
                if summary.duplicates > 0 {
                    Text("\(summary.duplicates) already in your vault were skipped.")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    Button { isPickingFile = true } label: {
                        fileName.map { Text($0) } ?? Text("Choose Backup File…")
                    }
                }
                if data != nil {
                    Section {
                        PasswordField("Backup password", text: $password)
                    } footer: {
                        Text("Items already in your vault are skipped; nothing is overwritten.") + Text(" ") + Text("A backup of all vaults brings each vault back with its items and folders. A backup of one vault goes into the vault that is open now.")
                    }
                }
            }
            if let error {
                Text(error).foregroundStyle(.red)
            }
        }
        .paperForm()
        .navigationTitle("Restore from Backup")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .settingsAction {
            if summary == nil {
                Button("Restore") { Task { await restore() } }
                    .disabled(data == nil || password.isEmpty || isWorking)
            } else {
                Button("Done") { dismiss() }
            }
        }
        .fileImporter(isPresented: $isPickingFile, allowedContentTypes: [BackupDocument.contentType, .json]) { result in
            load(result)
        }
    }

    private func load(_ result: Result<URL, any Error>) {
        error = nil
        do {
            let url = try result.get()
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
            if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > VaultBackup.maximumFileSize {
                throw VaultBackupError.tooLarge
            }
            data = try Data(contentsOf: url)
            fileName = url.lastPathComponent
        } catch {
            self.error = UserMessage.for(error)
        }
    }

    private func restore() async {
        guard let data else { return }
        isWorking = true
        error = nil
        do {
            summary = try await model.restoreBackup(data, password: password)
        } catch {
            self.error = UserMessage.for(error)
        }
        isWorking = false
    }
}

struct CSVDocument: FileDocument {
    static let readableContentTypes = [UTType.commaSeparatedText]

    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct ExportCSVView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var vaultID: UUID?
    @State private var masterPassword = ""
    @State private var document: CSVDocument?
    @State private var isExporting = false
    @State private var isWorking = false
    @State private var isSaved = false
    @State private var error: String?

    var body: some View {
        Form {
            if isSaved {
                Label("File saved", systemImage: "checkmark.circle")
                Text("Delete the file as soon as you have imported it elsewhere.")
                    .foregroundStyle(.secondary)
            } else {
                VaultScopePicker(vaultID: $vaultID)
                Section {
                    PasswordField("Master password", text: $masterPassword)
                } footer: {
                    Text("Required because the file will contain your passwords.")
                }
                Section {
                    Label("Anyone who gets this file can read every login and note in it.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                    Text("Logins and secure notes only. Cards, identities and passkeys aren't included; use an encrypted backup for those.")
                        .foregroundStyle(.secondary)
                }
            }
            if let error {
                Text(error).foregroundStyle(.red)
            }
        }
        .paperForm()
        .navigationTitle("Export Unencrypted CSV")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .settingsAction {
            if isSaved {
                Button("Done") { dismiss() }
            } else {
                Button("Export…") { Task { await export() } }
                    .disabled(masterPassword.isEmpty || isWorking)
            }
        }
        .fileExporter(
            isPresented: $isExporting,
            document: document,
            contentType: .commaSeparatedText,
            defaultFilename: String(localized: "Encipher Export \(Date.now.formatted(.iso8601.year().month().day()))")
        ) { result in
            switch result {
            case .success: isSaved = true
            case .failure(let failure): error = failure.localizedDescription
            }
            document = nil
        }
    }

    private func export() async {
        isWorking = true
        error = nil
        do {
            document = CSVDocument(data: try await model.exportCSV(masterPassword: masterPassword, vaultID: vaultID))
            isExporting = true
        } catch {
            self.error = UserMessage.for(error)
        }
        isWorking = false
    }
}
