import AppKit
import SwiftUI

struct GuideButton: View {
    let model: AppModel
    let topic: GuideTopic

    var body: some View {
        Button { model.openGuide(topic) } label: {
            Label(topic == .speech ? "播报配置教程" : "图文开通教程", systemImage: "book")
                .font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.accent)
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(Palette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(InteractiveButtonStyle(cornerRadius: 7))
    }
}

private struct GuideIllustration: Identifiable {
    let name: String
    let title: String
    let image: NSImage
    var id: String { name }
}

private final class GuidePreviewState: ObservableObject {
    @Published var illustration: GuideIllustration?
}

struct GuideFloatingView: View {
    @ObservedObject var model: AppModel
    @StateObject private var preview = GuidePreviewState()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    Picker("教程章节", selection: $model.guideTopic) {
                        ForEach(GuideTopic.allCases) { Text($0.title).tag($0) }
                    }.labelsHidden().pickerStyle(.segmented).controlSize(.small)
                        .frame(width: 245)
                    Menu {
                        ForEach(GuideTopic.allCases) { topic in
                            Button { model.guideTopic = topic } label: {
                                if model.guideTopic == topic { Label(topic.title, systemImage: "checkmark") }
                                else { Text(topic.title) }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(model.guideTopic.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.ink)
                            Image(systemName: "chevron.down").font(.system(size: 9))
                        }.padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Palette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                }
                Spacer(minLength: 4)
                Button { model.toggleGuideOnTop() } label: {
                    Image(systemName: model.settings.guideAlwaysOnTop ? "pin.fill" : "pin")
                        .foregroundStyle(model.settings.guideAlwaysOnTop ? Palette.accent : Palette.muted)
                }.help(model.settings.guideAlwaysOnTop ? "取消置顶" : "置顶").accessibilityLabel("教程置顶")
                Divider().frame(height: 13)
                Button { changeFont(by: -1) } label: { Image(systemName: "textformat.size.smaller") }
                    .help("减小字号").disabled(model.settings.guideFontSize <= 11)
                Text("\(Int(model.settings.guideFontSize))").monospacedDigit()
                Button { changeFont(by: 1) } label: { Image(systemName: "textformat.size.larger") }
                    .help("增大字号").disabled(model.settings.guideFontSize >= 22)
            }
            .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Palette.muted)
            .padding(.leading, 67).padding(.trailing, 14).frame(height: 40)
            .background(.ultraThinMaterial)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch model.guideTopic {
                    case .aliyun: aliyun
                    case .soniox: soniox
                    case .speech: speech
                    }
                }.frame(maxWidth: 820).padding(18)
                    .frame(maxWidth: .infinity)
            }.id(model.guideTopic)
        }
        .foregroundStyle(Palette.ink).tint(Palette.accent).background(Palette.canvas)
        .preferredColorScheme(.light).ignoresSafeArea(.container, edges: .top)
        .sheet(item: $preview.illustration) { illustration in
            let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
            let sheetW = min(max(320, visible.width - 120), 760)
            let sheetH = min(max(240, visible.height - 140), 540)
            VStack(spacing: 0) {
                HStack {
                    Text(illustration.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer()
                    Button("完成") { preview.illustration = nil }.keyboardShortcut(.cancelAction)
                }.padding(12)
                Divider()
                ScrollView([.horizontal, .vertical]) {
                    Image(nsImage: illustration.image).resizable().scaledToFit()
                        .frame(width: max(sheetW - 24, min(920, illustration.image.size.width)))
                        .accessibilityLabel(illustration.title)
                        .padding(8)
                }
            }.frame(minWidth: 300, idealWidth: sheetW, minHeight: 220, idealHeight: sheetH)
                .background(Palette.canvas)
        }
    }

    // MARK: - 1. 阿里云百炼（Qwen3.8 LiveTranslate / 在线识别）

    private var aliyun: some View {
        Group {
            overview("准备材料：手机号 + 支付宝（用于实名认证与充值）· 约 3 分钟完成",
                     "提示：点右上角图钉可把本窗置顶，边对照浏览器边一步步操作；图片可点击放大。")

            stepCard(1, "注册账号并完成实名认证（必做）", items: [
                "点击下方「打开阿里云官网」，进入后点网页右上角「登录/注册」。",
                "直接用「支付宝扫码」或「手机号验证码」登录（新账号会自动注册）。",
                "登录成功后，把鼠标移到网页最右上角的「头像图标」，在下拉菜单里点「账号管理」。",
                "在账号管理页面左侧菜单找到并点击「账号认证」（或「实名认证」）。",
                "选择「个人认证」→ 选「支付宝快速认证」，扫码刷脸约 10 秒即可通过。"
            ], caution: "未完成实名认证时，百炼控制台无法开通模型服务，也无法创建 API Key。") {
                linkRow([("打开阿里云官网", "https://www.aliyun.com")])
            }

            stepCard(2, "开通阿里云百炼并核对顶部地域", items: [
                "点击下方「打开百炼控制台」，首次进入会弹出开通提示窗。",
                "勾选页面里的服务协议复选框，点击蓝色按钮「立即开通」（开通本身免费，不扣钱）。",
                "开通完成后，留意页面顶部（左上或右上角）的「地域切换下拉框」：",
                "  • 中国大陆网络：选择「华北2（北京）」（推荐，延迟最低）。",
                "  • 海外网络：选择「新加坡」。"
            ], caution: "「北京」和「新加坡」的 API Key 与余额互相独立、不能混用！在网页选的哪个地域，待会回听桥也要选同一个地域。") {
                linkRow([("打开百炼控制台（当前所选地域）", model.settings.liveTranslateRegion.consoleURL.absoluteString)])
                illustration("aliyun-console-flow", "百炼第 1～3 步：实名、开通、地域与充值位置对照")
            }

            stepCard(3, "账户充值（按实际使用扣费）", items: [
                "点击下方「直达费用充值页」，或在阿里云网页最右上角找到并点击「费用」。",
                "进入「费用与成本」后，在页面中上部「账户总览 / 可用额度」右侧点击「充值」按钮。",
                "输入充值金额（首次试用建议先充 ¥10～¥50），选择「支付宝」扫码付款。",
                "付款后刷新页面，确认「可用余额」大于 ¥0 即可（新人账号可能自带免费额度，用完后自动从余额按量扣费）。"
            ], caution: "如果后续使用中突然报 429 / 欠费 / 余额不足，请回到此页面检查余额是否归零。") {
                linkRow([("直达阿里云充值页", "https://billing-cost.console.aliyun.com/home")])
            }

            stepCard(4, "创建并立即复制 API Key", items: [
                "点击下方「直达 API-KEY 管理页」（或在百炼控制台左下角 / 右上角头像菜单点击「API-KEY 管理」）。",
                "再次核对页面顶部的地域（华北2北京 或 新加坡）是否与你准备使用的一致。",
                "点击页面右上角蓝色按钮「创建 API Key」，在弹出的表单中按默认填写：",
                "  • 归属账号：保持默认「阿里云账号（主账号）」。",
                "  • 归属业务空间：保持默认「默认业务空间」。",
                "  • 权限：选「全部」；描述可填「听桥」。",
                "点击弹窗右下角「确定」后，会弹出以 sk- 开头的完整密钥，立刻点击「复制」按钮保存。"
            ], caution: "新版 API Key 只在刚创建这一瞬间完整显示！一旦关掉弹窗，列表里只会显示打码密文，忘了就只能删除重建。") {
                linkRow([
                    ("直达百炼 API-KEY 管理", "https://bailian.console.aliyun.com/?apiKey=1#/api-key"),
                    ("官方 API Key 说明页", "https://help.aliyun.com/zh/model-studio/get-api-key")
                ])
                illustration("aliyun-step-create-key", "创建 API Key 弹窗与填回听桥对照")
                illustration("aliyun-official-apikey", "阿里云百炼官方 API Key 页面实拍")
            }

            stepCard(5, "粘贴回听桥并测试连接", items: [
                "回到听桥主窗口，点左侧栏「翻译设置」。",
                "在「语音识别」卡片顶部切换到「云端一体化实时翻译」标签页。",
                "服务下拉框选择「阿里云 Qwen3.8 LiveTranslate」，将「服务地域」选成与刚才网页一致的地域。",
                "把刚才复制的 sk- 密钥粘贴进「阿里云 Key」输入框（Workspace ID 可留空）。",
                "点击下方「检查云端配置」按钮，看到通过提示即可回到「会议翻译」开始使用。"
            ]) {
                EmptyView()
            }
        }
    }

    // MARK: - 2. Soniox Real-Time Translation

    private var soniox: some View {
        Group {
            overview("准备材料：Google/Apple/GitHub 账号或邮箱 + 支持外币的银行卡 · 约 3 分钟完成",
                     "实时翻译按连接时长计费，约 $0.18／小时（约 ¥1.3／小时），支持设置月度封顶。")

            stepCard(1, "注册并登录 Soniox Console", items: [
                "点击下方「打开 Soniox 控制台」进入登录页。",
                "推荐使用页面中央的「Continue with Google」「Continue with Apple」或「Continue with GitHub」一键登录；也可以点底部「Sign up」用邮箱注册。",
                "首次登录若提示创建组织（Organization）和首个项目（Project），随便填个英文名（如 Personal / TingQiao）点确认即可进入主控制台。"
            ]) {
                linkRow([("打开 Soniox 控制台", "https://console.soniox.com")])
            }

            stepCard(2, "绑定付款方式并充值（Organization > Billing）", items: [
                "进入控制台后，看页面最左侧的菜单栏，它分为上半区「Organization（组织/账单）」和下半区「Project（项目/密钥）」。",
                "在左侧栏上半区「Organization」下，点击「Billing」。",
                "在右侧页面找到「Add payment method」（添加支付方式），绑定 Visa / Mastercard / 支持外币的信用卡或借记卡。",
                "随后点击「Add funds」或「Buy credits」输入充值金额（首次试用建议先充 $5，约可用 27 小时实时翻译），完成付款。"
            ], caution: "充值入口一定在左侧上半区的 Organization > Billing 里，不要在 Project 里找。") {
                linkRow([("查看 Soniox 官方定价", "https://soniox.com/pricing")])
                illustration("soniox-console-flow", "Soniox 左侧栏定位：Billing 充值与 Limits 设上限")
            }

            stepCard(3, "设置月度消费上限（强烈推荐，防超支）", items: [
                "仍在页面左侧栏上半区「Organization」下，点击「Limits」。",
                "在页面中找到「Monthly spending limit」（月度消费上限），填入你能接受的月封顶金额（例如 $10）并点「Save」。",
                "这样即使误操作或忘关翻译，达到上限后云端会自动停止计费，非常安心。"
            ]) {
                EmptyView()
            }

            stepCard(4, "创建项目 API Key（Project > API keys）", items: [
                "看页面左侧栏下半区「Project」，确认已选中你的项目后，点击「API keys」。",
                "点击右侧页面右上角的「Create API key」按钮。",
                "在弹窗的 Name 输入框里填一个名字（例如 TingQiao），权限（Permissions）保持默认允许实时转写与翻译。",
                "点击「Create」生成后，立刻点击密钥旁边的「Copy」复制完整密钥。"
            ], caution: "完整密钥只显示这一次，关闭弹窗后无法再次查看；如果弄丢了，直接重新 Create 一个新密钥即可。") {
                linkRow([("Soniox 控制台官方导航文档", "https://docs.soniox.com/console")])
                illustration("soniox-step-create-key", "Soniox 创建 API Key 与填回听桥对照")
                illustration("soniox-official-nav", "Soniox 官方文档控制台菜单路径实拍")
            }

            stepCard(5, "粘贴回听桥并开始使用", items: [
                "回到听桥主窗口，点左侧栏「翻译设置」。",
                "在「语音识别」卡片顶部切到「云端一体化实时翻译」标签页，服务选择「Soniox Real-Time Translation」。",
                "将复制的密钥粘贴进「API Key」框，点击下方「检查云端配置」确认通过。",
                "如需在 Soniox 模式下听语音播报，可切到「语音播报」配置免费 Azure 语音或本地模型，再打开主界面底部「耳机播报」开关。"
            ]) {
                EmptyView()
            }
        }
    }

    // MARK: - 3. 语音播报模型（Azure 语音 + 本地离线）

    private var speech: some View {
        Group {
            overview("两条路线任选：路线 A 微软 Azure 语音（每月免费 50 万字，音质最自然）· 路线 B 本地离线（零注册、断网可用）",
                     "提示：若使用阿里云 Qwen3.8 LiveTranslate，打开「耳机播报」时会直接用阿里云自带云端同传音色，无需额外配置这里。")

            SmallLabel(title: "路线 A · 微软 Azure 语音（每月免费 50 万字符）")

            stepCard(1, "登录 Azure 门户并搜索「语音服务」", items: [
                "点击下方「打开 Azure 门户」用微软账号登录（在校学生可先用 GitHub 学生包免费领 Azure for Students，无需绑定信用卡）。",
                "登录后，点击网页正顶部居中的大搜索框，输入英文：Speech。",
                "在下拉搜索结果中，点击「语音服务（Speech services）」（图标是一个蓝色小喇叭/话筒）。",
                "进入语音服务列表页后，点击左上角的「+ 创建」（+ Create）按钮。"
            ]) {
                linkRow([
                    ("打开 Azure 门户", "https://portal.azure.com"),
                    ("直达创建语音服务页面", "https://portal.azure.com/#create/Microsoft.CognitiveServicesSpeechServices")
                ])
            }

            stepCard(2, "填写创建表单（务必选「免费 F0」）", items: [
                "订阅（Subscription）：选你当前的可用订阅（学生包选 Azure for Students）。",
                "资源组（Resource group）：如果下拉框是空的，点输入框下方小蓝字「新建」，填一个英文名如 tingqiao-rg 点确定。",
                "区域（Region）：选离你较近的区域，例如「美国东部 (East US)」「韩国中部 (Korea Central)」或「东亚 (East Asia)」，请务必记住这个英文代号！",
                "名称（Name）：随便起一个全局不重复的英文名（如 tingqiao-speech-2026，不能含中文或空格）。",
                "定价层（Pricing tier）：★ 关键一步！点开下拉框，务必选择「免费 F0（Free F0）」——神经网络语音合成每月免费 50 万字符，日常开会基本用不完。",
                "点页面最左下角蓝色「查看 + 创建」→ 验证通过后再点左下角「创建」，等待 15～30 秒部署完成。"
            ], caution: "每个订阅只能创建 1 个免费 F0 语音资源；如果提示 F0 不可选，说明你账号里已有现成语音资源，直接回到「语音服务」列表点进去拿密钥即可。") {
                linkRow([("查看 Azure 语音官方免费额度表", "https://azure.microsoft.com/zh-cn/pricing/details/speech/")])
                illustration("azure-step-create", "Azure 搜索 Speech 与创建免费 F0 表单逐项定位")
                illustration("azure-official-f0", "微软官方定价表实拍：免费(F0) 每月 0.5 million 字符")
            }

            stepCard(3, "找到「密钥 1」与「区域」并填回听桥", items: [
                "部署完成后，页面中间会出现蓝色按钮「转到资源（Go to resource）」，点击它进入你的语音资源页。",
                "看页面左侧菜单栏，找到「资源管理」分组，点击其中的「密钥和终结点（Keys and Endpoint）」。",
                "在右侧页面里，点击「密钥 1（KEY 1）」旁边的复制小图标复制密钥，并核对下方的「位置/区域（Location/Region）」（如 eastus、koreacentral）。",
                "回到听桥左侧「语音播报」→ 顶部切到「云端在线播报」→ 粘贴密钥并选择与网页完全一致的区域。",
                "在下方挑一个喜欢的神经音色，点击「试听」听到清晰人声即大功告成！"
            ], caution: "如果试听报 401 错误，90% 是听桥里选的「服务区域」与 Azure 网页「位置/区域」不一致，请核对两者英文完全相同。") {
                illustration("azure-console-flow", "Azure 复制密钥 1、核对区域与填回听桥对照")
            }

            SmallLabel(title: "路线 B · 本地离线播报（免注册、永久免费）").padding(.top, 6)

            stepCard(4, "在听桥中一键配置本地离线播报", items: [
                "打开听桥左侧「语音播报」，顶部切到「本地离线播报」标签页。",
                "按需三选一：",
                "  • macOS 系统朗读：零下载开箱即用，最省资源，支持系统自带多语种人声。",
                "  • MeloTTS：极低延迟、中英韩三语完整套件，点击卡片右侧「下载模型」即可一键装好。",
                "  • Qwen3-TTS 0.6B：本地音色最自然拟人，适合 Apple Silicon Mac，同样点击卡片「下载模型」一键安装。",
                "最后在底部「播放设置 → 播报耳机」里选定你的耳机（线上会议务必用耳机听播报，防止声音回传进麦克风）。"
            ]) {
                EmptyView()
            }
        }
    }

    // MARK: - Reusable Layout Builders

    private func overview(_ headline: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(headline).font(.system(size: model.settings.guideFontSize, weight: .semibold)).foregroundStyle(Palette.ink)
            Text(note).font(.system(size: max(11, model.settings.guideFontSize - 1))).foregroundStyle(Palette.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Palette.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.accent.opacity(0.18), lineWidth: 0.75))
    }

    private func stepCard<Content: View>(_ number: Int, _ title: String, items: [String], caution: String? = nil,
                                         @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("\(number)")
                    .font(.system(size: max(11, model.settings.guideFontSize - 1), weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(Palette.accent, in: Circle())
                Text(title).font(.system(size: model.settings.guideFontSize + 1, weight: .semibold)).foregroundStyle(Palette.ink)
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, line in
                    let isSub = line.hasPrefix("  •")
                    HStack(alignment: .top, spacing: 6) {
                        if !isSub {
                            Circle().fill(Palette.accent.opacity(0.55)).frame(width: 4.5, height: 4.5)
                                .padding(.top, model.settings.guideFontSize * 0.45)
                        }
                        Text(isSub ? String(line.dropFirst(2)) : line)
                            .font(.system(size: model.settings.guideFontSize))
                            .foregroundStyle(isSub ? Palette.ink.opacity(0.86) : Palette.ink.opacity(0.82))
                            .lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, isSub ? 14 : 2)
                }
            }
            if let caution {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11)).foregroundStyle(Color(red: 0.80, green: 0.45, blue: 0.12))
                        .padding(.top, 2)
                    Text(caution)
                        .font(.system(size: max(11, model.settings.guideFontSize - 1)))
                        .foregroundStyle(Color(red: 0.52, green: 0.31, blue: 0.08))
                        .lineSpacing(3.5).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(red: 0.99, green: 0.95, blue: 0.87), in: RoundedRectangle(cornerRadius: 8))
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.white.opacity(0.88), in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Palette.line, lineWidth: 0.6).allowsHitTesting(false))
    }

    private func linkRow(_ links: [(String, String)]) -> some View {
        HStack(spacing: 10) {
            ForEach(Array(links.enumerated()), id: \.offset) { _, pair in
                if let url = URL(string: pair.1) {
                    Link(destination: url) {
                        Label(pair.0, systemImage: "arrow.up.right")
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.accent)
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(Palette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                    }
                }
            }
        }
    }

    @ViewBuilder private func illustration(_ name: String, _ title: String) -> some View {
        if let url = Bundle.main.url(forResource: name, withExtension: "jpg", subdirectory: "Guides"),
           let image = NSImage(contentsOf: url) {
            Button {
                preview.illustration = GuideIllustration(name: name, title: title, image: image)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Image(nsImage: image).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Palette.line, lineWidth: 0.75))
                    HStack(spacing: 4) {
                        Image(systemName: "magnifyingglass").font(.system(size: 9))
                        Text("\(title)（点击查看大图）").font(.system(size: 10))
                    }.foregroundStyle(Palette.muted)
                }
            }.buttonStyle(.plain)
        }
    }

    private func changeFont(by delta: Double) {
        model.settings.guideFontSize = min(22, max(11, model.settings.guideFontSize + delta))
        model.settings.save()
    }
}
