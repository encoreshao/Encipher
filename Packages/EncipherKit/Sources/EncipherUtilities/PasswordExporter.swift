import EncipherModels
import Foundation

/// Writes logins and secure notes as CSV in Bitwarden's layout, which most password managers import.
public enum PasswordExporter {
    public static let header = [
        "folder", "favorite", "type", "name", "notes", "fields", "reprompt",
        "login_uri", "login_username", "login_password", "login_totp",
    ]

    public static func csv(_ items: [VaultItem]) -> String {
        ([header] + items.compactMap(row))
            .map { $0.map(escape).joined(separator: ",") }
            .joined(separator: "\n") + "\n"
    }

    private static func row(_ item: VaultItem) -> [String]? {
        let type: String
        let login: [String]
        switch item.content {
        case .login(let value):
            type = "login"
            login = [value.urls.map(\.value).joined(separator: ","), value.username, value.password, value.totp.map(totp) ?? ""]
        case .secureNote:
            type = "note"
            login = ["", "", "", ""]
        default:
            return nil
        }
        let fields = item.customFields.map { "\($0.label): \($0.value)" }.joined(separator: "\n")
        return [item.folder ?? "", item.isFavorite ? "1" : "", type, item.title, item.notes, fields, "0"] + login
    }

    /// A bare secret for the common settings; otherwise an otpauth URI so nothing is lost.
    private static func totp(_ config: TOTPConfig) -> String {
        let secret = Base32.encode(config.secret).trimmingCharacters(in: ["="])
        guard config.algorithm != .sha1 || config.digits != 6 || config.period != 30 else { return secret }
        return "otpauth://totp/Encipher?secret=\(secret)&algorithm=\(config.algorithm.rawValue.uppercased())"
            + "&digits=\(config.digits)&period=\(config.period)"
    }

    private static func escape(_ field: String) -> String {
        guard field.unicodeScalars.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
