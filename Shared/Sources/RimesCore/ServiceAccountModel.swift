import Foundation

/// Accounts are optional and not yet announced. Until the official service opens the entry
/// points are shown only in debug builds, or when this default is set by hand.
public enum ServiceFeature {
    public static let defaultsKey = "ServiceAccountsEnabled"
    /// A development override of the service address (a local stand-in). Unset in normal use.
    public static let addressKey = "ServiceAccountAddress"

    public static func isEnabled(defaults: UserDefaults = .standard) -> Bool {
        #if DEBUG
        return true
        #else
        return defaults.bool(forKey: defaultsKey)
        #endif
    }

    public static func address(defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: addressKey).flatMap { $0.isEmpty ? nil : $0 } ?? ServiceClient.officialAddress
    }
}

/// Drives the service and account screen on every Apple platform. Views only render this.
@MainActor
public final class ServiceAccountModel: ObservableObject {
    public enum Phase: Equatable {
        case signedOut
        /// The sign-in page is open in the browser.
        case signingIn
        case signedIn
    }

    /// Opens the sign-in page and returns the address it answers with. `scheme` is the one
    /// the answer comes back on. Throws `ServiceError.signInCancelled` when the user closes it.
    public typealias Browser = @MainActor (_ page: URL, _ scheme: String) async throws -> URL

    @Published public private(set) var phase: Phase = .signedOut
    @Published public private(set) var busy = false
    @Published public private(set) var error: ServiceError?
    @Published public private(set) var credentials: ServiceCredentials?
    /// The service's built-in AI, when it has one, and today's allowance.
    @Published public private(set) var ai: ServiceAIOffer?
    @Published public private(set) var aiAllowance: ServiceAIAllowance?
    /// True once the service has been asked what it offers in this session.
    @Published public private(set) var aiChecked = false

    public let address: String
    private let account: ServiceAccount
    private let deviceName: String?

    /// `deviceName` is sent at sign-in so the account's owner can tell its devices apart; nil sends none.
    public init(account: ServiceAccount, address: String = ServiceFeature.address(), deviceName: String?) {
        self.account = account
        self.address = address
        self.deviceName = deviceName
    }

    /// Where the account itself (its password) is managed, in a browser.
    public var accountPage: URL? {
        try? ServiceClient(address: credentials?.address ?? address).accountPage
    }

    /// Runs one user action, recording its error and clearing the session when it has ended.
    private func run(_ action: () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        error = nil
        do {
            try await action()
        } catch let failure as ServiceError {
            // Closing the sign-in page is a choice, not something to report.
            if failure != .signInCancelled { error = failure }
            if failure.isUnauthorized, await account.credentials() == nil { showSignedOut() }
        } catch {
            self.error = ServiceError(status: 0, code: "network", message: error.localizedDescription)
        }
        busy = false
    }

    private func showSignedOut() {
        credentials = nil
        ai = nil
        aiAllowance = nil
        aiChecked = true
        phase = .signedOut
    }

    /// Shows the stored session, if any, and refreshes it from the service.
    public func load() async {
        guard let stored = await account.credentials() else {
            showSignedOut()
            return
        }
        credentials = stored
        phase = .signedIn
        await refresh()
    }

    /// Asks the service what it offers this account now. While it cannot be reached, what was
    /// known before stays as it is.
    public func refresh() async {
        await run {
            let status = try await account.aiStatus()
            credentials = await account.credentials()
            ai = status.offer
            aiAllowance = status.allowance
            aiChecked = true
        }
    }

    /// Signs in through the service's own page: the password is typed there, never here.
    public func signIn(browser: Browser) async {
        await run {
            let request = try await account.beginSignIn(address: address)
            phase = .signingIn
            defer { if phase == .signingIn { phase = .signedOut } }
            let callback = try await browser(request.url, ServiceClient.callbackScheme)
            credentials = try await account.completeSignIn(request, callback: callback, deviceName: deviceName)
            phase = .signedIn
        }
        if phase == .signedIn { await refresh() }
    }

    public func signOut() async {
        await run { await account.signOut() }
        showSignedOut()
    }
}

public enum ServiceText {
    /// A message for the user. The service's own messages are not shown: they are in one language only.
    public static func message(for error: ServiceError, chinese: Bool) -> String {
        func pick(_ zh: String, _ en: String) -> String { chinese ? zh : en }
        switch error.code {
        case "invalid_address": return pick("服务地址需要是 HTTPS 地址。", "The service address must be an HTTPS address.")
        case "bad_response": return pick("服务返回了无法识别的内容。", "The service sent an unexpected response.")
        case "sign_in_cancelled": return pick("已取消登录。", "Sign-in was cancelled.")
        case "sign_in_mismatch": return pick("登录页返回的内容与这次登录不符，已停止。请重新登录。", "The sign-in page answered for a different request. Sign in again.")
        case "account_client_unknown": return pick("这个服务还不接受本应用登录。", "This service does not accept sign-ins from this app yet.")
        case "account_grant_invalid": return pick("这次登录已过期或已用过，请重新登录。", "This sign-in has expired or was already used. Sign in again.")
        case "account_rate_limited": return pick("请求太频繁，请稍后再试。", "Too many requests. Try again later.")
        case "service_unavailable": return pick("这个服务暂未开放账号功能。", "This service does not offer accounts right now.")
        case "account_token_invalid", "signed_out": return pick("登录已失效，请重新登录。", "You have been signed out. Sign in again.")
        case "network": return pick("无法连接服务：", "Could not reach the service: ") + error.message
        default: return pick("操作失败（\(error.code)）。", "Something went wrong (\(error.code)).")
        }
    }
}
