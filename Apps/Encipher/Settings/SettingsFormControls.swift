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

/// A page of settings: a grouped form on iPhone; on the Mac, titled groups of plain rows.
struct SettingsPage<Content: View>: View {
    private let title: LocalizedStringKey
    private let subtitle: LocalizedStringKey?
    private let content: Content

    init(_ title: LocalizedStringKey, subtitle: LocalizedStringKey? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        #if os(macOS)
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(.system(size: 26, weight: .bold))
                    if let subtitle {
                        Text(subtitle)
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.bottom, 4)
                content
            }
            .padding(.horizontal, 40)
            .padding(.top, 20)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle(title)
        .hidingToolbarTitle()
        #else
        Form { content }
            .formStyle(.grouped)
            .navigationTitle(title)
        #endif
    }
}

struct SettingsGroup<Content: View>: View {
    private let title: LocalizedStringKey
    private let footer: Text?
    private let content: Content

    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content, footer: () -> Text? = { nil }) {
        self.title = title
        self.content = content()
        self.footer = footer()
    }

    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
            _VariadicView.Tree(DividedRows()) { content }
                .padding(.horizontal, 20)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator.opacity(0.6)))
            if let footer {
                footer
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
        #else
        Section {
            content
        } header: {
            Text(title)
        } footer: {
            footer
        }
        #endif
    }
}

#if os(macOS)
private struct DividedRows: _VariadicView_MultiViewRoot {
    func body(children: _VariadicView.Children) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(children) { child in
                if child.id != children.first?.id {
                    Divider()
                }
                child
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 16)
            }
        }
    }
}
#endif

/// One setting: its title and an optional description, with the control on the trailing side.
struct SettingsItem<Control: View>: View {
    private let title: LocalizedStringKey
    private let description: Text?
    private let control: Control

    init(_ title: LocalizedStringKey, description: Text? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.description = description
        self.control = control()
    }

    var body: some View {
        #if os(macOS)
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                if let description {
                    description
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            control
                .labelsHidden()
                .fixedSize()
        }
        #else
        LabeledContent {
            control.labelsHidden()
        } label: {
            Text(title)
            if let description { description }
        }
        #endif
    }
}

/// A setting that opens its own page.
struct SettingsPageLink<Destination: View>: View {
    private let title: LocalizedStringKey
    private let detail: LocalizedStringKey
    private let symbol: String
    private let destination: Destination

    init(_ title: LocalizedStringKey, detail: LocalizedStringKey, symbol: String, @ViewBuilder destination: () -> Destination) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.destination = destination()
    }

    var body: some View {
        NavigationLink {
            destination
        } label: {
            #if os(macOS)
            HStack(spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
            #else
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 2)
            #endif
        }
        #if os(macOS)
        .buttonStyle(.plain)
        #endif
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityHint(detail)
        .accessibilityAddTraits(.isButton)
    }
}

#if os(macOS)
private extension View {
    /// The page shows its own title, so the toolbar doesn't repeat it.
    @ViewBuilder
    func hidingToolbarTitle() -> some View {
        if #available(macOS 15, *) {
            toolbar(removing: .title)
        } else {
            self
        }
    }
}
#endif
