#if os(iOS)
import SwiftUI

struct ModuleScreen: View {
    @ObservedObject var model: ModuleModel
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack {
                    Label("微光短片", systemImage: "play.square.stack.fill")
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button(action: model.reset) {
                        Label("重置", systemImage: "arrow.counterclockwise")
                            .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("reset")
                }

                preview
                Button(action: model.switchAccount) {
                    Label("切换账号", systemImage: "person.2")
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Color.indigo, in: RoundedRectangle(cornerRadius: 12))
                        .foregroundColor(.white)
                }
                .accessibilityIdentifier("switchAccount")
                if typeSize.isAccessibilitySize {
                    VStack { faults }
                } else {
                    HStack(spacing: 12) { faults }
                }
                status
                diagnostics
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
    }

    // Follow the player rather than the account so the old frame remains visible on a cache hit.
    private var preview: some View {
        let generation = model.lab.player.generation
        let dusk = generation.isMultiple(of: 2)
        return HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 5) {
                Text(dusk ? "月落山谷" : "日出海湾").font(.title.bold())
                Text("模拟推荐 · 第 \(generation) 代内容").font(.subheadline)
            }
            Spacer()
            Label(model.lab.player.playing ? "播放中" : "已暂停",
                  systemImage: model.lab.player.playing ? "waveform" : "pause.fill")
                .font(.caption.bold())
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(.black.opacity(0.36), in: Capsule())
        }
        .foregroundColor(.white)
        .padding(18)
        .frame(minHeight: 154, alignment: .bottom)
        .background(LakeScene(dusk: dusk))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var faults: some View {
        Button(action: model.simulateStaleCache) {
            Label("模拟缓存故障", systemImage: "bolt.slash")
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Color.indigo.opacity(0.11), in: RoundedRectangle(cornerRadius: 12))
                .foregroundColor(.primary)
        }
        .accessibilityIdentifier("simulateStaleCache")
        Button(action: model.simulateStalePlayer) {
            Label("播放器漏更新", systemImage: "play.slash")
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Color.indigo.opacity(0.11), in: RoundedRectangle(cornerRadius: 12))
                .foregroundColor(.primary)
        }
        .accessibilityIdentifier("simulateStalePlayer")
    }

    private var status: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Label(model.status,
                      systemImage: model.isStale ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .font(.headline)
                Text(model.hint)
                    .font(.subheadline).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button(action: model.repair) {
                Text("刷新修复").bold().frame(minHeight: 44)
            }
            .accessibilityIdentifier("repair")
            .disabled(!model.isStale)
            .layoutPriority(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background((model.isStale ? Color.orange : .mint).opacity(0.14),
                    in: RoundedRectangle(cornerRadius: 14))
    }

    private var diagnostics: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("SDK 联调").font(.headline).accessibilityAddTraits(.isHeader)
                .padding(.top, 14).padding(.bottom, 4)
            row("账号", "person.crop.circle", model.lab.account.generation, "当前账号")
            Divider()
            row("网络", "network", model.lab.network.generation, "请求 \(model.lab.network.requests) 次")
            Divider()
            row("缓存", "internaldrive", model.lab.cache.generation, "命中 \(model.lab.cache.hits) 次")
            Divider()
            row("推荐", "rectangle.stack", model.lab.feed.generation, "内容列表")
            Divider()
            row("播放器", "play.rectangle", model.lab.player.generation,
                model.lab.player.playing ? "播放中" : "已暂停")
        }
        .padding(.horizontal, 14).padding(.bottom, 4)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func row(_ name: String, _ symbol: String, _ generation: Int, _ detail: String) -> some View {
        let stale = generation != model.lab.account.generation
        return HStack(spacing: 8) {
            Image(systemName: symbol).frame(width: 22).foregroundColor(.secondary)
            Text(name).fontWeight(.medium)
            Spacer(minLength: 0)
            Text(detail).font(.caption).foregroundColor(.secondary)
            Text(stale ? "旧 · 第 \(generation) 代" : "第 \(generation) 代")
                .font(.subheadline.bold()).monospacedDigit()
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background((stale ? Color.orange : .secondary).opacity(stale ? 0.25 : 0.1), in: Capsule())
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }
}

// A static illustration keeps the demo offline and independent of media assets.
private struct LakeScene: View {
    let dusk: Bool

    var body: some View {
        let sky = dusk ? [Color.indigo, .purple, .pink] : [Color.teal, .cyan, .orange]
        Canvas { context, size in
            let w = size.width, h = size.height
            let sun = CGPoint(x: w * (dusk ? 0.33 : 0.72), y: h * 0.30)
            for radius: CGFloat in [52, 38, 24] {
                let rect = CGRect(x: sun.x - radius, y: sun.y - radius, width: radius * 2, height: radius * 2)
                context.fill(Path(ellipseIn: rect), with: .color(.white.opacity(radius == 24 ? 0.92 : 0.1)))
            }
            for layer in 0...2 {
                var ridge = Path()
                ridge.move(to: CGPoint(x: 0, y: h))
                for i in 0...36 {
                    let x = CGFloat(i) / 36
                    let phase = CGFloat(layer) * 3.7 + (dusk ? 1.2 : 0)
                    let peak = sin(x * 7 + phase) * 0.12 + sin(x * 17 + phase) * 0.04
                    let y = 0.40 + CGFloat(layer) * 0.11 + peak
                    ridge.addLine(to: CGPoint(x: x * w, y: y * h))
                }
                ridge.addLine(to: CGPoint(x: w, y: h))
                ridge.closeSubpath()
                let ink = Color(red: 0.04, green: 0.11, blue: 0.23)
                context.fill(ridge, with: .color(ink.opacity(0.34 + Double(layer) * 0.24)))
            }
        }
        .background(LinearGradient(colors: sky, startPoint: .top, endPoint: .center))
        .overlay(LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .center, endPoint: .bottom))
        .accessibilityHidden(true)
    }
}
#endif
