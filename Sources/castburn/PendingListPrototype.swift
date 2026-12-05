// PendingListPrototype.swift — PROTOTYPE（一次性，验证「待刻录文件/目录列表」的视觉组织，票 #11）
//
// 三个变体（底部浮条 ←/→ 或键盘方向键切换）：
//   A 紧凑树形大纲：顶层条目是卡片，目录内容逐层缩进小字（票 #06 现状的精致版，作对比基线）
//   B 分组卡片：每个顶层条目一张卡，目录内容在卡内摘要展示（2 列网格）
//   C 左右分栏：左顶层清单 + 右侧选中项内容面板（空间换清晰）
//
// 运行：CASTBURN_PENDING_PROTOTYPE=1 ./experiments/run-gui-bundle.sh
//   初始变体：CASTBURN_PENDING_VARIANT=A|B|C（缺省 A）
// 说明：合成数据，删除只改原型状态、不写真文件；纯展示层，pendingFiles 语义与目录整体写入不变。
// 本环境 CLT 无 SwiftUI 宏插件：状态一律 ObservableObject + @Published/@StateObject，禁用 @State 家族。

import SwiftUI
import AppKit

// MARK: - 变体

enum PLVariant: String, CaseIterable {
    case a, b, c

    var label: String {
        switch self {
        case .a: return "A · 紧凑树形大纲"
        case .b: return "B · 分组卡片"
        case .c: return "C · 左右分栏"
        }
    }

    var shortLabel: String {
        switch self {
        case .a: return "A · 树形大纲"
        case .b: return "B · 卡片"
        case .c: return "C · 分栏"
        }
    }

    var tradeoffs: [String] {
        switch self {
        case .a:
            return ["信息最紧凑，一屏看全", "缩进 + 小字区分层级，但仍在同一列", "适合条目少、层级浅的场景"]
        case .b:
            return ["顶层条目天然分卡，内外不混排", "目录内容只露摘要，细节要展开卡", "卡片网格占空间，名字过长会截断"]
        case .c:
            return ["顶层与目录内容彻底分离", "右侧可显示完整树与元信息", "占宽最大，窄窗口需要折叠"]
        }
    }
}

// MARK: - 合成数据

struct PLNode: Identifiable {
    let name: String
    let isDirectory: Bool
    let size: String
    let children: [PLNode]
    var id: String { name }
}

struct PLItem: Identifiable {
    let name: String
    let isDirectory: Bool
    let size: String
    let badge: String
    let children: [PLNode]
    var id: String { name }

    static let samples: [PLItem] = [
        PLItem(name: "项目资料", isDirectory: true, size: "12.4 MB", badge: "12 项", children: [
            PLNode(name: "2026", isDirectory: true, size: "2 项", children: [
                PLNode(name: "季度报告.pdf", isDirectory: false, size: "8.2 MB", children: []),
                PLNode(name: "会议纪要.txt", isDirectory: false, size: "12 KB", children: []),
            ]),
            PLNode(name: "合同.docx", isDirectory: false, size: "240 KB", children: []),
            PLNode(name: "归档", isDirectory: true, size: "9 项", children: [
                PLNode(name: "旧版.pdf", isDirectory: false, size: "3.1 MB", children: []),
                PLNode(name: "备份.txt", isDirectory: false, size: "4 KB", children: []),
            ]),
        ]),
        PLItem(name: "照片", isDirectory: true, size: "184 MB", badge: "28 项", children: [
            PLNode(name: "IMG_0001.jpg", isDirectory: false, size: "6.4 MB", children: []),
            PLNode(name: "IMG_0002.jpg", isDirectory: false, size: "5.8 MB", children: []),
            PLNode(name: "截图", isDirectory: true, size: "12 项", children: [
                PLNode(name: "屏幕快照.png", isDirectory: false, size: "1.2 MB", children: []),
            ]),
        ]),
        PLItem(name: "说明书.txt", isDirectory: false, size: "4 KB", badge: "文本", children: []),
        PLItem(name: "安装包.dmg", isDirectory: false, size: "1.2 GB", badge: "镜像", children: []),
    ]
}

// MARK: - 模型

final class PLPrototypeModel: ObservableObject {
    @Published var variant: PLVariant
    @Published var expanded: Set<String> = []
    @Published var selectedTop: String?
    @Published var removed: Set<String> = []
    @Published var log: [String] = ["就绪：左侧切变体，底部 ←/→ 也可切"]

    private var keysArmed = false

    init(initial: String?) {
        variant = PLVariant(rawValue: initial?.lowercased() ?? "") ?? .a
        // 默认选中第一个目录，让 C 分栏一打开就展示右侧内容面板（便于讨论）
        selectedTop = PLItem.samples.first?.id
    }

    var items: [PLItem] { PLItem.samples.filter { !removed.contains($0.id) } }
    var selectedItem: PLItem? { items.first { $0.id == selectedTop } }

    /// 启动瞬间系统会漏进方向键事件，延迟布防（同 #04 原型）。
    func armKeyboard() {
        guard !keysArmed else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.keysArmed = true
        }
    }

    func handleArrow(_ direction: Int) {
        guard keysArmed else { return }
        let all = PLVariant.allCases
        guard let i = all.firstIndex(of: variant) else { return }
        variant = all[(i + direction + all.count) % all.count]
        log.append("切到 \(variant.shortLabel)")
    }

    func toggle(_ id: String) {
        if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
    }

    func select(_ id: String) {
        selectedTop = id
    }

    func remove(_ item: PLItem) {
        removed.insert(item.id)
        if selectedTop == item.id { selectedTop = nil }
        log.append("移除 \(item.name)（仅原型）")
    }

    func reset() {
        removed = []
        log.append("列表已恢复")
    }
}

// MARK: - 主视图

struct PendingListPrototypeView: View {
    @StateObject private var model: PLPrototypeModel

    init(initial: String?) {
        _model = StateObject(wrappedValue: PLPrototypeModel(initial: initial))
    }

    var body: some View {
        HStack(spacing: 14) {
            VStack(spacing: 10) {
                header
                content
                footer
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)

            statePanel
        }
        .padding(16)
        .overlay(alignment: .bottom) { switcher.padding(.bottom, 8) }
        .onKeyPress(.leftArrow) { model.handleArrow(-1); return .handled }
        .onKeyPress(.rightArrow) { model.handleArrow(1); return .handled }
        .onAppear { model.armKeyboard() }
        .frame(minWidth: 1040, minHeight: 640)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("待刻录列表").font(.title3.weight(.semibold))
                Text("原型：视觉组织 · \(model.variant.label)").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if model.removed.isEmpty {
                Text("\(model.items.count) 个顶层条目 · 合成数据")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            } else {
                Button("恢复列表") { model.reset() }.font(.caption)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.variant {
        case .a: outlineView
        case .b: cardView
        case .c: splitView
        }
    }

    // MARK: A · 紧凑树形大纲

    private var outlineView: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("顶层条目是卡片；目录内逐层缩进、小字浅色，删除只在顶层。")
                .font(.callout).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(model.items) { item in
                        outlineItem(item)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 4)
            }
        }
    }

    private func outlineItem(_ item: PLItem) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Image(systemName: item.isDirectory ? "folder.fill" : "doc")
                    .foregroundStyle(item.isDirectory ? Color.accentColor : Color.secondary)
                Text(item.name).font(.callout.weight(.semibold)).lineLimit(1)
                Text(item.badge)
                    .font(.caption2)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(Color.secondary.opacity(0.12)))
                Spacer()
                Text(item.size).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                Button { model.remove(item) } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("移除（仅原型）")
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Color.accentColor.opacity(0.09))
            .clipShape(RoundedRectangle(cornerRadius: 7))

            if item.isDirectory {
                ForEach(item.children) { child in
                    PLNodeOutlineRow(node: child, expanded: $model.expanded, depth: 1)
                }
            }
        }
    }

    // MARK: B · 分组卡片

    private var cardView: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("每个顶层条目一张卡；目录内容只露前 3 项摘要，展开看全部，子项只读。")
                .font(.callout).foregroundStyle(.secondary)
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                          alignment: .leading, spacing: 12) {
                    ForEach(model.items) { item in
                        PLCard(item: item, expanded: $model.expanded, onRemove: { model.remove(item) })
                    }
                }
                .padding(.bottom, 4)
            }
        }
    }

    // MARK: C · 左右分栏

    private var splitView: some View {
        HStack(spacing: 12) {
            List(model.items, id: \.id) { item in
                HStack(spacing: 8) {
                    Image(systemName: item.isDirectory ? "folder.fill" : "doc")
                        .foregroundStyle(item.isDirectory ? Color.accentColor : Color.secondary)
                    Text(item.name).lineLimit(1)
                    Spacer()
                    Text(item.badge).font(.caption2).foregroundStyle(.secondary)
                }
                .font(.callout)
                .contentShape(Rectangle())
                .onTapGesture { model.select(item.id) }
            }
            .listStyle(.inset)
            .frame(width: 250)

            Group {
                if let item = model.selectedItem {
                    PLDetailPanel(item: item, expanded: $model.expanded, onRemove: { model.remove(item) })
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "hand.point.left").font(.title).foregroundStyle(.tertiary)
                        Text("选择左侧条目查看内容").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.secondary.opacity(0.05)))
        }
    }

    // MARK: 共用

    private var footer: some View {
        HStack(spacing: 10) {
            Text("目录只读展示、仅顶层可删；pendingFiles 与刻录输入不变。")
                .font(.footnote).foregroundStyle(.secondary)
            Spacer()
            if let line = model.log.last { Text(line).font(.footnote).foregroundStyle(.secondary) }
        }
        .padding(.bottom, 38)
    }

    private var statePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("PROTOTYPE 设计取舍").font(.headline)
            Text(model.variant.label).font(.caption).foregroundStyle(.secondary)
            Divider()
            Text("当前变体").font(.caption.weight(.semibold))
            ForEach(model.variant.tradeoffs, id: \.self) { t in
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("•").foregroundStyle(.secondary)
                    Text(t).font(.caption2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Divider()
            Text("票 #11 待讨论").font(.caption.weight(.semibold))
            ForEach(["列表形态", "目录层级", "视觉区分", "删除交互", "空间与状态"], id: \.self) { t in
                Text("• \(t)").font(.caption2).foregroundStyle(.secondary)
            }
            Divider()
            Text("操作日志").font(.caption.weight(.semibold))
            ForEach(Array(model.log.suffix(4).enumerated()), id: \.offset) { _, line in
                Text(line).font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(width: 240)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.yellow.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.yellow.opacity(0.4), lineWidth: 1))
    }

    private var switcher: some View {
        HStack(spacing: 12) {
            Button { model.handleArrow(-1) } label: { Image(systemName: "chevron.left") }
            Text("\(model.variant.shortLabel)（\(model.variant.rawValue.uppercased())）").font(.callout)
            Button { model.handleArrow(1) } label: { Image(systemName: "chevron.right") }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Capsule().fill(Color.black.opacity(0.75)))
        .foregroundStyle(.white)
        .buttonStyle(.plain)
    }
}

// MARK: - 递归构件

/// A/C 共用的目录子项行：按 depth 缩进、小字浅色。
struct PLNodeOutlineRow: View {
    let node: PLNode
    @Binding var expanded: Set<String>
    let depth: Int

    var body: some View {
        if node.isDirectory && !node.children.isEmpty {
            DisclosureGroup(isExpanded: Binding(
                get: { expanded.contains(node.id) },
                set: { on in
                    if on { expanded.insert(node.id) } else { expanded.remove(node.id) }
                }
            )) {
                ForEach(node.children) { child in
                    PLNodeOutlineRow(node: child, expanded: $expanded, depth: depth + 1)
                }
            } label: {
                nodeLabel
            }
        } else {
            nodeLabel
        }
    }

    private var nodeLabel: some View {
        HStack(spacing: 6) {
            Image(systemName: node.isDirectory ? "folder" : "doc")
                .font(.caption)
                .foregroundStyle(node.isDirectory ? Color.accentColor : Color.secondary)
            Text(node.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            Text(node.size).font(.caption2).monospacedDigit().foregroundStyle(.tertiary)
        }
        .padding(.leading, CGFloat(depth * 16))
        .padding(.vertical, 2)
    }
}

/// B 变体的卡片：顶层信息 + 目录内容摘要。
struct PLCard: View {
    let item: PLItem
    @Binding var expanded: Set<String>
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: item.isDirectory ? "folder.fill" : "doc")
                    .font(.title3)
                    .foregroundStyle(item.isDirectory ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name).font(.callout.weight(.semibold)).lineLimit(1)
                    Text("\(item.badge) · \(item.size)").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Button { onRemove() } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("移除（仅原型）")
            }

            if item.isDirectory && !item.children.isEmpty {
                Divider().opacity(0.5)
                if expanded.contains(item.id) {
                    ForEach(item.children) { child in
                        PLNodeOutlineRow(node: child, expanded: $expanded, depth: 0)
                    }
                    Button("收起摘要") { expanded.remove(item.id) }
                        .buttonStyle(.link).font(.caption2)
                } else {
                    ForEach(item.children.prefix(3)) { child in
                        HStack(spacing: 5) {
                            Image(systemName: child.isDirectory ? "folder" : "doc")
                                .font(.caption2).foregroundStyle(.secondary)
                            Text(child.name).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            Spacer()
                        }
                    }
                    if item.children.count > 3 {
                        Text("还有 \(item.children.count - 3) 项…")
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                    Button("展开摘要") { expanded.insert(item.id) }
                        .buttonStyle(.link).font(.caption2)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.055))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.secondary.opacity(0.18), lineWidth: 1))
    }
}

/// C 变体的右侧内容面板。
struct PLDetailPanel: View {
    let item: PLItem
    @Binding var expanded: Set<String>
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: item.isDirectory ? "folder.fill" : "doc")
                    .font(.title2)
                    .foregroundStyle(item.isDirectory ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).font(.title3.weight(.semibold))
                    Text("\(item.badge) · \(item.size)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("移除", action: onRemove).font(.caption)
            }
            Divider()
            if item.isDirectory {
                Text("目录内容（只读，随目录整体写入）").font(.caption).foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(item.children) { child in
                            PLNodeOutlineRow(node: child, expanded: $expanded, depth: 0)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("文件信息").font(.caption).foregroundStyle(.secondary)
                    Text("大小：\(item.size)").font(.callout)
                    Text("类型：\(item.badge)").font(.callout)
                    Text("刻录时作为单个文件写入，盘内保留原文件名。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
    }
}
