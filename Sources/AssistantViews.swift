import SwiftUI

private struct CaptionSurfaceOpacityKey: EnvironmentKey {
    static let defaultValue = 1.0
}

extension EnvironmentValues {
    var captionSurfaceOpacity: Double {
        get { self[CaptionSurfaceOpacityKey.self] }
        set { self[CaptionSurfaceOpacityKey.self] = newValue }
    }
}

private final class CustomAskState: ObservableObject {
    @Published var showing = false
    @Published var minutes: Int = max(1, min(180, UserDefaults.standard.integer(forKey: "assistant.customMinutes") == 0 ? 10 : UserDefaults.standard.integer(forKey: "assistant.customMinutes")))
    @Published var question = ""
}

struct AssistantButtons: View {
    @ObservedObject var model: AppModel
    @Environment(\.captionSurfaceOpacity) private var surfaceOpacity
    @StateObject private var customState = CustomAskState()
    var compact = false
    private let presetMinutes = [5, 10, 15, 30, 60]

    var body: some View {
        if compact {
            HStack(spacing: 6) {
                ForEach([AssistantAction.answer, .explain], id: \.self) { action in
                    actionButton(action, fullWidth: false)
                }
                customButton(fullWidth: false)
            }
        } else {
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    ForEach([AssistantAction.answer, .explain], id: \.self) { action in
                        actionButton(action, fullWidth: true)
                    }
                }
                customButton(fullWidth: true)
            }
        }
    }

    private func actionButton(_ action: AssistantAction, fullWidth: Bool) -> some View {
        Button { model.askAssistant(action) } label: {
            Label(action.title, systemImage: action.icon)
                .font(.system(size: compact ? 11 : 12, weight: .semibold))
                .lineLimit(1)
                .fixedSize(horizontal: !fullWidth, vertical: true)
                .frame(maxWidth: fullWidth ? .infinity : nil)
                .padding(.horizontal, compact ? 8 : 6)
                .padding(.vertical, compact ? 5 : 7)
                .foregroundStyle(Palette.accent)
                .background(Palette.accent.opacity((action == .answer ? 0.12 : 0.06) * surfaceOpacity), in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain).disabled(model.assistantBusy)
            .help(action == .answer ? "参考最近五分钟，逐个回答最近十五段里的问题" : "参考最近五分钟，解释最近十五段在讨论什么")
    }

    private func customButton(fullWidth: Bool) -> some View {
        Button { customState.showing.toggle() } label: {
            Label(AssistantAction.custom.title, systemImage: AssistantAction.custom.icon)
                .font(.system(size: compact ? 11 : 12, weight: .semibold))
                .lineLimit(1)
                .fixedSize(horizontal: !fullWidth, vertical: true)
                .frame(maxWidth: fullWidth ? .infinity : nil)
                .padding(.horizontal, compact ? 8 : 6)
                .padding(.vertical, compact ? 5 : 7)
                .foregroundStyle(Palette.accent)
                .background(Palette.accent.opacity(0.06 * surfaceOpacity), in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain).disabled(model.assistantBusy)
            .help("自选最近多少分钟的会议内容，并输入你想问的问题")
            .popover(isPresented: $customState.showing, arrowEdge: .top) {
                customAskPopover
            }
    }

    private var customAskPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("自由提问", systemImage: AssistantAction.custom.icon)
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                Spacer()
                Button { customState.showing = false } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.muted)
                }.buttonStyle(.plain)
            }
            VStack(alignment: .leading, spacing: 7) {
                Text("参考范围：距现在最近 \(customState.minutes) 分钟")
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.muted)
                HStack(spacing: 5) {
                    ForEach(presetMinutes, id: \.self) { m in
                        Button("\(m)分钟") {
                            customState.minutes = m
                            UserDefaults.standard.set(m, forKey: "assistant.customMinutes")
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: customState.minutes == m ? .semibold : .regular))
                        .foregroundStyle(customState.minutes == m ? Palette.accent : Palette.muted)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(customState.minutes == m ? Palette.accent.opacity(0.12) : Palette.canvas, in: RoundedRectangle(cornerRadius: 6))
                    }
                    Spacer(minLength: 4)
                    Stepper("", value: Binding(get: { customState.minutes }, set: {
                        customState.minutes = min(180, max(1, $0))
                        UserDefaults.standard.set(customState.minutes, forKey: "assistant.customMinutes")
                    }), in: 1...180).labelsHidden().controlSize(.small)
                }
            }
            TextField("输入你想问的问题（例如：总结刚才的重点）", text: $customState.question)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
                .onSubmit { submitCustomQuestion() }
            HStack {
                Spacer()
                Button("取消") { customState.showing = false }.controlSize(.small)
                Button("提问") { submitCustomQuestion() }
                    .buttonStyle(.borderedProminent).tint(Palette.accent).controlSize(.small)
                    .disabled(customState.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.assistantBusy)
            }
        }
        .padding(14).frame(width: 340)
        .background(.white).foregroundStyle(Palette.ink).preferredColorScheme(.light)
    }

    private func submitCustomQuestion() {
        let q = customState.question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !model.assistantBusy else { return }
        let minutes = customState.minutes
        UserDefaults.standard.set(minutes, forKey: "assistant.customMinutes")
        customState.showing = false
        customState.question = ""
        model.askCustomAssistant(minutes: minutes, question: q)
    }
}

final class AssistantPresentation: ObservableObject {
    @Published var reply: AssistantReply?
}

struct AssistantReplyRegion: View {
    @ObservedObject var presentation: AssistantPresentation
    var compact = false

    var body: some View {
        if let reply = presentation.reply {
            AssistantReplyCard(reply: reply, compact: compact) { presentation.reply = nil }
                .id(reply.id)
                .padding(compact ? 8 : 0)
        }
    }
}

private final class AssistantCardState: ObservableObject {
    @Published var showsReasoning = false
}

private struct AssistantReplyCard: View {
    @Environment(\.captionSurfaceOpacity) private var surfaceOpacity
    @StateObject private var cardState = AssistantCardState()
    var reply: AssistantReply
    var compact = false
    var dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: reply.action.icon)
                Text(reply.action.title).fontWeight(.semibold)
                if reply.state == .waiting { ProgressView().controlSize(.mini) }
                Spacer()
                Button(action: dismiss) { Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.muted) }
                    .buttonStyle(.plain).accessibilityLabel("关闭问答")
            }.font(.system(size: 12)).foregroundStyle(Palette.accent)
            if let reasoning = reply.reasoning, !reasoning.isEmpty {
                Button {
                    cardState.showsReasoning.toggle()
                } label: {
                    Label("思考过程", systemImage: cardState.showsReasoning ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11)).foregroundStyle(Palette.accent)
                }.buttonStyle(.plain)
                if cardState.showsReasoning {
                    ScrollView {
                        Text(reasoning).font(.system(size: 12)).foregroundStyle(Palette.muted)
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(height: compact ? 55 : 100)
                }
            }
            if reply.text.count > (compact ? 85 : 140) {
                ScrollView { replyText }.frame(height: compact ? 76 : 116)
            } else {
                replyText
            }
        }
        .padding(compact ? 9 : 13)
        .background(.white.opacity(surfaceOpacity), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.accent.opacity(0.18 * surfaceOpacity)))
    }

    private var replyText: some View {
        Text(reply.text).font(.system(size: compact ? 13 : 14))
            .lineSpacing(3).foregroundStyle(reply.state == .ready ? Palette.ink : Palette.muted)
            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private final class AssistantSettingsForm: ObservableObject {
    @Published var draft = AssistantSettings()
    @Published var key = ""
    @Published var feedback = ""
    @Published var saving = false
    @Published var savedAccount: String?
    @Published var checkingKey = false
    @Published var keyStatus = ""
    var keyLookup: Task<Void, Never>?
}

struct AssistantSettingsView: View {
    @ObservedObject var model: AppModel
    @StateObject private var form = AssistantSettingsForm()

    var body: some View {
        ScrollView(showsIndicators: false) {
            SoftCard {
                VStack(alignment: .leading, spacing: 16) {
                    Label("会议助手接口", systemImage: "bubble.left.and.bubble.right").font(.system(size: 17, weight: .semibold))
                    Text("点击按钮时，助手参考最近五分钟的对话，回答或解释最近十五段内容。电脑和手机共用此接口。")
                        .font(.system(size: 12)).foregroundStyle(Palette.muted)
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                        GridRow {
                            Text("API 地址")
                            TextField("https://服务商地址/v1", text: $form.draft.baseURL).accessibilityLabel("问答 API 地址")
                        }
                        GridRow {
                            Text("模型名称")
                            TextField("输入对话模型名称", text: $form.draft.model).accessibilityLabel("问答模型名称")
                        }
                        GridRow {
                            Text("API Key")
                            VStack(alignment: .leading, spacing: 5) {
                                RevealableKeyField(placeholder: form.savedAccount == nil ? "输入 API Key" : "********（已保存，输入可替换）", text: $form.key)
                                    .accessibilityLabel("问答 API Key")
                                if form.checkingKey {
                                    Text("正在检查已保存的密钥…").font(.system(size: 10)).foregroundStyle(Palette.muted)
                                } else if form.savedAccount != nil && form.key.isEmpty {
                                    Label("此接口的密钥已保存在钥匙串", systemImage: "checkmark.shield")
                                        .font(.system(size: 10)).foregroundStyle(Palette.mint)
                                } else if !form.keyStatus.isEmpty {
                                    HStack {
                                        Text(form.keyStatus)
                                        Button("重新检查") { checkSavedKey() }.buttonStyle(.plain).foregroundStyle(Palette.accent)
                                    }.font(.system(size: 10)).foregroundStyle(Palette.muted)
                                }
                            }
                        }
                        GridRow {
                            Text("思考强度")
                            Picker("思考强度", selection: $form.draft.effort) {
                                ForEach(AssistantSettings.Effort.allCases, id: \.self) { Text($0.title).tag($0) }
                            }.labelsHidden().accessibilityLabel("思考强度")
                        }
                        GridRow {
                            Text("回复句数")
                            Picker("最多回复", selection: $form.draft.sentences) {
                                ForEach(1...3, id: \.self) { Text("\($0) 句").tag($0) }
                            }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 240).accessibilityLabel("回复句数，回答按每题，解释按整段")
                        }
                    }.textFieldStyle(.roundedBorder)
                    Toggle("使用 max_completion_tokens 参数", isOn: $form.draft.modernTokenLimit)
                    Text("「帮我回答」用提问语言作答，并附目标语言译文，两部分各按所选句数回复。「解释刚才」整段按所选句数回复。思考内容单独折叠。")
                        .font(.system(size: 11)).foregroundStyle(Palette.muted)
                    HStack {
                        Button("保存问答设置", action: save).buttonStyle(.borderedProminent).tint(Palette.accent).disabled(form.saving)
                        if !form.feedback.isEmpty { Text(form.feedback).font(.system(size: 12)).foregroundStyle(Palette.muted) }
                    }
                }.foregroundStyle(Palette.ink)
            }.padding(26)
        }.onAppear { form.draft = model.assistantSettings; checkSavedKey() }
            .onChange(of: form.draft.baseURL) { checkSavedKey() }
            .onDisappear { form.keyLookup?.cancel() }
    }

    private func checkSavedKey() {
        form.keyLookup?.cancel()
        form.savedAccount = nil
        form.keyStatus = ""
        guard let account = try? form.draft.keyAccountForEndpoint() else { form.checkingKey = false; return }
        form.checkingKey = true
        form.keyLookup = Task {
            let result = await Task.detached { Result { try SecretStore.contains(account) } }.value
            guard !Task.isCancelled, (try? form.draft.keyAccountForEndpoint()) == account else { return }
            form.checkingKey = false
            switch result {
            case .success(let exists):
                form.savedAccount = exists ? account : nil
                form.keyStatus = exists ? "" : "此接口尚未保存密钥，本机免密接口可留空。"
            case .failure:
                form.keyStatus = "暂未确认已保存的密钥，可重新检查。"
            }
        }
    }

    private func save() {
        var configuration = form.draft
        configuration.baseURL = configuration.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        configuration.model = configuration.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard configuration.configured else { form.feedback = "请填写 API 地址和模型名称。"; return }
        let newKey = form.key.trimmingCharacters(in: .whitespacesAndNewlines)
        form.saving = true
        Task {
            defer { form.saving = false }
            do {
                let account = try configuration.keyAccountForEndpoint()
                if !newKey.isEmpty { try await Task.detached { try SecretStore.write(newKey, account: account) }.value }
                try configuration.save()
                model.assistantSettings = configuration
                form.draft = configuration
                form.key = ""
                form.feedback = "已保存。"
                checkSavedKey()
            } catch { form.feedback = error.localizedDescription }
        }
    }
}
