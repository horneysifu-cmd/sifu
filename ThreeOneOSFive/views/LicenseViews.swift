import SwiftUI
import UIKit

struct LicenseGateView: View {
    @EnvironmentObject private var session: LicenseSessionController
    @EnvironmentObject private var updates: ContentUpdateController
    @EnvironmentObject private var store: PatchProjectStore

    var body: some View {
        Group {
            switch session.state {
            case .loading:
                AppLaunchLoadingView()
            case .unconfigured:
                if ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 17 {
                    LicenseActivationView()
                } else {
                    Color.clear.onAppear { RuntimeGuard.seal() }
                }
            case .signedOut:
                LicenseActivationView()
            case .authenticated:
                if session.hasLiveAuthority {
                    authenticatedRoot
                } else if updates.integrityCompromised {
                    Color.clear.onAppear { RuntimeGuard.rejectTamper() }
                } else {
                    AppLaunchLoadingView()
                }
            case .blocked(let message):
                LicenseBlockedView(message: message)
            }
        }
        .preferredColorScheme(.dark)
        .background(Color.clear.ignoresSafeArea())
        .task {
            await session.startIfNeeded()
            await session.renewAuthorityIfNeeded()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                await session.renewAuthorityIfNeeded()
            }
        }
    }

    @ViewBuilder
    private var authenticatedRoot: some View {
        if let release = updates.requiredRelease {
            RequiredContentUpdateView(release: release)
        } else if updates.integrityCompromised {
            Color.clear.onAppear { RuntimeGuard.rejectTamper() }
        } else if updates.hasVerifiedPolicy {
            ContentView()
        } else {
            ContentPolicyVerificationView()
        }
    }

}

private struct ContentPolicyVerificationView: View {
    @Environment(\.appLanguage) private var language
    @EnvironmentObject private var session: LicenseSessionController
    @EnvironmentObject private var updates: ContentUpdateController
    @EnvironmentObject private var store: PatchProjectStore

    var body: some View {
        ZStack {
            AppLaunchLoadingView()
            if let error = updates.errorMessage, !updates.isChecking {
                VStack(spacing: 14) {
                    Text(error)
                        .font(.system(size: 14))
                        .foregroundStyle(AppTheme.secondaryText)
                        .multilineTextAlignment(.center)
                    Button(language.text("license.retry")) {
                        Task {
                            await updates.checkForUpdates(
                                session: session,
                                store: store
                            )
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(updates.isChecking)
                }
                .padding(28)
            }
        }
        .task {
            await updates.checkForUpdates(session: session, store: store)
        }
    }
}

private struct AppLaunchLoadingView: View {
    @Environment(\.appLanguage) private var language

    var body: some View {
        ZStack {
            Color.clear.ignoresSafeArea()
            VStack(spacing: 0) {
                Text("AIM CORE")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 28)
                Spacer()
                VStack(spacing: 14) {
                    ProgressView()
                        .tint(AppTheme.accent)
                        .scaleEffect(1.15)
                    Text(language.text("license.loading"))
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Color.white)
                }
                Spacer()
            }
            .padding(.horizontal, 36)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(language.text("license.loading_accessibility"))
        .background(Color.clear.ignoresSafeArea())
    }
}

struct LicenseActivationView: View {
    @Environment(\.appLanguage) private var language
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var session: LicenseSessionController
    @State private var licenseKey = ""
    @State private var showSettings = false
    @State private var brandingPulse = false
    @AppStorage(AppTheme.accentStorageKey) private var accentHex = AppTheme.defaultAccentHex

    var body: some View {
        ZStack {
            Color.clear.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(AppTheme.accent)
                            .frame(width: 38, height: 38)
                            .background(AppTheme.accent.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(language.text("common.settings"))
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                GeometryReader { geometry in
                ScrollView {
                    VStack(spacing: 0) {
                        Spacer(minLength: 24)
                        header
                        form
                            .padding(.top, 24)
                        if let contact = session.activationContact, contact.enabled {
                            VStack(spacing: 8) {
                                if let subtitle = contact.subtitle {
                                    Text(subtitle)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(AppTheme.secondaryText)
                                }
                                if let destination = contact.destinationURL {
                                    Button {
                                        openURL(destination)
                                    } label: {
                                        Text(contact.title)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(AppTheme.accent)
                                            .multilineTextAlignment(.center)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityHint("Opens the contact URL configured in the dashboard")
                                } else {
                                    Text(contact.title)
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundStyle(AppTheme.secondaryText)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 22)
                        }
                        if let error = session.errorMessage {
                            Label(language.licenseMessage(error), systemImage: "exclamationmark.triangle.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(.orange)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 18)
                                .accessibilityLabel(language.text("license.activation_error_accessibility", error))
                        }
                        Spacer(minLength: 36)
                    }
                    .padding(.horizontal, 28)
                    .frame(maxWidth: 420)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: geometry.size.height)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        }
        .task {
            // Keep the activation page synced while it remains visible.
            while !Task.isCancelled {
                await session.fetchActivationContact()
                do {
                    try await Task.sleep(nanoseconds: 30_000_000_000)
                } catch {
                    break
                }
            }
        }
        .onChange(of: session.activationRedirectURL) { destination in
            guard let destination else { return }
            openURL(destination)
            session.clearActivationRedirect()
        }
        .tint(Color(red: 1.0, green: 0.25, blue: 0.68))
        .background(Color.clear.ignoresSafeArea())
        .sheet(isPresented: $showSettings) {
            SettingsView(licenseScreen: true)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape.fill")
                        .foregroundStyle(AppTheme.accent)
                }
                .accessibilityLabel(language.text("common.settings"))
            }
        }
    }

    // The upper title in this asset has an opaque near-black matte baked into
    // its pixels. Remove that matte at display time without changing the
    // purple wordmark, its dimensions, or the subtitle below it.
    private static let activationWordmark: Image = {
        guard let original = UIImage(named: "ActivationWordmark"),
              let source = original.cgImage,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil,
                width: source.width,
                height: source.height,
                bitsPerComponent: 8,
                bytesPerRow: source.width * 4,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue |
                    CGImageAlphaInfo.premultipliedLast.rawValue
              ),
              let data = context.data else {
            return Image("ActivationWordmark")
        }

        let width = source.width
        let height = source.height
        context.draw(source, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        let pixels = data.assumingMemoryBound(to: UInt8.self)

        // The original 790x210 artwork has its dark title panel in the
        // first 172 rows. Leave the existing subtitle pixels untouched.
        let titleHeight = min(height, height * 172 / 210)
        for y in 0..<titleHeight {
            for x in 0..<width {
                let i = y * context.bytesPerRow + x * 4
                let r = Int(pixels[i])
                let g = Int(pixels[i + 1])
                let b = Int(pixels[i + 2])

                // Keep the original RGB of colored lettering; only fade
                // near-black matte pixels and their antialiased edges.
                let strength = max(b - 12, max(g - 10, r - 28))
                if strength >= 16 { continue }
                let opacity = Double(max(0, strength)) / 16.0
                for channel in 0..<4 {
                    pixels[i + channel] = UInt8((Double(pixels[i + channel]) * opacity).rounded())
                }
            }
        }

        guard let result = context.makeImage() else {
            return Image("ActivationWordmark")
        }
        return Image(uiImage: UIImage(cgImage: result, scale: original.scale, orientation: original.imageOrientation))
    }()

    private var header: some View {
        VStack(spacing: 12) {
            Image("ActivationHeroLogo")
                .resizable()
                .scaledToFit()
                .frame(width: 142, height: 142)
                .scaleEffect(brandingPulse ? 1.025 : 0.985)
                .offset(y: brandingPulse ? -3 : 3)
                .shadow(
                    color: Color(red: 0.88, green: 0.12, blue: 1.0)
                        .opacity(brandingPulse ? 0.78 : 0.38),
                    radius: brandingPulse ? 24 : 12
                )
                .accessibilityLabel("AIM CORE app logo")

            Self.activationWordmark
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 360)
                .shadow(
                    color: Color(red: 1.0, green: 0.12, blue: 0.72)
                        .opacity(brandingPulse ? 0.58 : 0.28),
                    radius: brandingPulse ? 18 : 8
                )
                .accessibilityLabel("AIM CORE — Your Security System")
        }
        .frame(maxWidth: .infinity)
        .onAppear {
            withAnimation(.easeInOut(duration: 2.1).repeatForever(autoreverses: true)) {
                brandingPulse = true
            }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(language.text("license.key_title"))
                .font(.system(size: 11, weight: .semibold))
                .tracking(1.4)
                .foregroundStyle(AppTheme.tertiaryText)

            HStack(spacing: 10) {
                Image(systemName: "key.fill")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(AppTheme.tertiaryText)
                    .accessibilityHidden(true)

                SecureField(language.text("license.key_placeholder"), text: $licenseKey)
                    .textContentType(.password)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .font(.system(size: 16, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.white)
                    .disabled(session.isWorking)
                    .accessibilityLabel(language.text("license.key_accessibility"))
            }
            .padding(.horizontal, 18)
            .frame(height: 56)
            .background(Color.white.opacity(0.06), in: Capsule())
            .overlay(Capsule().stroke(Color(red: 0.86, green: 0.24, blue: 0.82).opacity(0.22), lineWidth: 1))

            Button {
                Task {
                    await session.beginActivation(licenseKey: licenseKey)
                    if session.state == .authenticated {
                        licenseKey = ""
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if session.isWorking {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: "key.fill")
                    }
                    Text(session.isWorking ? language.text("license.activating") : language.text("license.activate"))
                }
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 56)
                .background(
                    LinearGradient(
                        colors: [
                            Color(red: 0.98, green: 0.18, blue: 0.48),
                            Color(red: 0.42, green: 0.02, blue: 0.30),
                            Color(red: 0.96, green: 0.20, blue: 0.70)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: Capsule()
                )
                .overlay(Capsule().stroke(Color(red: 1.0, green: 0.48, blue: 0.82).opacity(0.72), lineWidth: 1))
                .shadow(color: Color(red: 1.0, green: 0.12, blue: 0.62).opacity(0.32), radius: 14, y: 4)
            }
            .buttonStyle(.plain)
            .disabled(session.isWorking || licenseKey.trimmingCharacters(
                in: .whitespacesAndNewlines
            ).isEmpty)
            .opacity(
                licenseKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? 0.55
                    : 1
            )
            .padding(.top, 10)

        }
    }
}

struct LicenseConfigurationView: View {
    @Environment(\.appLanguage) private var language
    let message: String

    var body: some View {
        LicenseMessagePage<EmptyView>(
            icon: "gear.badge.xmark",
            title: language.text("license.configuration_title"),
            message: message,
            detail: language.text("license.configuration_detail")
        )
    }
}

struct LicenseBlockedView: View {
    @Environment(\.appLanguage) private var language
    @EnvironmentObject private var session: LicenseSessionController
    let message: String

    var body: some View {
        LicenseMessagePage(
            icon: "wifi.exclamationmark",
            title: language.text("license.unavailable_title"),
            message: message,
            detail: language.text("license.unavailable_detail")
        ) {
            Button(language.text("license.retry")) {
                Task { await session.retrySession() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(session.isWorking)

            Button(language.text("license.log_out"), role: .destructive) {
                session.logout()
            }
            .buttonStyle(.bordered)
        }
    }
}

private struct LicenseMessagePage<Actions: View>: View {
    let icon: String
    let title: String
    let message: String
    let detail: String
    let actions: Actions

    init(
        icon: String,
        title: String,
        message: String,
        detail: String,
        @ViewBuilder actions: () -> Actions
    ) {
        self.icon = icon
        self.title = title
        self.message = message
        self.detail = detail
        self.actions = actions()
    }

    var body: some View {
        ZStack {
            Color.clear.ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: icon)
                    .font(.system(size: 36, weight: .medium))
                    .foregroundStyle(AppTheme.accent)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(AppTheme.primaryText)
                Text(message)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(AppTheme.primaryText)
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundStyle(AppTheme.secondaryText)
                actions
            }
            .multilineTextAlignment(.center)
            .padding(28)
            .frame(maxWidth: 480)
        }
    }
}

private extension LicenseMessagePage where Actions == EmptyView {
    init(icon: String, title: String, message: String, detail: String) {
        self.init(icon: icon, title: title, message: message, detail: detail) {
            EmptyView()
        }
    }
}

struct RequiredContentUpdateView: View {
    @Environment(\.appLanguage) private var language
    @EnvironmentObject private var session: LicenseSessionController
    @EnvironmentObject private var updates: ContentUpdateController
    @EnvironmentObject private var store: PatchProjectStore
    let release: ContentReleaseManifest

    var body: some View {
        ZStack {
            Color.clear.ignoresSafeArea()
            GeometryReader { geometry in
                ScrollView {
                    VStack(spacing: 36) {
                        Spacer(minLength: 48)
                        Text("AIM CORE")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(Color.white)
                        releaseNotes
                        if let error = updates.errorMessage {
                            Text(error)
                                .font(.system(size: 13))
                                .foregroundStyle(.orange)
                                .multilineTextAlignment(.center)
                                .accessibilityLabel(language.text("license.update_error_accessibility", error))
                        }
                        installButton
                        Spacer(minLength: 48)
                    }
                    .padding(.horizontal, 24)
                    .frame(maxWidth: 430)
                    .frame(minHeight: geometry.size.height)
                    .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.hidden)
            }
        }
        .interactiveDismissDisabled()
        .preferredColorScheme(.dark)
        .task {
            await updates.checkForUpdates(session: session, store: store)
        }
    }

    private var descriptionLines: [String] {
        let lines = (release.description ?? "")
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.isEmpty ? [language.text("license.update_default_description")] : lines
    }

    private var releaseNotes: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                VitaProfileIcon(systemName: "doc.fill")
                Text(language.text("license.whats_new"))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Text("v\(release.version)")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(AppTheme.secondaryText)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 0.5)
                .padding(.leading, 60)

            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(descriptionLines.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Circle()
                            .fill(AppTheme.accent)
                            .frame(width: 6, height: 6)
                            .padding(.top, 5)
                            .accessibilityHidden(true)
                        Text(line)
                            .font(.system(size: 14))
                            .foregroundStyle(AppTheme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
        .background(
            Color.white.opacity(0.06),
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
    }

    private var installButton: some View {
        Button {
            Task {
                await updates.installRequired(session: session, store: store)
            }
        } label: {
            HStack(spacing: 10) {
                if updates.isInstalling {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: "square.and.arrow.down")
                }
                Text(updates.isInstalling ? language.text("license.installing") : language.text("license.download_install"))
            }
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 56)
            .background(AppTheme.accent, in: Capsule())
            .shadow(color: AppTheme.accent.opacity(0.45), radius: 18, y: 0)
        }
        .buttonStyle(.plain)
        .disabled(updates.isInstalling)
        .accessibilityHint(language.text("license.update_accessibility_hint"))
    }
}
