import EncipherModels
import EncipherVault
import SwiftUI

struct RecentlyDeletedView: View {
    @Environment(AppModel.self) private var model
    @State private var isConfirmingEmpty = false
    @State private var error: String?

    var body: some View {
        List {
            if let error {
                Text(error).foregroundStyle(.red)
            }
            ForEach(model.trashedItems) { item in
                VStack(alignment: .leading, spacing: 4) {
                    PassRow(item: item)
                    if let trashedAt = item.trashedAt {
                        Text("Removed for good on \(trashedAt.addingTimeInterval(VaultSession.trashRetention).formatted(date: .abbreviated, time: .omitted))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .contextMenu { actions(for: item) }
                .swipeActions { actions(for: item) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.paper)
        .overlay {
            if model.trashedItems.isEmpty {
                EmptyVaultMessage(title: "Nothing Deleted", message: "Deleted items stay here for 30 days.", systemImage: "trash")
            }
        }
        .navigationTitle("Recently Deleted")
        #if os(iOS)
        .toolbar {
            ToolbarItem { deleteAllButton }
        }
        #else
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                Text("Recently Deleted").font(.headline)
                Spacer()
                deleteAllButton
                    .buttonStyle(.bordered)
                    .tint(.red)
            }
            .controlSize(.large)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(Theme.paper)
            .overlay(alignment: .bottom) { DashedDivider() }
        }
        #endif
        .confirmationDialog("Delete all items in Recently Deleted?", isPresented: $isConfirmingEmpty) {
            Button("Delete All", role: .destructive) {
                Task { error = await model.emptyTrash() }
            }
        } message: {
            Text("They will be removed from all your devices. This can't be undone.")
        }
    }

    private var deleteAllButton: some View {
        Button("Delete All", role: .destructive) { isConfirmingEmpty = true }
            .disabled(model.trashedItems.isEmpty)
    }

    @ViewBuilder
    private func actions(for item: VaultItem) -> some View {
        Button("Restore", systemImage: "arrow.uturn.backward") {
            Task { error = await model.restore(id: item.id) }
        }
        Button("Delete Now", systemImage: "trash", role: .destructive) {
            Task { error = await model.deletePermanently(id: item.id) }
        }
    }
}
