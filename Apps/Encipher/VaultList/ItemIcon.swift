import EncipherModels
import SwiftUI

/// The website's own icon on a white tile when there is one, otherwise a tile in the item's
/// colour with the site's initial or the item type's symbol.
struct ItemIcon: View {
    @Environment(AppModel.self) private var model
    let item: VaultItem
    var size: CGFloat = 32

    /// Apple system colours, darkened where needed so white text on them stays readable.
    static let palette: [Color] = [
        Color(red: 0.00, green: 0.44, blue: 0.89),
        Color(red: 0.35, green: 0.34, blue: 0.84),
        Color(red: 0.65, green: 0.28, blue: 0.84),
        Color(red: 0.88, green: 0.14, blue: 0.37),
        Color(red: 0.85, green: 0.19, blue: 0.15),
        Color(red: 0.84, green: 0.42, blue: 0.00),
        Color(red: 0.10, green: 0.56, blue: 0.65),
        Color(red: 0.14, green: 0.54, blue: 0.24),
        Color(red: 0.11, green: 0.11, blue: 0.12),
    ]

    var body: some View {
        Group {
            if let favicon = model.websiteIcons.image(for: item.primaryHost) {
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .fill(.white)
                    .overlay {
                        favicon
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .padding(size * 0.14)
                    }
                    .overlay(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).strokeBorder(.black.opacity(0.08)))
            } else {
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .fill(color)
                    .overlay {
                        if let initial {
                            Text(initial)
                                .font(.system(size: size * 0.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white)
                        } else {
                            Image(systemName: item.kind.symbol)
                                .font(.system(size: size * 0.45, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                    }
            }
        }
        .frame(width: size, height: size)
        .task(id: item.primaryHost) { await model.websiteIcons.load(item.primaryHost) }
        .accessibilityHidden(true)
    }

    private var initial: String? { item.initial }

    private var color: Color { item.tint }
}

enum ItemKind: CaseIterable {
    case login, passkey, secureNote, card, identity

    var symbol: String {
        switch self {
        case .login: "key.fill"
        case .passkey: "person.badge.key.fill"
        case .secureNote: "note.text"
        case .card: "creditcard.fill"
        case .identity: "person.text.rectangle.fill"
        }
    }

    var pluralName: String {
        switch self {
        case .login: String(localized: "Logins")
        case .passkey: String(localized: "Passkeys")
        case .secureNote: String(localized: "Secure Notes")
        case .card: String(localized: "Cards")
        case .identity: String(localized: "Identities")
        }
    }

    var name: String {
        switch self {
        case .login: String(localized: "Login")
        case .passkey: String(localized: "Passkey")
        case .secureNote: String(localized: "Secure Note")
        case .card: String(localized: "Card")
        case .identity: String(localized: "Identity")
        }
    }

    var paletteIndex: Int {
        switch self {
        case .login: 0
        case .passkey: 1
        case .secureNote: 8
        case .card: 7
        case .identity: 2
        }
    }
}

extension VaultItem {
    var kind: ItemKind {
        switch content {
        case .login: .login
        case .passkey: .passkey
        case .secureNote, .vault: .secureNote
        case .card: .card
        case .identity: .identity
        }
    }

    var primaryHost: String? {
        switch content {
        case .login(let login):
            guard let value = login.urls.first?.value, !value.isEmpty else { return nil }
            let url = URL(string: value.contains("://") ? value : "https://\(value)")
            return url?.host().map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
        case .passkey(let passkey):
            return passkey.relyingPartyID
        default:
            return nil
        }
    }

    var subtitle: String? {
        switch content {
        case .login(let login): login.username.isEmpty ? primaryHost : login.username
        case .passkey(let passkey): passkey.username
        case .card(let card): card.number.count >= 4 ? "•••• \(card.number.suffix(4))" : card.cardholderName
        case .identity(let identity): identity.email.isEmpty ? identity.fullName : identity.email
        case .secureNote: notes.split(separator: "\n").first.map(String.init)
        case .vault: nil
        }
    }

    var username: String? {
        switch content {
        case .login(let login): login.username.isEmpty ? nil : login.username
        case .passkey(let passkey): passkey.username
        default: nil
        }
    }

    /// Stable across launches, unlike `hashValue`, so a card keeps its colour.
    var tint: Color {
        guard case .login = content else {
            return ItemIcon.palette[kind.paletteIndex]
        }
        let key = (primaryHost ?? title).lowercased()
        let hash = key.unicodeScalars.reduce(UInt32(5381)) { ($0 &<< 5) &+ $0 &+ $1.value }
        return ItemIcon.palette[Int(hash % UInt32(ItemIcon.palette.count))]
    }

    var initial: String? {
        switch content {
        case .login, .passkey: (primaryHost ?? title).first.map { String($0).uppercased() }
        default: nil
        }
    }

    var password: String? {
        if case .login(let login) = content, !login.password.isEmpty { login.password } else { nil }
    }
}

/// The item's colour, darkening toward the bottom-right corner, behind cards.
struct CardBackground: View {
    let tint: Color

    var body: some View {
        ZStack {
            tint
            LinearGradient(colors: [.clear, .black.opacity(0.18)], startPoint: .top, endPoint: .bottom)
        }
    }
}
