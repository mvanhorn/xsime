import Foundation

/// A service's built-in AI: the base URL its requests go to. Which model answers is the
/// service's choice; the client neither knows nor shows it.
public struct ServiceAIOffer: Equatable, Sendable {
    public var baseURL: String
    public init(baseURL: String) { self.baseURL = baseURL }
}

/// Requests the account may make today, and how many are left. The day is the service's.
public struct ServiceAIAllowance: Equatable, Sendable {
    public var limit: Int
    public var remaining: Int
    public init(limit: Int, remaining: Int) { self.limit = limit; self.remaining = remaining }
}

/// The signed-in service's built-in AI, kept in the provider list next to the user's own
/// providers. It has no API key: requests carry the account's access token instead.
public enum BuiltInAI {
    public static let providerID = UUID(uuidString: "58494D45-0A1A-4B1D-8E00-000000000001")!
    /// The model name every request carries. The service answers it with the model it has
    /// chosen for its site, so the real model is never stored, shown or picked on the device.
    public static let model = "xsime-ai"

    /// The provider entry for an offer.
    public static func provider(for offer: ServiceAIOffer, name: String) -> ProviderConfiguration {
        ProviderConfiguration(id: providerID, name: name, baseURL: offer.baseURL, model: model)
    }

    /// Brings a provider list in line with what the service offers now. Returns true when the
    /// list changed. A consent given to the old address does not carry over to a new one.
    @discardableResult
    public static func sync(offer: ServiceAIOffer?, name: String, providers: inout [ProviderConfiguration],
                            selected: inout UUID?, consents: inout [String]) -> Bool {
        let index = providers.firstIndex { $0.id == providerID }
        let old = index.map { providers[$0] }
        guard let offer else {
            guard let index, let old else { return false }
            providers.remove(at: index)
            consents.removeAll { $0 == old.consentIdentity }
            if selected == providerID { selected = providers.first?.id }
            return true
        }
        let next = provider(for: offer, name: name)
        if next == old { return false }
        if let index, let old {
            providers[index] = next
            if old.consentIdentity != next.consentIdentity { consents.removeAll { $0 == old.consentIdentity } }
        } else {
            providers.append(next)
            if selected == nil { selected = providerID }
        }
        return true
    }

    /// What to tell the user when a built-in AI request fails with this HTTP status.
    public static func message(status: Int, chinese: Bool) -> String? {
        func pick(_ zh: String, _ en: String) -> String { chinese ? zh : en }
        switch status {
        case 401: return pick("登录已失效，请在 App 里重新登录", "Signed out. Sign in again in the app")
        case 403: return pick("犀术AI 暂未开放，可改用自己的 AI 服务", "XSIME AI is not available. Use your own AI service")
        case 429: return pick("犀术AI 今天的次数已用完，或请求太频繁；可稍后再试或改用自己的 AI 服务",
                              "XSIME AI allowance for today is used up, or too many requests. Try later or use your own AI service")
        case 502, 503: return pick("犀术AI 暂时不可用，请稍后再试", "XSIME AI is unavailable right now. Try again shortly")
        default: return nil
        }
    }
}
