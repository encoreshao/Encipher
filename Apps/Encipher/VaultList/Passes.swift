import EncipherModels
import EncipherUtilities
import SwiftUI

/// What one tap can copy from an item, in the order the buttons appear.
enum CopyField: CaseIterable {
    case username, password, code

    var title: String {
        switch self {
        case .username: String(localized: "User name")
        case .password: String(localized: "Password")
        case .code: String(localized: "Code")
        }
    }

    var accessibilityTitle: String {
        switch self {
        case .username: String(localized: "Copy User name")
        case .password: String(localized: "Copy Password")
        case .code: String(localized: "Copy Code")
        }
    }

    func copiedNotice(for item: VaultItem) -> String {
        switch self {
        case .username: String(localized: "\(item.title) user name copied")
        case .password: String(localized: "\(item.title) password copied")
        case .code: String(localized: "\(item.title) code copied")
        }
    }

    var symbol: String {
        switch self {
        case .username: "person"
        case .password: "key"
        case .code: "clock"
        }
    }

    func value(in item: VaultItem, at date: Date = .now) -> String? {
        switch self {
        case .username: item.username
        case .password: item.password
        case .code: item.totp.flatMap { try? TOTP.code(for: $0, at: date) }
        }
    }

    static func available(in item: VaultItem) -> [CopyField] {
        allCases.filter { $0.value(in: item) != nil }
    }
}

extension VaultItem {
    var totp: TOTPConfig? {
        if case .login(let login) = content { login.totp } else { nil }
    }
}

extension AppModel {
    func copy(_ field: CopyField, from item: VaultItem) {
        guard let value = field.value(in: item) else { return }
        copy(value, notice: field.copiedNotice(for: item), from: item.id)
    }
}

/// The live one-time code with its seconds left; refreshes every second.
struct LiveCode: View {
    let config: TOTPConfig
    var size: CGFloat = 28

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let code = (try? TOTP.code(for: config, at: context.date)) ?? "------"
            let remaining = TOTP.secondsRemaining(for: config, at: context.date)
            VStack(alignment: .leading, spacing: 2) {
                Text("Code · \(remaining)s")
                    .font(.caption2.weight(.semibold))
                    .textCase(.uppercase)
                    .opacity(0.65)
                Text(TOTPRow.grouped(code))
                    .font(.system(size: size, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .accessibilityIdentifier("totp.code")
            }
        }
    }
}

/// The front pass of the stack: everything needed to sign in, without opening the item.
struct PassCard: View {
    @Environment(AppModel.self) private var model
    let item: VaultItem
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PassHeader(item: item)
            Spacer(minLength: 0)
            if let totp = item.totp {
                LiveCode(config: totp)
            }
            let fields = CopyField.available(in: item)
            if !fields.isEmpty {
                HStack(spacing: 8) {
                    ForEach(fields, id: \.self) { field in
                        PassCopyButton(item: item, field: field, isPrimary: field == .password)
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .padding(16)
        .frame(height: 214)
        .frame(maxWidth: .infinity)
        .background(CardBackground(tint: item.tint))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.2), radius: 12, y: -2)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onTapGesture(perform: open)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Open", open)
    }
}

/// A pass further back in the stack: only its top strip shows.
struct PassPeek: View {
    let item: VaultItem

    var body: some View {
        PassHeader(item: item)
            .foregroundStyle(.white)
            .padding(16)
            .frame(height: 180, alignment: .top)
            .frame(maxWidth: .infinity)
            .background(CardBackground(tint: item.tint))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 6, y: -2)
    }
}

struct PassHeader: View {
    let item: VaultItem

    var body: some View {
        HStack(spacing: 10) {
            ItemIcon(item: item, size: 30)
            Text(item.title)
                .font(.headline)
                .lineLimit(1)
            Spacer(minLength: 8)
            if let subtitle = item.subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .opacity(0.8)
                    .lineLimit(1)
            }
        }
    }
}

/// Recently used items stacked like passes in Wallet. Tapping a pass behind brings it to the
/// front; tapping the front pass opens it.
struct PassStack: View {
    let items: [VaultItem]
    let open: (VaultItem) -> Void
    @State private var frontID: VaultItem.ID?

    private var ordered: [VaultItem] {
        guard let frontID, let front = items.first(where: { $0.id == frontID }) else { return items.reversed() }
        return items.filter { $0.id != frontID }.reversed() + [front]
    }

    var body: some View {
        let ordered = ordered
        VStack(spacing: -124) {
            ForEach(ordered) { item in
                if item.id == ordered.last?.id {
                    PassCard(item: item) { open(item) }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    PassPeek(item: item)
                        .onTapGesture {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { frontID = item.id }
                        }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityLabel("Show \(item.title)")
                }
            }
        }
        .onChange(of: items.map(\.id)) { _, ids in
            if let frontID, !ids.contains(frontID) { self.frontID = nil }
        }
    }
}

/// A search result: a short pass with one-tap copy buttons under it.
struct ResultPass: View {
    let item: VaultItem
    let query: String
    let open: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                ItemIcon(item: item, size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(highlighted(item.title))
                        .font(.headline)
                    Text([item.username, item.primaryHost].compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote)
                        .opacity(0.8)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if let totp = item.totp {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(TOTPRow.grouped((try? TOTP.code(for: totp, at: context.date)) ?? ""))
                            .font(.system(.body, design: .monospaced).weight(.semibold))
                            .monospacedDigit()
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(14)
            .background(CardBackground(tint: item.tint))
            .contentShape(Rectangle())
            .onTapGesture(perform: open)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: "Open", open)

            let fields = CopyField.available(in: item)
            if !fields.isEmpty {
                HStack(spacing: 8) {
                    ForEach(fields, id: \.self) { field in
                        PlainCopyButton(item: item, field: field, isPrimary: field == .password)
                    }
                }
                .padding(10)
            }
        }
        .background(.background, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.08), radius: 10, y: 4)
    }

    private func highlighted(_ title: String) -> AttributedString {
        var text = AttributedString(title)
        if !query.isEmpty, let range = text.range(of: query, options: .caseInsensitive) {
            text[range].backgroundColor = Color(red: 1, green: 0.84, blue: 0.04)
            text[range].foregroundColor = .black
        }
        return text
    }
}

/// A row in a plain list: a small pass in the item's colour with its icon, then the title.
struct PassRow: View {
    let item: VaultItem

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(item.tint)
                .frame(width: 46, height: 32)
                .overlay(alignment: .leading) {
                    ItemIcon(item: item, size: 22).padding(.leading, 5)
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                if let subtitle = item.subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if item.isFavorite {
                Image(systemName: "star.fill")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .accessibilityLabel("Favorite")
            }
        }
        .padding(.vertical, 3)
    }
}

/// Copy button on a coloured pass.
struct PassCopyButton: View {
    @Environment(AppModel.self) private var model
    let item: VaultItem
    let field: CopyField
    var isPrimary = false

    var body: some View {
        Button {
            model.copy(field, from: item)
        } label: {
            Text(field.title)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .foregroundStyle(isPrimary ? Color.black : .white)
                .background(isPrimary ? Color.white : Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(field.accessibilityTitle)
    }
}

/// Copy button on a light background (search results).
struct PlainCopyButton: View {
    @Environment(AppModel.self) private var model
    let item: VaultItem
    let field: CopyField
    var isPrimary = false

    var body: some View {
        Button {
            model.copy(field, from: item)
        } label: {
            Text(field.title)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .foregroundStyle(isPrimary ? Color.white : .primary)
                .background(isPrimary ? Color.accentColor : Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(field.accessibilityTitle)
    }
}

/// Large copy button on the item page, with its keyboard shortcut.
struct LargeCopyButton: View {
    @Environment(AppModel.self) private var model
    let item: VaultItem
    let field: CopyField

    private var shortcut: KeyboardShortcut {
        switch field {
        case .password: KeyboardShortcut("c", modifiers: [.command, .shift])
        case .username: KeyboardShortcut("c", modifiers: [.command, .option])
        case .code: KeyboardShortcut("c", modifiers: [.command, .control])
        }
    }

    var body: some View {
        let isPrimary = field == .password
        Button {
            model.copy(field, from: item)
        } label: {
            VStack(spacing: 6) {
                Image(systemName: field.symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(isPrimary ? Color.white : Color.accentColor)
                Text(field.title)
                    .font(.footnote.weight(.semibold))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 68)
            .foregroundStyle(isPrimary ? Color.white : .primary)
            .background(isPrimary ? Color.accentColor : Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .keyboardShortcut(shortcut)
        .help(field.accessibilityTitle)
        .accessibilityLabel(field.accessibilityTitle)
    }
}

/// Confirms a copy for a moment, and that the clipboard will clear itself.
struct CopyToast: View {
    let message: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Text(message)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text("Clears in 30s")
                .font(.footnote)
                .opacity(0.65)
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .frame(maxWidth: 460)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}
