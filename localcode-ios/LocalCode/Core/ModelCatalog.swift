import Foundation

/// One model the user can pick, named the way the website names it.
struct ModelOption: Identifiable, Hashable {
    let providerID: String
    let modelID: String
    let name: String
    let group: String
    let detail: String

    var id: String { key }
    var key: String { "\(providerID)/\(modelID)" }
    /// Only ChatGPT models take a reasoning effort.
    var hasEffort: Bool { providerID == "openai" }
}

struct Effort: Identifiable, Hashable {
    let id: String
    let name: String
    let detail: String

    static let all: [Effort] = [
        Effort(id: "low", name: "Low", detail: "Fastest answers"),
        Effort(id: "medium", name: "Medium", detail: "Balanced, the default"),
        Effort(id: "high", name: "High", detail: "Thinks longer on harder tasks"),
        Effort(id: "xhigh", name: "Extra high", detail: "Thinks the longest, for the hardest tasks"),
    ]

    static func named(_ id: String) -> Effort { all.first { $0.id == id } ?? all[1] }
}

enum ModelCatalog {
    static let engineID = "opencode"

    static let chatGPTOrder = [
        "gpt-6.3-astra", "gpt-6.2-astra", "gpt-6.1-astra", "gpt-6.2-sol", "gpt-6.1-sol", "gpt-6.1-terra",
        "gpt-6-astra", "gpt-6-sol", "gpt-6-luna", "gpt-5.6-sol", "gpt-5.6-terra", "gpt-5.6-luna",
    ]
    static let featuredChatGPT = ["gpt-6.3-astra", "gpt-6.2-sol"]

    private static let ownNames = [
        "anthropic": "Claude",
        "openai": "ChatGPT",
        "google": "Gemini",
        "openrouter": "OpenRouter",
    ]

    private static let modelDetails = [
        "gpt-6.3-astra": "OpenAI's strongest model, for hard problems",
        "gpt-6.2-sol": "Fast and strong, for most tasks",
        "gpt-6.2-astra": "Very strong, for hard problems",
        "gpt-6.1-sol": "Fast and strong, for most tasks",
    ]
    private static let familyDetails = [
        "astra": "Strong, for hard problems",
        "sol": "Fast and strong, for most tasks",
        "terra": "Balanced speed and quality",
        "luna": "Lightest and fastest, for quick tasks",
    ]

    /// Builds the model list: Local Code's own models first, then the user's connected accounts.
    static func options(from response: ProvidersResponse, configModel: String?) -> [ModelOption] {
        var out: [ModelOption] = []
        let sorted = response.providers.sorted { (ownNames[$0.id] == nil ? 0 : 1) < (ownNames[$1.id] == nil ? 0 : 1) }
        for provider in sorted {
            for model in shownModels(provider, response: response, configModel: configModel) {
                out.append(option(provider: provider, model: model))
            }
        }
        return out
    }

    private static func shownModels(_ p: Provider, response: ProvidersResponse, configModel: String?) -> [ProviderModel] {
        let models = Array(p.models.values)
        switch p.id {
        case engineID:
            // Every engine model would read "Local Code 3", so only the recommended one is shown.
            let preferred = [configModel?.hasPrefix(engineID + "/") == true ? String(configModel!.dropFirst(engineID.count + 1)) : nil,
                             response.defaults[engineID]].compactMap { $0 }
            if let id = preferred.first(where: { p.models[$0] != nil }), let m = p.models[id] { return [m] }
            return models.sorted { $0.id < $1.id }.prefix(1).map { $0 }
        case "lc2":
            let rest = models.filter { $0.id != "fast" }
            if let id = response.defaults["lc2"], let m = rest.first(where: { $0.id == id }) { return [m] }
            return rest.sorted { $0.id < $1.id }.prefix(1).map { $0 }
        case "openai":
            let picked = chatGPTOrder.compactMap { p.models[$0] }
            if !picked.isEmpty { return picked }
            let families = models.filter { $0.id.range(of: #"^gpt-\d+(\.\d+)?-(sol|astra|terra|luna)$"#, options: .regularExpression) != nil }
                .sorted { $0.id.compare($1.id, options: .numeric) == .orderedDescending }
            return families.isEmpty ? models.sorted { $0.id < $1.id } : families
        default:
            return models.sorted { ($0.name ?? $0.id) < ($1.name ?? $1.id) }
        }
    }

    private static func option(provider p: Provider, model m: ProviderModel) -> ModelOption {
        let raw = m.name ?? m.id
        switch p.id {
        case engineID:
            return ModelOption(providerID: p.id, modelID: m.id, name: "Local Code 3", group: "Local Code",
                               detail: "Free, for everyday work and code")
        case "lc2":
            return ModelOption(providerID: p.id, modelID: m.id, name: "Local Code 2", group: "Local Code",
                               detail: "Free, for long texts")
        default:
            let group = ownNames[p.id] ?? p.name ?? p.id
            return ModelOption(providerID: p.id, modelID: m.id, name: raw, group: group,
                               detail: detail(for: m.id) ?? group)
        }
    }

    private static func detail(for id: String) -> String? {
        if let d = modelDetails[id] { return d }
        for (family, d) in familyDetails where id.hasSuffix("-" + family) { return d }
        return nil
    }

    /// The short list on top of the model sheet.
    static func featured(_ all: [ModelOption], selected: ModelOption?) -> [ModelOption] {
        var out: [ModelOption] = []
        if let lc3 = all.first(where: { $0.providerID == engineID }) { out.append(lc3) }
        for id in featuredChatGPT {
            if let m = all.first(where: { $0.key == "openai/" + id }) { out.append(m) }
        }
        if let s = selected, !out.contains(s) { out.append(s) }
        return out
    }

    static func defaultModel(_ all: [ModelOption], configModel: String?, defaults: [String: String]) -> ModelOption? {
        if let c = configModel, let m = all.first(where: { $0.key == c }) { return m }
        if let d = defaults[engineID], let m = all.first(where: { $0.key == engineID + "/" + d }) { return m }
        return all.first
    }
}
