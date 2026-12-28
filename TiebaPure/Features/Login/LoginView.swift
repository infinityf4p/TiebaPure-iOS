import SwiftUI

struct LoginView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSize
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var method: BaiduLoginMethod = .account
    @State private var webSessionID = UUID()
    @State private var errorMessage: String?
    @State private var needsNewSession = false
    @State private var isValidating = false
    @State private var validationTask: Task<Void, Never>?

    private var compactHeader: Bool {
        verticalSize == .compact || textSize.isAccessibilitySize
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Picker("登录方式", selection: selectedMethod) {
                    Text("账号登录").tag(BaiduLoginMethod.account)
                    Text("扫码登录").tag(BaiduLoginMethod.qrCode)
                }
                .pickerStyle(.segmented)

                if method == .qrCode && compactHeader {
                    Button(action: restart) {
                        Label("刷新二维码", systemImage: "arrow.clockwise")
                            .labelStyle(.iconOnly)
                            .font(.title3)
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, compactHeader ? 2 : 8)
            .disabled(isValidating)

            if method == .qrCode && !compactHeader {
                HStack(spacing: 12) {
                    Text("用另一台设备的百度 App 扫码")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button("刷新二维码", action: restart)
                        .font(.subheadline)
                        .frame(minHeight: 44)
                        .layoutPriority(1)
                        .disabled(isValidating)
                }
                .padding(.horizontal)
            }
            Divider()
            loginPage(session: webSessionID)
        }
        .ignoresSafeArea(.keyboard)
        .alert("登录失败", isPresented: isShowingError) {
            Button("重新登录", action: restart)
            if method == .qrCode {
                Button("改用账号登录") { selectedMethod.wrappedValue = .account }
            }
            if needsNewSession {
                Button("关闭", role: .cancel) { dismiss() }
            } else {
                Button("取消", role: .cancel) { errorMessage = nil }
            }
        } message: {
            Text(errorMessage ?? "")
        }
        .onDisappear {
            LoginDiagnostics.record("loginViewDisappeared validationTaskCancelled=true")
            validationTask?.cancel()
            validationTask = nil
        }
    }

    private var selectedMethod: Binding<BaiduLoginMethod> {
        Binding(get: { method }, set: { value in
            guard value != method, !isValidating else { return }
            method = value
            restart()
        })
    }

    private func restart() {
        validationTask?.cancel()
        errorMessage = nil
        needsNewSession = false
        // Replacing the WebView also replaces its non-persistent data store.
        webSessionID = UUID()
    }

    private func loginPage(session: UUID) -> some View {
        ZStack {
            LoginWebView(method: method) { cookies in
                guard session == webSessionID, !isValidating else { return }
                isValidating = true
                LoginDiagnostics.record("cookiesReady validationTaskStarting")
                validationTask?.cancel()
                validationTask = Task {
                    await validate(cookies)
                }
            } onError: { error in
                LoginDiagnostics.record(
                    "loginViewError errorType=\(String(reflecting: type(of: error)))"
                )
                guard session == webSessionID, !isValidating else { return }
                needsNewSession = (error as? AuthSessionError) == .missingRequiredCookies
                errorMessage = ReaderErrorMessage.message(for: error)
            }
            .id(session)
            .allowsHitTesting(!isValidating)

            if isValidating {
                ProgressView()
                    .controlSize(.large)
                    .padding(20)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: TiebaPureTheme.Radius.card))
                    .accessibilityLabel("正在验证登录")
            }
        }
    }

    private var isShowingError: Binding<Bool> {
        Binding {
            errorMessage != nil
        } set: { isShowing in
            if isShowing == false {
                errorMessage = nil
            }
        }
    }

    @MainActor
    private func validate(_ cookies: BaiduCookies) async {
        LoginDiagnostics.record("apiValidationStarted")
        defer { isValidating = false }

        do {
            try Task.checkCancellation()
            let account = try await environment.api.validateLogin(cookies: cookies)
            LoginDiagnostics.record("apiValidationSucceeded accountStoreSaveStarting")
            try Task.checkCancellation()
            try await environment.accountStore.save(account)
            LoginDiagnostics.record("accountStoreSaveSucceeded")
        } catch is CancellationError {
            LoginDiagnostics.record("apiValidationCancelled")
            return
        } catch {
            guard !Task.isCancelled else { return }
            needsNewSession = true
            LoginDiagnostics.record(
                "apiValidationFailed errorType=\(String(reflecting: type(of: error)))"
            )
            errorMessage = ReaderErrorMessage.message(for: error)
        }
    }
}
