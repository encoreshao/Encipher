import EncipherModels
import EncipherUtilities
import EncipherVault
import SwiftUI
import UniformTypeIdentifiers

struct ImportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var isPickingFile = false
    @State private var fileURL: URL?
    @State private var preview: PasswordImport?
    @State private var summary: ImportSummary?
    @State private var error: String?
    @State private var isImporting = false
    @State private var isTrashed = false

    var body: some View {
        Form {
            if let summary {
                resultSection(summary)
            } else if let preview {
                previewSection(preview)
            } else {
                Section {
                    Button("Choose CSV File…") { isPickingFile = true }
                } footer: {
                    Text("Export a CSV file from Chrome, Edge, Safari or Apple Passwords, Firefox, Bitwarden or 1Password, then choose it here.")
                }
            }
            if let error {
                Text(error).foregroundStyle(.red)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Import Passwords")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if summary != nil {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .fileImporter(isPresented: $isPickingFile, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            load(result)
        }
    }

    private func previewSection(_ preview: PasswordImport) -> some View {
        let notes = preview.items.filter { $0.content == .secureNote }.count
        return Section {
            LabeledContent("Logins", value: "\(preview.items.count - notes)")
            if notes > 0 {
                LabeledContent("Secure notes", value: "\(notes)")
            }
            if !preview.skipped.isEmpty {
                LabeledContent("Rows that can't be read", value: "\(preview.skipped.count)")
            }
            Button {
                Task { await runImport(preview.items) }
            } label: {
                if isImporting {
                    ProgressView().controlSize(.small)
                } else {
                    Text("Import \(preview.items.count) Items")
                }
            }
            .disabled(isImporting || preview.items.isEmpty)
        } header: {
            Text("From \(preview.source.displayName)")
        } footer: {
            Text("Items already in your vault are skipped.")
        }
    }

    @ViewBuilder
    private func resultSection(_ summary: ImportSummary) -> some View {
        Section {
            Label("Imported \(summary.imported) items", systemImage: "checkmark.circle")
            if summary.duplicates > 0 {
                Text("\(summary.duplicates) already in your vault were skipped.")
                    .foregroundStyle(.secondary)
            }
        }
        Section {
            Button(isTrashed ? LocalizedStringKey("Moved to Trash") : LocalizedStringKey("Move CSV File to Trash"), action: trashFile)
                .disabled(isTrashed || fileURL == nil)
        } footer: {
            Text("The exported file contains your passwords in plain text. Delete it now, and empty the Trash.")
        }
    }

    private func load(_ result: Result<URL, any Error>) {
        error = nil
        do {
            let url = try result.get()
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
            if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > PasswordImporter.maximumFileSize {
                throw PasswordImportError.tooLarge
            }
            preview = try PasswordImporter.importCSV(Data(contentsOf: url))
            fileURL = url
        } catch let failure as PasswordImportError {
            error = switch failure {
            case .tooLarge: String(localized: "That file is too large to be a password export.")
            case .notText: String(localized: "That file isn't a text CSV file.")
            case .empty: String(localized: "That file is empty.")
            case .unrecognizedColumns: String(localized: "Encipher couldn't find password or note columns in that file.")
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func runImport(_ items: [VaultItem]) async {
        isImporting = true
        do {
            summary = try await model.importItems(items)
        } catch {
            self.error = UserMessage.for(error)
        }
        isImporting = false
    }

    private func trashFile() {
        guard let fileURL else { return }
        let hasAccess = fileURL.startAccessingSecurityScopedResource()
        defer { if hasAccess { fileURL.stopAccessingSecurityScopedResource() } }
        do {
            try FileManager.default.trashItem(at: fileURL, resultingItemURL: nil)
            isTrashed = true
        } catch {
            self.error = String(localized: "Couldn't move the file to the Trash. Please delete it yourself.")
        }
    }
}

private extension PasswordImport.Source {
    var displayName: String {
        switch self {
        case .chrome: String(localized: "Chrome or Edge")
        default: rawValue
        }
    }
}
