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

struct ExportBackupSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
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
        NavigationStack {
            Form {
                if isSaved {
                    Label("Backup saved", systemImage: "checkmark.circle")
                    Text("Keep the backup password somewhere safe. Encipher can't recover it.")
                        .foregroundStyle(.secondary)
                } else {
                    Section {
                        SecureField("Master password", text: $masterPassword)
                    } footer: {
                        Text("Required because a backup contains every password in your vault.")
                    }
                    Section {
                        SecureField("Backup password", text: $backupPassword)
                        SecureField("Confirm backup password", text: $confirmation)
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
            .formStyle(.grouped)
            .navigationTitle("Export Encrypted Backup")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isSaved ? "Done" : "Cancel") { dismiss() }
                }
                if !isSaved {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Export…") { Task { await export() } }
                            .disabled(!canExport)
                    }
                }
            }
            .fileExporter(
                isPresented: $isExporting,
                document: document,
                contentType: BackupDocument.contentType,
                defaultFilename: "Encipher Backup \(Date.now.formatted(.iso8601.year().month().day()))"
            ) { result in
                switch result {
                case .success: isSaved = true
                case .failure(let failure): error = failure.localizedDescription
                }
                document = nil
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 400)
        #endif
    }

    private func export() async {
        isWorking = true
        error = nil
        do {
            document = BackupDocument(data: try await model.exportBackup(masterPassword: masterPassword, backupPassword: backupPassword))
            isExporting = true
        } catch {
            self.error = UserMessage.for(error)
        }
        isWorking = false
    }
}

struct RestoreBackupSheet: View {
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
        NavigationStack {
            Form {
                if let summary {
                    Label("Restored \(summary.imported) items", systemImage: "checkmark.circle")
                    if summary.duplicates > 0 {
                        Text("\(summary.duplicates) already in your vault were skipped.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section {
                        Button(fileName ?? "Choose Backup File…") { isPickingFile = true }
                    }
                    if data != nil {
                        Section {
                            SecureField("Backup password", text: $password)
                        } footer: {
                            Text("Items already in your vault are skipped; nothing is overwritten.")
                        }
                    }
                }
                if let error {
                    Text(error).foregroundStyle(.red)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Restore from Backup")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(summary == nil ? "Cancel" : "Done") { dismiss() }
                }
                if summary == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Restore") { Task { await restore() } }
                            .disabled(data == nil || password.isEmpty || isWorking)
                    }
                }
            }
            .fileImporter(isPresented: $isPickingFile, allowedContentTypes: [BackupDocument.contentType, .json]) { result in
                load(result)
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 320)
        #endif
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
