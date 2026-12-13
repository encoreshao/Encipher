#if DEBUG
import EncipherModels
import EncipherUtilities
import Foundation

/// Made-up items for screenshots. Only seeded into the throwaway UI-test vault.
enum DemoVault {
    static var isRequested: Bool {
        VaultEnvironment.isUITesting && ProcessInfo.processInfo.arguments.contains("-demoVault")
    }

    static let items: [VaultItem] = [
        login("Harbor Bank", "a.chen", "harborbank.example", folder: "Finance", totp: true, favorite: true),
        login("Northwind Mail", "a.chen@northwind.example", "mail.northwind.example", folder: "Work", totp: true),
        login("Lumen Studio", "achen", "lumen.example", folder: "Work"),
        login("Atlas Travel", "a.chen", "atlas-travel.example", folder: "Personal"),
        login("Pinecone Photos", "amy.chen", "pinecone.example", folder: "Personal"),
        login("Quill Notes", "a.chen", "quill.example", folder: "Work"),
        login("Orbit Cloud", "amy@orbit.example", "console.orbit.example", folder: "Work", totp: true),
        login("Meadow Market", "a.chen", "meadow.example", folder: "Personal"),
        VaultItem(title: "Travel Card", content: .card(Card(cardholderName: "Amy Chen", number: "4242424242424242", expiryMonth: 8, expiryYear: 2029)), folder: "Finance"),
        VaultItem(title: "Home Wi-Fi", content: .secureNote, folder: "Personal", notes: "Network: Meadow-5G"),
        VaultItem(title: "Amy Chen", content: .identity(Identity(fullName: "Amy Chen", email: "amy@example.com", phone: "+1 555 0142")), folder: "Personal"),
    ]

    private static func login(_ title: String, _ username: String, _ site: String, folder: String, totp: Bool = false, favorite: Bool = false) -> VaultItem {
        let config = totp ? TOTPConfig(secret: Data("encipher-demo-\(title)".utf8)) : nil
        return VaultItem(
            title: title,
            content: .login(Login(username: username, password: (try? PasswordGenerator.passphrase(PassphraseOptions(includeNumber: true)).value) ?? "", urls: [LoginURL(site)], totp: config)),
            folder: folder,
            isFavorite: favorite
        )
    }
}
#endif
