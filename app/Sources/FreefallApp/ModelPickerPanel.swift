import AppKit
import SwiftUI

final class ModelPickerList: ObservableObject {
    let rows: [AssistantMenu.Row]
    @Published var cursor: Int
    init(_ rows: [AssistantMenu.Row]) {
        self.rows = rows
        cursor = rows.firstIndex(where: \.chosen) ?? 0
    }
    func move(_ delta: Int) {
        guard !rows.isEmpty else { return }
        cursor = (cursor + delta + rows.count) % rows.count
    }
    func rect(anchor: CGRect, screen: CGRect) -> CGRect {
        let safe = screen.insetBy(dx: 8, dy: 8)
        let above = safe.maxY - anchor.maxY - 2
        let below = anchor.minY - safe.minY - 2
        let width = min(250, safe.width)
        let height = min(300, CGFloat(rows.count * 30 + 12), max(0, above, below))
        let x = min(max(anchor.midX - width / 2, safe.minX), safe.maxX - width)
        let y = below >= height ? anchor.minY - height - 2 : anchor.maxY + 2
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

struct ModelPickerView: View {
    @ObservedObject var list: ModelPickerList
    var solid = false
    let choose: (Int) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    private let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(list.rows.indices, id: \.self) { i in
                        let item = list.rows[i]
                        Button { choose(i) } label: {
                            HStack(spacing: 8) {
                                if let mark = item.mark { ModelIcon(mark: mark, size: 15) }
                                else { Image(systemName: item.symbol).frame(width: 15).foregroundStyle(.secondary) }
                                Text(verbatim: item.title).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 0)
                                if item.chosen {
                                    Image(systemName: "checkmark").foregroundStyle(scheme == .dark ? Color.cyan : .indigo).fontWeight(.bold)
                                }
                            }
                            .font(.system(size: 12.5, weight: item.chosen ? .semibold : .regular))
                            .padding(.horizontal, 10).frame(height: 30).contentShape(Rectangle())
                            .background(Color.primary.opacity(list.cursor == i ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 11))
                            .overlay {
                                if list.cursor == i && contrast == .increased {
                                    RoundedRectangle(cornerRadius: 11).strokeBorder(.primary, lineWidth: 1.5)
                                }
                            }
                            .overlay(alignment: .top) { if item.separator { Divider().padding(.horizontal, 8) } }
                        }
                        .buttonStyle(.plain).id(i).help(item.title)
                        .accessibilityLabel(Text(verbatim: item.title)).accessibilityAddTraits(item.chosen ? .isSelected : [])
                        .onHover { if $0 { list.cursor = i } }
                    }
                }
            }
            .onAppear { reader.scrollTo(list.cursor) }
            .onChange(of: list.cursor) { _, i in reader.scrollTo(i) }
        }
        .padding(6)
        .modifier(WidgetGlass(shape: shape, solid: solid))
    }
}

final class ModelPickerPanel: GlassPanel {
    private var list: ModelPickerList?
    private var finish: ((AssistantMenu.Row?) -> Void)?
    private var generation = 0
    var opened: Bool { finish != nil }
    override var canBecomeKey: Bool { true }
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        backgroundColor = .clear
        isOpaque = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        sharingType = .none
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        animationBehavior = .none
    }

    func show(rows: [AssistantMenu.Row], anchor: CGRect, screen: CGRect, finish: @escaping (AssistantMenu.Row?) -> Void) {
        guard !rows.isEmpty else { return }
        generation += 1
        let list = ModelPickerList(rows)
        self.list = list
        self.finish = finish
        let host = NSHostingView(rootView: ModelPickerView(list: list) { [weak self] i in self?.select(i) })
        host.sizingOptions = []
        contentView = host
        setFrame(list.rect(anchor: anchor, screen: screen), display: true)
        ignoresMouseEvents = false
        alphaValue = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : 0
        makeKeyAndOrderFront(nil)
        if alphaValue == 0 {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                animator().alphaValue = 1
            }
        }
    }

    private func select(_ index: Int?) {
        guard let finish else { return }
        let row = index.flatMap { list?.rows[$0] }
        dismiss()
        finish(row)
    }

    override func resignKey() { super.resignKey(); dismiss() }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let list {
            switch event.keyCode {
            case 53: select(nil); return
            case 125, 126, 48: list.move(event.keyCode == 126 || event.modifierFlags.contains(.shift) ? -1 : 1); return
            case 36, 76, 49:
                if !event.isARepeat { select(list.cursor) }
                return
            default: break
            }
        }
        super.sendEvent(event)
    }

    func dismiss() {
        guard opened else { return }
        finish = nil
        list = nil
        ignoresMouseEvents = true
        let token = generation
        let hide = { [weak self] in
            guard let self, self.generation == token else { return }
            self.orderOut(nil)
            self.contentView = nil
        }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { hide(); return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            animator().alphaValue = 0
        } completionHandler: { hide() }
    }
}
