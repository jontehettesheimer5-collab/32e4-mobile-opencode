import Foundation
import OpenCodeKit

/// Local Code's model names, short descriptions and the few models the model sheet shows first.
/// The web app uses the same names and order. This fork's product text stays English.
enum LocalCodeModels {
    /// The strongest models, shown on the first page of the model sheet after Local Code 3.
    static let featuredOpenAIModelIDs = ["gpt-6.3-astra", "gpt-6.2-sol"]

    private static let descriptions: [String: String] = [
        "gpt-6.3-astra": "OpenAI's strongest model, for hard problems",
        "gpt-6.2-sol": "Fast and strong, for most tasks",
    ]

    private static let familyDescriptions: [String: String] = [
        "astra": "Strong, for hard problems",
        "sol": "Fast and strong, for most tasks",
        "terra": "Balanced speed and quality",
        "luna": "Lightest and fastest, for quick tasks",
    ]

    static func isLocalCode3(_ option: ModelSelectionOption) -> Bool {
        option.providerID == "opencode" && option.modelID.hasPrefix("deepseek")
    }

    static func name(_ option: ModelSelectionOption) -> String {
        if isLocalCode3(option) { return "Local Code 3" }
        if option.providerID == "lc2" { return "Local Code 2" }
        return option.modelLabel
    }

    static func detail(_ option: ModelSelectionOption) -> String? {
        if isLocalCode3(option) { return "Free, for everyday work and code" }
        if option.providerID == "lc2" { return "Free, for long texts" }
        if let text = descriptions[option.modelID] { return text }
        let family = option.modelID.split(separator: "-").last.map(String.init) ?? ""
        return familyDescriptions[family]
    }

    /// Local Code 3, then the strongest ChatGPT models the server offers, then the current choice.
    static func featured(
        in options: [ModelSelectionOption],
        selected: ModelSelectionOption?
    ) -> [ModelSelectionOption] {
        var out: [ModelSelectionOption] = []
        if let localCode = options.first(where: isLocalCode3) ?? options.first(where: { $0.providerID == "opencode" }) {
            out.append(localCode)
        }
        for id in featuredOpenAIModelIDs {
            if let model = options.first(where: { $0.providerID == "openai" && $0.modelID == id }) {
                out.append(model)
            }
        }
        if out.isEmpty { out = Array(options.prefix(3)) }
        if let selected, !out.contains(selected) { out.append(selected) }
        return out
    }

    /// The effort names OpenAI uses.
    static func effortName(_ variant: String) -> String? {
        switch variant.lowercased() {
        case "none": "None"
        case "minimal": "Minimal"
        case "low": "Low"
        case "medium": "Medium"
        case "high": "High"
        case "xhigh": "Extra high"
        case "max": "Max"
        default: nil
        }
    }
}
