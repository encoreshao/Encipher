import EncipherCrypto
import SwiftUI
#if os(macOS)
import AppKit
import LocalAuthenticationEmbeddedUI
#endif

/// Returns nil on success or a message to show.
typealias UnlockAction = @MainActor (String) async -> String?

struct BiometricOption {
    let kind: BiometryKind
    /// Prompt as soon as the lock screen is shown, and again each time the app comes back.
    let autoPrompt: Bool
    /// The context, when given, is shown on the lock screen and authenticated there.
    let unlock: @MainActor (BiometricContext?) async -> String?
}

struct UnlockView: View {
    var title: LocalizedStringKey = "Encipher is Locked"
    var notice: String?
    var biometric: BiometricOption?
    /// Shown under the field when biometrics could be used but aren't set up.
    var biometricHint: String?
    /// Smaller marks and spacing for the menu bar panel.
    var compact = false
    let unlockWithPassword: UnlockAction
    let unlockWithRecoveryKey: UnlockAction
    /// Set when the vault key was replaced elsewhere: unlocks with the key this device had before.
    var keepThisDevicesKey: (@MainActor (_ secret: String, _ isRecoveryKey: Bool) async -> String?)?

    @Environment(\.scenePhase) private var scenePhase
    @State private var useRecoveryKey = false
    @State private var secret = ""
    @State private var error: String?
    @State private var isWorking = false
    @State private var hasAutoPrompted = false
    @State private var usePassword = false
    @State private var confirmsKeepingKey = false
    #if os(macOS)
    @State private var embeddedContext: BiometricContext?
    #endif
    @FocusState private var isFocused: Bool

    @State private var attempts = 0
    #if os(macOS)
    @State private var isCapsLockOn = false
    @State private var capsLockMonitor: Any?
    #endif

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: compact ? 20 : 24)
            VStack(spacing: biometric != nil && !usePassword ? (compact ? 22 : 40) : 22) {
                VStack(spacing: compact ? 10 : 16) {
                    BrandMark()
                        .frame(width: compact ? 56 : 96, height: compact ? 56 : 96)
                        .shadow(color: BrandMark.indigo.opacity(0.3), radius: compact ? 10 : 16, y: compact ? 5 : 8)
                    VStack(spacing: 4) {
                        Text(title)
                            .font(compact ? .serif(22) : .serif(32))
                        if let subtitle {
                            subtitle
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                if let biometric, !usePassword {
                    biometricPanel(biometric)
                } else {
                    VStack(spacing: 10) {
                        secretField
                            .modifier(Shake(attempts: attempts))
                        statusLine
                        if keepThisDevicesKey != nil, error != nil {
                            Button("I Didn't Change It…") { confirmsKeepingKey = true }
                                .font(.footnote)
                                .disabled(isWorking || secret.isEmpty)
                        }
                    }
                    .frame(maxWidth: 320)
                }

                if biometric == nil, let biometricHint {
                    Label(biometricHint, systemImage: "touchid")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 320)
                }
                if let biometric, usePassword {
                    Button {
                        Task { await promptBiometrics() }
                    } label: {
                        Label("Use \(biometric.kind.displayName)", systemImage: biometric.kind.systemImage)
                            .font(.callout.weight(.medium))
                    }
                    .buttonStyle(.soft)
                    .disabled(isWorking)
                }
            }
            .padding(.horizontal, 24)
            Spacer(minLength: compact ? 12 : 24)
            Button(useRecoveryKey ? LocalizedStringKey("Use Master Password Instead") : LocalizedStringKey("Forgot your password? Use Recovery Key")) {
                cancelBiometrics()
                withAnimation(.snappy) {
                    usePassword = true
                    useRecoveryKey.toggle()
                }
                secret = ""
                error = nil
                isFocused = true
            }
            .buttonStyle(.plain)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.bottom, compact ? 16 : 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.appBackground.ignoresSafeArea())
        .alert("Keep This Device's Key?", isPresented: $confirmsKeepingKey) {
            Button("Keep This Device's Key", role: .destructive) { Task { await submit(keepingKey: true) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Only do this if you didn't replace the key yourself. If you did, this device will stop sharing changes with your other devices.")
        }
        .onAppear {
            isFocused = true
            #if os(macOS)
            isCapsLockOn = NSEvent.modifierFlags.contains(.capsLock)
            capsLockMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
                isCapsLockOn = event.modifierFlags.contains(.capsLock)
                return event
            }
            #endif
        }
        #if os(macOS)
        .onDisappear {
            if let capsLockMonitor { NSEvent.removeMonitor(capsLockMonitor) }
            capsLockMonitor = nil
        }
        #endif
        .task {
            if isAppActive { await autoPrompt() }
        }
        #if os(macOS)
        // scenePhase on macOS doesn't follow app switching, so a prompt dismissed earlier would never return.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await autoPrompt() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            if !isWorking { hasAutoPrompted = false }
        }
        #else
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: Task { await autoPrompt() }
            case .background: hasAutoPrompted = false
            default: break
            }
        }
        #endif
    }

    private var subtitle: Text? {
        if let notice { return Text(notice) }
        if useRecoveryKey { return Text("Enter your recovery key") }
        if biometric != nil, !usePassword { return nil }
        return Text("Enter your master password")
    }

    /// The default when biometrics are set up; the password is one click away.
    private func biometricPanel(_ biometric: BiometricOption) -> some View {
        let ring: CGFloat = compact ? 52 : 76
        let well: CGFloat = compact ? 40 : 60
        return VStack(spacing: compact ? 12 : 16) {
            ZStack {
                CipherRing(isSpinning: isWorking)
                    .frame(width: ring, height: ring)
                Circle()
                    .fill(Color.primary.opacity(0.05))
                    .frame(width: well, height: well)
                #if os(macOS)
                if let embeddedContext {
                    EmbeddedTouchID(context: embeddedContext, controlSize: compact ? .mini : .small)
                        .frame(width: well * 0.66, height: well * 0.66)
                        .id(ObjectIdentifier(embeddedContext))
                } else {
                    biometricButton(biometric)
                }
                #else
                biometricButton(biometric)
                #endif
            }
            .frame(height: ring)

            VStack(spacing: 6) {
                Text("Unlock with \(biometric.kind.displayName)")
                    .font(compact ? .subheadline.weight(.semibold) : .headline)
                statusLine
            }

            Button {
                cancelBiometrics()
                withAnimation(.snappy) { usePassword = true }
                error = nil
                isFocused = true
            } label: {
                Label("Use Master Password Instead", systemImage: "key.fill")
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                    .overlay { Capsule().strokeBorder(Color.primary.opacity(0.08)) }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, compact ? 16 : 24)
        .padding(.horizontal, compact ? 20 : 28)
        .frame(width: compact ? 280 : 300)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.primary.opacity(0.08)) }
    }

    private func biometricButton(_ biometric: BiometricOption) -> some View {
        Button {
            Task { await promptBiometrics() }
        } label: {
            Image(systemName: biometric.kind.systemImage)
                .font(.system(size: compact ? 19 : 28, weight: .light))
                .foregroundStyle(LinearGradient(colors: [BrandMark.indigo, BrandMark.teal], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: compact ? 40 : 60, height: compact ? 40 : 60)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isWorking)
        .accessibilityLabel(Text("Use \(biometric.kind.displayName)"))
    }

    /// One rounded field with the unlock arrow inside it, like the macOS login window.
    private var secretField: some View {
        HStack(spacing: 8) {
            Group {
                if useRecoveryKey {
                    TextField("Recovery key", text: $secret)
                        .font(.body.monospaced())
                        .autocorrectionDisabled()
                } else {
                    SecureField("Master password", text: $secret)
                }
            }
            .textFieldStyle(.plain)
            .accessibilityIdentifier("unlock.secret")
            .focused($isFocused)
            .onSubmit { Task { await submit() } }

            Button {
                Task { await submit() }
            } label: {
                ZStack {
                    Circle().fill(secret.isEmpty ? Color.primary.opacity(0.12) : Color.accentColor)
                    if isWorking {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.right")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(secret.isEmpty ? Color.secondary : Color.white)
                    }
                }
                .frame(width: 28, height: 28)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.defaultAction)
            .disabled(secret.isEmpty || isWorking)
            .accessibilityLabel("Unlock")
            .help("Unlock")
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .frame(height: 42)
        .background(.regularMaterial, in: Capsule())
        .overlay {
            Capsule().strokeBorder(error == nil ? Color.primary.opacity(0.12) : Color.red.opacity(0.6))
        }
        .shadow(color: .black.opacity(0.05), radius: 6, y: 2)
        .animation(.snappy, value: secret.isEmpty)
    }

    @ViewBuilder
    private var statusLine: some View {
        if let error {
            Label(error, systemImage: "exclamationmark.circle.fill")
                .font(.footnote)
                .foregroundStyle(.red)
                .multilineTextAlignment(.center)
        } else {
            #if os(macOS)
            if isCapsLockOn && !useRecoveryKey {
                Label("Caps Lock is on", systemImage: "capslock.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            #endif
        }
    }

    private func submit(keepingKey: Bool = false) async {
        guard !secret.isEmpty, !isWorking else { return }
        isWorking = true
        if keepingKey, let keepThisDevicesKey {
            error = await keepThisDevicesKey(secret, useRecoveryKey)
        } else {
            error = useRecoveryKey ? await unlockWithRecoveryKey(secret) : await unlockWithPassword(secret)
        }
        isWorking = false
        if error == nil {
            secret = ""
        } else {
            withAnimation(.linear(duration: 0.4)) { attempts += 1 }
            isFocused = true
        }
    }

    private var isAppActive: Bool {
        #if os(macOS)
        NSApp.isActive
        #else
        scenePhase == .active
        #endif
    }

    private func autoPrompt() async {
        guard let biometric, biometric.autoPrompt, !hasAutoPrompted else { return }
        hasAutoPrompted = true
        await promptBiometrics()
    }

    private func promptBiometrics() async {
        guard let biometric, !isWorking else { return }
        isWorking = true
        withAnimation(.snappy) { usePassword = false }
        error = nil
        #if os(macOS)
        let context = BiometricContext()
        embeddedContext = context
        // The embedded view has to be on screen before evaluation starts, or macOS shows its own prompt.
        try? await Task.sleep(for: .milliseconds(150))
        let message = await biometric.unlock(context)
        embeddedContext = nil
        #else
        let message = await biometric.unlock(nil)
        #endif
        isWorking = false
        if let message {
            error = message
            withAnimation(.snappy) { usePassword = true }
            isFocused = true
        }
    }

    private func cancelBiometrics() {
        #if os(macOS)
        embeddedContext?.cancel()
        #endif
    }
}

/// The app icon's cipher wheel as a ring around the biometric prompt; it turns while waiting for a finger.
private struct CipherRing: View {
    let isSpinning: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: !isSpinning || reduceMotion)) { timeline in
            let angle = isSpinning && !reduceMotion
                ? timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 24) * 15
                : 0
            GeometryReader { proxy in
                let side = min(proxy.size.width, proxy.size.height)
                let step = .pi * (side - 3) / 20
                Circle()
                    .inset(by: 1.5)
                    .stroke(
                        AngularGradient(colors: [BrandMark.indigo, BrandMark.teal, BrandMark.indigo], center: .center),
                        style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [step * 0.55, step * 0.45])
                    )
                    .opacity(isSpinning ? 0.9 : 0.45)
                    .rotationEffect(.degrees(angle))
            }
        }
        .animation(.easeInOut(duration: 0.3), value: isSpinning)
    }
}

#if os(macOS)
private struct EmbeddedTouchID: NSViewRepresentable {
    let context: BiometricContext
    let controlSize: NSControl.ControlSize

    func makeNSView(context: Context) -> LAAuthenticationView {
        LAAuthenticationView(context: self.context.laContext, controlSize: controlSize)
    }

    func updateNSView(_ nsView: LAAuthenticationView, context: Context) {}
}
#endif

/// Shakes side to side once per failed attempt, like the macOS login window.
private struct Shake: GeometryEffect {
    var attempts: Int
    var animatableData: CGFloat

    init(attempts: Int) {
        self.attempts = attempts
        animatableData = CGFloat(attempts)
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 8 * sin(animatableData * .pi * 4), y: 0))
    }
}

/// The centred brand layout shared by the lock, create-vault and recovery-key screens.
struct AuthLayout<Content: View>: View {
    let title: LocalizedStringKey
    var message: LocalizedStringKey?
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 28) {
                    VStack(spacing: 14) {
                        BrandMark()
                            .frame(width: 76, height: 76)
                            .shadow(color: BrandMark.indigo.opacity(0.3), radius: 12, y: 6)
                        Text(title)
                            .font(.serif(34))
                            .multilineTextAlignment(.center)
                        if let message {
                            Text(message)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    content
                }
                .frame(maxWidth: 380)
                .padding(.horizontal, 24)
                .padding(.vertical, 32)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Color.appBackground.ignoresSafeArea())
    }
}

extension View {
    /// A tall rounded field, easier to hit than the default bordered style on both platforms.
    func authField() -> some View {
        textFieldStyle(.plain)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .card(radius: 12)
    }
}

extension Color {
    /// The warm paper behind full-screen pages.
    static var appBackground: Color { Theme.paper }
}
