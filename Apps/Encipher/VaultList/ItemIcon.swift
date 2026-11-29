import EncipherModels
import SwiftUI

/// A coloured tile with the site's initial (or the item type's symbol), so items are easy to
/// tell apart in the list without fetching website icons, which would leak the vault's contents.
struct ItemIcon: View {
    let item: VaultItem
    var size: CGFloat = 32

    private static let palette: [Color] = [
        Color(red: 0.25, green: 0.13, blue: 0.66),
        Color(red: 0.02, green: 0.55, blue: 0.56),
        Color(red: 0.85, green: 0.35, blue: 0.20),
        Color(red: 0.16, green: 0.45, blue: 0.85),
        Color(red: 0.62, green: 0.20, blue: 0.55),
        Color(red: 0.20, green: 0.55, blue: 0.30),
        Color(red: 0.80, green: 0.55, blue: 0.05),
        Color(red: 0.35, green: 0.38, blue: 0.45),
    ]

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            .fill(color.gradient)
            .frame(width: size, height: size)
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
            .accessibilityHidden(true)
    }

    private var initial: String? {
        switch item.content {
        case .login, .passkey:
            let source = item.primaryHost ?? item.title
            return source.first.map { String($0).uppercased() }
        default:
            return nil
        }
    }

    /// Stable across launches, unlike `hashValue`.
    private var color: Color {
        guard case .login = item.content else {
            return Self.palette[item.kind.paletteIndex]
        }
        let key = (item.primaryHost ?? item.title).lowercased()
        let hash = key.unicodeScalars.reduce(UInt32(5381)) { ($0 &<< 5) &+ $0 &+ $1.value }
        return Self.palette[Int(hash % UInt32(Self.palette.count))]
    }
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
        case .login: "Logins"
        case .passkey: "Passkeys"
        case .secureNote: "Secure Notes"
        case .card: "Cards"
        case .identity: "Identities"
        }
    }

    var name: String {
        switch self {
        case .login: "Login"
        case .passkey: "Passkey"
        case .secureNote: "Secure Note"
        case .card: "Card"
        case .identity: "Identity"
        }
    }

    fileprivate var paletteIndex: Int {
        switch self {
        case .login: 0
        case .passkey: 3
        case .secureNote: 6
        case .card: 5
        case .identity: 4
        }
    }
}

extension VaultItem {
    var kind: ItemKind {
        switch content {
        case .login: .login
        case .passkey: .passkey
        case .secureNote: .secureNote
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
        }
    }

    var username: String? {
        switch content {
        case .login(let login): login.username.isEmpty ? nil : login.username
        case .passkey(let passkey): passkey.username
        default: nil
        }
    }

    var password: String? {
        if case .login(let login) = content, !login.password.isEmpty { login.password } else { nil }
    }
}
