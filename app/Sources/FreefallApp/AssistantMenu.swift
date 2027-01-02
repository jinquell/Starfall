import AppKit
import FreefallCore
import SwiftUI

/// The widget's model menu: what this Mac can use now, without a settings page.
enum AssistantMenu {
    struct Choice {
        let title: String
        let mark: ModelMark
        let chosen: Bool
        var includesModels = false
        let pick: () -> Void
    }

    static let claudeModels = [("", "Claude"), ("haiku", "Claude Haiku"), ("sonnet", "Claude Sonnet"), ("opus", "Claude Opus")]

    static func currentName(_ state: AppState) -> String {
        if state.claudeWidget {
            return claudeModels.first { $0.0 == state.claudeModel }?.1 ?? "Claude " + state.claudeModel
        }
        let name = ModelMark.name(provider: state.provider, claudeWidget: false)
        let model = state.useChatGPTPlan
            ? (state.model == "default" ? chatgptDefault(state) : state.chatgptModels.first { $0.id == state.model }?.name ?? state.model)
            : state.model
        return model.isEmpty || model == "default" ? name : name + " · " + model
    }

    static func choices(_ state: AppState) -> [[Choice]] {
        let claude = claudeModels.map { id, title in
            Choice(title: title + " · " + sfText(id == "" ? "Plan default" : id == "haiku" ? "Fast" : id == "sonnet" ? "Balanced" : "Most capable"),
                   mark: .claude, chosen: state.claudeWidget && state.claudeModel == id) {
                state.claudeModel = id
                state.claudeWidget = true
            }
        }
        let others = BrainLaunch.providers.compactMap { p -> Choice? in
            let current = !state.claudeWidget && state.provider == p.name
            var model = state.provider == p.name ? state.model : ModelChoice.preselectedModel(provider: p.name)
            if p.scripted { return nil }
            if p.name == "Local" {
                guard state.provider == p.name || state.localModel != nil else { return nil }
                if state.provider != p.name, let pulled = state.localModel { model = pulled }
            } else if p.name == ChatGPTPlan.providerName {
                guard current || state.provider == p.name || state.chatgptSignIn.usable else { return nil }
            } else if let account = p.keyAccount, !state.keyIsSaved(account) { return nil }
            if p.name == ChatGPTPlan.providerName {  // its other models: `chatgptModels` below
                return Choice(title: "ChatGPT · " + chatgptDefault(state), mark: .chatgpt, chosen: current && model == "default", includesModels: true) {
                    state.useChatGPT(model: "default")
                }
            }
            let name = p.name
            return Choice(title: model == "default" ? name : name + " · " + model,
                          mark: ModelMark(provider: p.name, claudeWidget: false), chosen: current) {
                state.providerPickedForMe = false
                state.claudeWidget = false
                guard state.provider != p.name else { return }
                (state.provider, state.model) = (p.name, model)
                state.brainSettingsChanged()
            }
        }
        return [claude, others]
    }

    /// "Default", with the model it stands for when that is known.
    static func chatgptDefault(_ state: AppState) -> String {
        sfText("Default") + (ChatGPTPlan.defaultModel(of: state.chatgptModels).map { " (" + $0.name + ")" } ?? "")
    }

    /// The ChatGPT account's own models, under one entry of the menu.
    static func chatgptModels(_ state: AppState) -> [Choice] {
        let on = !state.claudeWidget && state.useChatGPTPlan
        guard on || state.chatgptSignIn.usable else { return [] }
        return state.chatgptModels.map { m in
            Choice(title: m.name, mark: .chatgpt, chosen: on && state.model == m.id) { state.useChatGPT(model: m.id) }
        }
    }

    struct Row {
        let title: String
        var mark: ModelMark? = nil
        var symbol = "slider.horizontal.3"
        var chosen = false
        var separator = false
        let pick: () -> Void
    }

    static func rows(_ state: AppState, settings: @escaping () -> Void) -> [Row] {
        var result = [Row]()
        for group in choices(state) where !group.isEmpty {
            for (i, c) in group.enumerated() {
                result.append(Row(title: c.title, mark: c.mark, chosen: c.chosen,
                                  separator: i == 0 && !result.isEmpty, pick: c.pick))
                if c.includesModels {
                    let models = chatgptModels(state)
                    if !state.claudeWidget, state.useChatGPTPlan, state.model != "default",
                       !models.contains(where: \.chosen) {
                        result.append(Row(title: state.model, mark: .chatgpt, chosen: true, pick: {}))
                    }
                    for m in models {
                        result.append(Row(title: m.title, mark: m.mark, chosen: m.chosen, pick: m.pick))
                    }
                }
            }
        }
        let count = result.count
        if state.chatgptSignIn.canSignIn {
            result.append(Row(title: sfText("Continue with ChatGPT"), symbol: "person.crop.circle", separator: true) { state.signInToChatGPT() })
        } else if !state.claudeWidget, state.useChatGPTPlan {
            result.append(Row(title: sfText("Manage usage"), symbol: "chart.bar", separator: true) { NSWorkspace.shared.open(ChatGPTPlan.usagePage) })
        }
        result.append(Row(title: sfText("More models…"), separator: result.count == count) {
            state.focusModelSettings()
            settings()
        })
        return result
    }

    /// Finds a local model and the ChatGPT sign-in for the next time the menu opens.
    static func refresh(_ state: AppState) {
        guard state.manualStep == nil else { return }
        if state.chatgptSignIn.usable { state.refreshChatGPTModels() }
        else if state.chatgptSigningIn == .idle { state.checkChatGPTPlan { [weak state] in if state?.chatgptSignIn.usable == true { state?.refreshChatGPTModels() } } }
        AppState.pulledOllamaModels(baseURL: state.localBaseURL) { pulled in
            DispatchQueue.main.async { (state.localModel, state.localModels) = (ModelChoice.visionModel(pulled), ModelChoice.visionModels(pulled)) }
        }
    }
}
