import Foundation

/// A field written by a newer version of Encipher, kept so that saving the item here doesn't lose it.
// shortcut: fields inside list entries (websites, custom fields, password history) aren't kept; entries need stable IDs first.
struct UnknownField: Equatable, Sendable {
    let path: [String]
    let value: JSONValue
}

extension JSONValue {
    /// Object fields present here but not in `known`.
    func fields(missingFrom known: JSONValue, path: [String] = []) -> [UnknownField] {
        guard case .object(let mine) = self, case .object(let theirs) = known else { return [] }
        return mine.sorted { $0.key < $1.key }.flatMap { key, value in
            guard let match = theirs[key] else {
                return value == .null ? [] : [UnknownField(path: path + [key], value: value)]
            }
            return value.fields(missingFrom: match, path: path + [key])
        }
    }

    /// Adds the field unless the object it belongs to is gone, e.g. because the item's type changed.
    func inserting(_ value: JSONValue, at path: ArraySlice<String>) -> JSONValue {
        guard case .object(var object) = self, let key = path.first else { return self }
        if path.count == 1 {
            if object[key] == nil { object[key] = value }
        } else if let child = object[key] {
            object[key] = child.inserting(value, at: path.dropFirst())
        }
        return .object(object)
    }
}
