import SwiftUI

extension View {
    /// A settings page's main button. On the Mac the Settings window's toolbar holds the section tabs,
    /// so the button sits at the bottom of the page instead.
    func settingsAction<Action: View>(@ViewBuilder _ action: () -> Action) -> some View {
        #if os(macOS)
        safeAreaInset(edge: .bottom) {
            HStack {
                Spacer()
                action()
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        #else
        toolbar {
            ToolbarItem(placement: .confirmationAction) { action() }
        }
        #endif
    }
}

/// A grouped Mac form shows a SecureField's label with no visible box, so the title becomes the placeholder there.
struct PasswordField: View {
    private let title: LocalizedStringKey
    @Binding private var text: String

    init(_ title: LocalizedStringKey, text: Binding<String>) {
        self.title = title
        _text = text
    }

    var body: some View {
        #if os(macOS)
        SecureField(title, text: $text, prompt: Text(title))
            .labelsHidden()
        #else
        SecureField(title, text: $text)
        #endif
    }
}
