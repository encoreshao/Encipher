#if os(iOS)
import EncipherVault
import SwiftUI

/// The iPhone counterpart of the Mac's vault rail: every vault, plus New Vault, Settings and Lock.
struct VaultDrawer: View {
    @Environment(AppModel.self) private var model
    let open: (VaultDestination) -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                BrandMark()
                    .frame(width: 30, height: 30)
                Text("Vaults")
                    .font(.title3.bold())
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 18)

            ScrollView {
                VStack(spacing: 6) {
                    ForEach(model.vaults) { vault in
                        row(for: vault)
                            .contextMenu { VaultMoveButtons(vaultID: vault.id) }
                    }
                    Button {
                        close()
                        open(.vault(nil))
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "plus")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 38, height: 38)
                                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            Text("New Vault…")
                                .font(.subheadline)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 8)
            }

            Divider()
            HStack(spacing: 10) {
                footerButton("Settings", systemImage: "gearshape") {
                    close()
                    open(.settings)
                }
                footerButton("Lock", systemImage: "lock") {
                    close()
                    Task { await model.lock() }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(.secondarySystemGroupedBackground))
    }

    private func row(for vault: VaultSession.VaultSummary) -> some View {
        let isCurrent = vault.id == model.currentVault?.id
        return Button {
            close()
            if !isCurrent { Task { await model.switchVault(to: vault.id) } }
        } label: {
            HStack(spacing: 10) {
                VaultBadge(vault, size: 38)
                VStack(alignment: .leading, spacing: 3) {
                    Text(vault.name)
                        .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                        .lineLimit(1)
                    (vault.isMain ? Text("\(vault.itemCount) items · Main vault") : Text("\(vault.itemCount) items · Own encryption key"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(
                isCurrent ? Color.accentColor.opacity(0.14) : .clear,
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private func footerButton(_ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .medium))
                .frame(width: 44, height: 44)
                .background(.quaternary.opacity(0.6), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// Lets a swipe to the right pull the drawer out from behind `content`, which slides aside with it.
struct VaultDrawerContainer<Drawer: View, Content: View>: View {
    @Binding var isOpen: Bool
    let isEnabled: Bool
    let drawer: Drawer
    let content: Content

    @State private var dragProgress: CGFloat?
    @State private var isHorizontalDrag: Bool?

    init(isOpen: Binding<Bool>, isEnabled: Bool, @ViewBuilder drawer: () -> Drawer, @ViewBuilder content: () -> Content) {
        _isOpen = isOpen
        self.isEnabled = isEnabled
        self.drawer = drawer()
        self.content = content()
    }

    var body: some View {
        GeometryReader { proxy in
            let width = max(210, proxy.size.width * 0.52)
            let progress = dragProgress ?? (isOpen ? 1 : 0)

            ZStack(alignment: .leading) {
                if progress > 0 {
                    drawer
                        .frame(width: width)
                        .offset(x: (progress - 1) * width * 0.35)
                        .opacity(0.4 + 0.6 * progress)
                }

                content
                    // The mask ignores the safe area so the list's background still runs under the status bar.
                    .mask {
                        RoundedRectangle(cornerRadius: 28 * min(1, progress * 4), style: .continuous)
                            .ignoresSafeArea()
                    }
                    .shadow(color: .black.opacity(0.18 * progress), radius: 20, x: -4)
                    .overlay {
                        if progress > 0 {
                            Color.black.opacity(0.12 * progress)
                                .ignoresSafeArea()
                                .contentShape(Rectangle())
                                .onTapGesture { isOpen = false }
                                .accessibilityLabel("Close")
                                .accessibilityAddTraits(.isButton)
                        }
                    }
                    .scaleEffect(1 - 0.06 * progress, anchor: .leading)
                    .offset(x: progress * width)
                    .accessibilityHidden(isOpen)
            }
            .simultaneousGesture(dragGesture(width: width), including: isEnabled ? .all : .subviews)
            .animation(.spring(response: 0.35, dampingFraction: 0.86), value: isOpen)
            .sensoryFeedback(.impact(weight: .light), trigger: isOpen)
        }
        .background(Color(.secondarySystemGroupedBackground).ignoresSafeArea())
    }

    private func dragGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                if isHorizontalDrag == nil {
                    let dx = value.translation.width, dy = value.translation.height
                    // Only a mostly sideways drag counts; opening also needs it to head right.
                    isHorizontalDrag = abs(dx) > abs(dy) * 1.4 && (isOpen || dx > 0)
                }
                guard isHorizontalDrag == true else { return }
                let base: CGFloat = isOpen ? 1 : 0
                dragProgress = min(1, max(0, base + value.translation.width / width))
            }
            .onEnded { value in
                defer {
                    isHorizontalDrag = nil
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { dragProgress = nil }
                }
                guard isHorizontalDrag == true else { return }
                let base: CGFloat = isOpen ? 1 : 0
                isOpen = base + value.predictedEndTranslation.width / width > 0.5
            }
    }
}
#endif
