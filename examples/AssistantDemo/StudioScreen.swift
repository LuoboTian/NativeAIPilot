import SwiftUI
import AppIntents

struct StudioScreen: View {
    @ObservedObject var model: StudioModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var editing: Bool

    private var accent: Color {
        scheme == .dark ? Color(red: 0.42, green: 0.86, blue: 0.71)
                        : Color(red: 0.02, green: 0.38, blue: 0.29)
    }

    private var row: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 10))
    }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(spacing: 16) {
                    header
                    card {
                        if typeSize.isAccessibilitySize {
                            servicePicker.pickerStyle(.menu)
                        } else {
                            servicePicker.pickerStyle(.segmented)
                        }
                        query
                        if model.phase != "idle" || !model.message.isEmpty {
                            Divider()
                            response.id("response")
                        }
                    }
                    card { settings }
                    card { shortcuts }
                }
                .frame(maxWidth: 540)
                .padding(16)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: model.phase) { phase in
                if phase != "idle" && phase != "thinking" {
                    scroll.scrollTo("response", anchor: .center)
                }
            }
            .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
            .tint(accent)
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                title.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                StudioFront().frame(width: 168, height: 126)
            }
            VStack(alignment: .leading) {
                title
                StudioFront().frame(height: 110)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("离线模拟", systemImage: "leaf.fill").font(.caption.bold()).foregroundStyle(accent)
            Text("工作室\n开放时间").font(.title.bold()).accessibilityAddTraits(.isHeader)
        }
    }

    private func ask(_ text: String) {
        editing = false
        model.ask(text)
    }

    private var servicePicker: some View {
        Picker("原生服务", selection: Binding(get: { model.objc }, set: { model.select(objc: $0) })) {
            Text("Swift").tag(false)
            Text("Objective-C").tag(true)
        }
        .accessibilityIdentifier("service")
    }

    private var query: some View {
        VStack(spacing: 10) {
            HStack {
                TextField("今天几点开门", text: $model.query)
                    .autocorrectionDisabled()
                    .focused($editing)
                    .accessibilityLabel("输入开放时间问题")
                    .accessibilityIdentifier("query")
                    .submitLabel(.send)
                    .onSubmit { ask(model.query) }
                Button { ask(model.query) } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.title).frame(width: 44, height: 44)
                }
                .accessibilityLabel("发送问题")
                .accessibilityIdentifier("ask")
                .disabled(model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.leading, 12).padding(.trailing, 3)
            .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 13))
            if model.phase != "clarify" {
                row {
                    example("今日", "今天几点开门")
                    example("明日", "明天几点开门")
                    example("体验追问", "工作室几点开门")
                }
            }
        }
        .disabled(model.busy)
    }

    private func example(_ title: String, _ question: String) -> some View {
        Button { ask(question) } label: {
            Text(title).font(.subheadline.bold())
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
        }
        .accessibilityHint(question)
    }

    private var response: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.phase == "thinking" {
                ProgressView("正在理解问题…")
            } else if model.phase == "review" {
                let date = ["today": "今天", "tomorrow": "明天"][model.day]
                Label("确认查询", systemImage: "hand.raised.fill").font(.headline)
                if let date {
                    Text("通过 \(model.objc ? "Objective-C" : "Swift") 服务查询工作室\(date)的开放时间。")
                } else {
                    Text("日期无效，请取消并重新提问。")
                }
            } else if model.phase == "clarify" {
                Text("想查询哪一天？").font(.headline)
            }
            if !model.message.isEmpty {
                Text(model.message)
                    .font(model.phase == "success" ? .headline : .body)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("result")
            }
            if model.phase == "clarify" {
                row {
                    example("今天", "今天几点开门")
                    example("明天", "明天几点开门")
                }
                .disabled(model.busy)
            }
            if model.phase == "review" {
                row {
                    Button("确认") { model.approve() }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(red: 0.02, green: 0.38, blue: 0.29))
                        .accessibilityIdentifier("approve")
                        .disabled(model.busy || !["today", "tomorrow"].contains(model.day))
                    Button("拒绝", role: .destructive) { model.reject() }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("reject")
                        .disabled(model.busy)
                    cancel
                }
            } else if model.phase == "clarify" || model.busy {
                cancel
            }
        }
    }

    private var cancel: some View {
        Button("取消", role: .cancel) { model.cancel() }
            .frame(minHeight: 44)
            .accessibilityIdentifier("cancel")
    }

    private var settings: some View {
        Group {
            Toggle("允许查询开放时间", isOn: Binding(get: { model.allowed }, set: model.setAllowed))
                .font(.headline)
                .accessibilityIdentifier("permission")
            Divider()
            row {
                VStack(alignment: .leading, spacing: 4) {
                    Text("服务已调用 \(model.calls) 次").font(.headline).monospacedDigit()
                        .accessibilityIdentifier("calls")
                    Text("测试会话 \(model.generation)").font(.subheadline).foregroundStyle(.secondary)
                }
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Button("切换会话") { model.switchSession() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("switchSession")
            }
        }
    }

    private var shortcuts: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("系统快捷指令", systemImage: "square.stack.3d.up")
                .font(.headline).accessibilityAddTraits(.isHeader)
            ShortcutsLink().shortcutsLinkStyle(.automaticOutline)
            Button("在 App 内试运行今日查询") {
                editing = false
                model.tryShortcut()
            }
            .frame(minHeight: 44)
            .accessibilityIdentifier("tryShortcut")
            .disabled(model.busy)
            Text("试运行仅在 App 内调用。要验证系统派发，请打开「快捷指令」并在那里运行。")
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// A small storefront in a 168 × 126 coordinate space, entirely local.
private struct StudioFront: View {
    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 168, size.height / 126)
            context.translateBy(x: (size.width - 168 * scale) / 2, y: (size.height - 126 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            let pine = Color(red: 0.05, green: 0.28, blue: 0.25)
            let mint = Color(red: 0.19, green: 0.56, blue: 0.46)
            let cream = Color(red: 1, green: 0.93, blue: 0.78)
            let amber = Color(red: 0.99, green: 0.62, blue: 0.32)
            func block(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ color: Color) {
                let shape = Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r)
                context.fill(shape, with: .color(color))
            }
            block(118, 3, 40, 40, 20, amber)
            block(20, 23, 123, 93, 5, cream)
            block(18, 20, 127, 7, 3, pine)
            block(31, 55, 58, 46, 3, pine)
            block(35, 59, 50, 38, 1, mint)
            block(58, 58, 4, 40, 0, cream)
            block(35, 75, 50, 3, 0, cream)
            block(98, 55, 34, 61, 3, pine)
            block(102, 59, 26, 33, 1, mint)
            block(103, 99, 5, 5, 2.5, amber)
            for index in 0..<9 {
                let x = 9 + CGFloat(index) * 16
                block(x, 30, 16, 22, 7, index.isMultiple(of: 2) ? mint : .white)
            }
            block(74, 5, 24, 24, 12, pine)
            block(76, 7, 20, 20, 10, .white)
            block(85, 10, 2, 8, 1, pine)
            block(85, 16, 7, 2, 1, pine)
            block(17, 81, 6, 32, 3, pine)
            block(8, 71, 24, 30, 12, mint)
            block(10, 103, 20, 14, 3, amber)
            block(4, 115, 156, 5, 2.5, pine)
        }
        .accessibilityHidden(true)
    }
}
