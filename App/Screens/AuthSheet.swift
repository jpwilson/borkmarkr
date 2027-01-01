import SwiftUI

/// Sign up or sign in with an email and a six-digit code. No password —
/// except for the App Review demo account, which can't receive mail (see
/// `Supabase.passwordAccounts`).
///
/// Both modes send the same code; the difference is that Sign up creates the
/// account on the spot and Sign in refuses an unknown address, so a typo can't
/// quietly become a second, empty account.
struct AuthSheet: View {
    enum Mode { case signUp, signIn }

    @ObservedObject var account: Account
    /// Which screen asked, for `Usage`.
    let from: UsageEvent.AuthWhere

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accent) private var accent

    @State private var mode: Mode
    @State private var email = ""
    @State private var code = ""
    @State private var password = ""
    @State private var stage = Stage.email
    @State private var busy = false
    @State private var message: String?
    /// Seconds until another code may be asked for; 0 means now.
    @State private var resendWait = 0
    @State private var resendTimer: Task<Void, Never>?
    @State private var resent = false

    enum Stage { case email, code, password, done }

    init(account: Account, mode: Mode = .signUp, from: UsageEvent.AuthWhere) {
        _account = ObservedObject(wrappedValue: account)
        self.from = from
        _mode = State(initialValue: mode)
    }

    private var title: String {
        switch stage {
        case .done: "You're in"
        default: mode == .signUp ? "Create your account" : "Sign in"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ClaySheetHeader(title: title) { dismiss() }
                .padding(.horizontal, Tokens.gutter)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch stage {
                    case .email: emailStage
                    case .code: codeStage
                    case .password: passwordStage
                    case .done: doneStage
                    }

                    if let message {
                        Text(message)
                            .textRole(.meta, color: Tokens.destructive)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Tokens.gutter)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Tokens.paper)
        .presentationDetents([.medium, .large])
        .claySheet()
        .recordsOnce(.authOpened(mode: usageMode, from: from))
    }

    private var usageMode: UsageEvent.AuthMode { mode == .signUp ? .signup : .signin }

    private func usageReason(_ error: Error) -> UsageEvent.AuthFailure {
        if Supabase.isUnknownAccount(error) { return .unknown_account }
        return switch PlainError.kind(of: error) {
        case .offline: .offline
        case .timeout: .timeout
        case .server: .server
        case .cancelled: .cancelled
        case .signedOut, .other: .rejected
        }
    }

    /// The one field style: white, hairline, radius 14, ≥ 52 pt.
    private func fieldSurface<Content: View>(_ content: Content) -> some View {
        content
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .background(Tokens.surface, in: RoundedRectangle(cornerRadius: Tokens.fieldRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Tokens.fieldRadius, style: .continuous)
                .strokeBorder(Tokens.hairline, lineWidth: 1))
    }

    private var emailStage: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(mode == .signUp
                 ? "Your bookmarks only exist on this phone right now. Enter your email and we'll send a six-digit code — that's the whole sign-up. Your bookmarks get backed up and follow you to every device."
                 : "Enter the email you signed up with and we'll send a six-digit code. If you used Google on the web, enter that same address.")
                .textRole(.body, color: Tokens.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)

            fieldSurface(
                TextField("you@example.com", text: $email)
                    .textRole(.body, color: Tokens.ink)
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            )

            primaryButton(busy ? "Sending…" : "Email me a code") {
                Task { await sendCode() }
            }
            .disabled(busy || !email.contains("@"))

            Text("No password to make up or lose — the code is the whole thing.")
                .textRole(.meta)
                .fixedSize(horizontal: false, vertical: true)

            Button(mode == .signUp ? "Already have an account? Sign in" : "New here? Sign up") {
                withAnimation(Motion.gentle) {
                    mode = mode == .signUp ? .signIn : .signUp
                }
                message = nil
            }
            .buttonStyle(.clayQuiet)
        }
    }

    private var codeStage: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(resent ? "We sent a new code to \(email). Use the newest one."
                 : "We emailed a six-digit code to \(email). If it isn't there in a minute, look in spam.")
                .textRole(.body, color: Tokens.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)

            fieldSurface(
                TextField("123456", text: $code)
                    .font(Typo.mono(24))
                    .foregroundStyle(Tokens.ink)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .multilineTextAlignment(.center)
                    .padding(.vertical, 6)
            )

            primaryButton(busy ? "Checking…" : "Continue") {
                Task { await verify() }
            }
            .disabled(busy || code.count < 6)

            Button(resendWait > 0 ? "Send a new code (\(resendWait)s)" : "Send a new code") {
                Task { await resendCode() }
            }
            .buttonStyle(.clayQuiet)
            .disabled(busy || resendWait > 0)

            Button("Use a different email") {
                stage = .email
                code = ""
                message = nil
                resent = false
            }
            .buttonStyle(.clayQuiet)
        }
    }

    private var passwordStage: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("\(email) signs in with a password.")
                .textRole(.body, color: Tokens.inkSecondary)

            fieldSurface(
                SecureField("Password", text: $password)
                    .textRole(.body, color: Tokens.ink)
                    .textContentType(.password)
            )

            primaryButton(busy ? "Checking…" : "Sign in") {
                Task { await signInWithPassword() }
            }
            .disabled(busy || password.isEmpty)

            Button("Use a different email") {
                stage = .email
                password = ""
                message = nil
            }
            .buttonStyle(.clayQuiet)
        }
    }

    private var doneStage: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(accent.deep)
                VStack(alignment: .leading, spacing: 1) {
                    Text(account.email ?? email)
                        .textRole(.cardTitle, color: Tokens.ink)
                    Text(mode == .signUp
                         ? "Account made. Your bookmarks are backing up now."
                         : "Your bookmarks are backing up now.")
                        .textRole(.meta)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .cardSurface()
            primaryButton("Done") { dismiss() }
        }
    }

    private func primaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.clayPrimary)
    }

    /// A wrong code or password is the likeliest failure, so it is named;
    /// a network problem gets `PlainError`'s sentence. The raw text is logged.
    private func plain(_ error: Error, doing: String, otherwise: String) -> String {
        #if DEBUG
        print("Auth failed (\(doing)):", error)
        #endif
        switch PlainError.kind(of: error) {
        case .offline, .timeout, .server: return PlainError.message(error, doing: doing)
        case .cancelled: return ""
        case .signedOut, .other: return otherwise
        }
    }

    private func sendCode() async {
        if Supabase.usesPassword(email) {
            withAnimation(Motion.gentle) { stage = .password }
            return
        }
        busy = true; message = nil
        defer { busy = false }
        do {
            try await account.sendCode(to: email, createIfNew: mode == .signUp)
            Usage.shared.record(.codeRequested(mode: usageMode, resend: false))
            withAnimation(Motion.gentle) { stage = .code }
            startResendWait(30)
        } catch where Supabase.isUnknownAccount(error) {
            Usage.shared.record(.codeRequestFailed(mode: usageMode, resend: false, reason: .unknown_account))
            message = "No account with that email yet. Tap Sign up and we'll make one."
        } catch {
            Usage.shared.record(.codeRequestFailed(mode: usageMode, resend: false, reason: usageReason(error)))
            message = plain(error, doing: "send the code",
                            otherwise: "Couldn't send the code. Check the email and try again.")
        }
    }

    /// Another code to the same address. The old one stops working, so the
    /// field is cleared and the screen says to use the newest.
    private func resendCode() async {
        busy = true; message = nil
        defer { busy = false }
        do {
            try await account.sendCode(to: email, createIfNew: mode == .signUp)
            Usage.shared.record(.codeRequested(mode: usageMode, resend: true))
            code = ""
            resent = true
            startResendWait(30)
        } catch {
            Usage.shared.record(.codeRequestFailed(mode: usageMode, resend: true, reason: usageReason(error)))
            message = plain(error, doing: "send a new code",
                            otherwise: "Couldn't send a new code yet. Wait a moment and try again.")
            startResendWait(10)
        }
    }

    /// The same wait as the web (`startResendCooldown`).
    private func startResendWait(_ seconds: Int) {
        resendTimer?.cancel()
        resendWait = seconds
        resendTimer = Task { @MainActor in
            while resendWait > 0 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                resendWait -= 1
            }
        }
    }

    private func signInWithPassword() async {
        busy = true; message = nil
        defer { busy = false }
        do {
            try await account.signIn(email: email, password: password)
            Haptics.success()
            withAnimation(Motion.gentle) { stage = .done }
        } catch {
            message = plain(error, doing: "sign you in",
                            otherwise: "That email and password don't match. Try again.")
        }
    }

    private func verify() async {
        busy = true; message = nil
        defer { busy = false }
        do {
            try await account.verify(code: code, email: email)
            Usage.shared.record(.authFinished(mode: usageMode, from: from))
            Haptics.success()
            withAnimation(Motion.gentle) { stage = .done }
        } catch {
            Usage.shared.record(.codeRefused(mode: usageMode, reason: usageReason(error)))
            message = plain(error, doing: "check the code",
                            otherwise: "That code didn't work. Check it, or send a new one.")
        }
    }
}
