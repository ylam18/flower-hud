import SwiftUI
import AppKit
import ServiceManagement

struct FlowerButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color(nsColor: .textBackgroundColor))
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(Color.primary.opacity(configuration.isPressed ? 0.7 : 0.88),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .opacity(enabled ? 1 : 0.5)
    }
}

extension View {
    func flowerGroup() -> some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return background(Color.primary.opacity(0.035), in: shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.11)))
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var store: PresetStore
    @State private var confirmReset = false

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            VStack(alignment: .leading, spacing: 0) {
                if let problem = store.problem { notice(problem).padding(.bottom, 12) }
                switch model.page {
                case .general: general
                case .items: items
                case .theme: themes
                }
            }
            .padding(22)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.primary.opacity(0.13)))
            .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
            .padding([.top, .bottom, .trailing], 8)
        }
        .frame(minWidth: 720, minHeight: 510)
        .background(Color(nsColor: .windowBackgroundColor).overlay(Color.primary.opacity(0.035)))
        .ignoresSafeArea()
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case .command(let existing):
                CommandEditor(item: existing?.item, source: model.actions.catalog, onSave: model.submitCommand)
            case .recoverCommand(let draft):
                CommandEditor(item: draft, source: model.actions.catalog, onSave: nil)
                    .interactiveDismissDisabled()
            case .saved: saved
            }
        }
        .onChange(of: store.problem) { problem in
            if problem != nil { model.dismissPicker() }
        }
    }

    private var sidebar: some View {
        VStack(spacing: 3) {
            ForEach(SettingsModel.Page.allCases, id: \.self) { page in
                let chosen = model.page == page
                Button { model.select(page) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: page.icon)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(Color(white: chosen ? 0.28 : 0.56), in: RoundedRectangle(cornerRadius: 6))
                        Text(page.rawValue).font(.system(size: 14, weight: chosen ? .medium : .regular))
                        Spacer()
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 36)
                    .background(.primary.opacity(chosen ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 10))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(page.rawValue)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
            Spacer()
            HStack(spacing: 7) {
                Image(nsImage: model.actions.logo).resizable().frame(width: 32, height: 32).clipShape(RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)
                Text("Flower").fontWeight(.semibold)
                Spacer()
            }.padding(.leading, 3)
        }
        .padding(.horizontal, 10)
        .padding(.top, 54)
        .padding(.bottom, 14)
        .frame(width: 168)
    }

    private func notice(_ problem: PresetStore.Problem) -> some View {
        HStack {
            Image(systemName: "exclamationmark.triangle")
            Text(problem.message).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer()
            if store.canStartOver {
                Button("Start Over…") { confirmReset = true }
                    .alert("Replace saved settings?", isPresented: $confirmReset) {
                        Button("Cancel", role: .cancel) {}
                        Button("Start Over", role: .destructive) {
                            store.startOver(confirmed: true)
                            model.refresh()
                        }
                    } message: {
                        Text("Flower will keep a private copy of the original, then restore defaults and follow your Dock.")
                    }
            }
            if store.hasPendingChange {
                Button("Discard") { store.reload(); model.refresh() }
            }
            Button(store.hasPendingChange ? "Retry Save" : "Retry", action: model.retrySave)
        }
        .padding(12).flowerGroup()
    }

    private var heading: some View {
        Text(model.page.rawValue).font(.system(size: 17, weight: .semibold))
            .frame(height: 28).accessibilityAddTraits(.isHeader)
    }

    private var general: some View {
        ViewThatFits(in: .vertical) {
            generalContents.fixedSize(horizontal: false, vertical: true)
            ScrollView { generalContents }
        }
    }

    private var generalContents: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading
            section("Controls")
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    controlLabel("Hold to open", icon: "computermouse")
                    Spacer()
                    TriggerRecorder(model: model.recorder, store: store).disabled(store.problem != nil)
                }.frame(minHeight: 52)
                Divider()
                HStack(spacing: 10) {
                    controlLabel("Launch at login", icon: "power")
                    Spacer()
                    Toggle("Launch at login", isOn: Binding(get: { model.login }, set: model.changeLogin))
                        .labelsHidden().toggleStyle(.switch)
                }.frame(height: 52)
            }
            .padding(.horizontal, 15)
            .flowerGroup()
            section("Permissions")
            PermissionRows(model: model.permissions)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func section(_ title: String) -> some View {
        Text(title).fontWeight(.medium).foregroundStyle(.secondary).padding(.top, 23).padding(.bottom, 10)
    }

    private func controlLabel(_ title: String, icon: String) -> some View {
        Group {
            Image(systemName: icon).font(.system(size: 16)).foregroundStyle(.secondary)
                .frame(width: 18).accessibilityHidden(true)
            Text(title).font(.system(size: 14, weight: .medium))
        }
    }

    private var items: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                heading
                Spacer()
                Button(action: model.addApps) { Label("Add Apps…", systemImage: "plus") }
                    .buttonStyle(FlowerButton())
                    .popover(isPresented: Binding(get: { model.picker != nil },
                                                  set: { if !$0 { model.dismissPicker() } }),
                             arrowEdge: .bottom) {
                        if let picker = model.picker {
                            AppPickerView(picker: picker, close: model.dismissPicker)
                        }
                    }
            }
            HStack {
                if store.followsDock || !store.items.isEmpty {
                    Text(itemDescription).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if !store.savedItems.isEmpty {
                    Button("Review saved items…") { model.sheet = .saved }.controlSize(.small)
                }
            }.padding(.top, 12).padding(.bottom, 18)
            if store.items.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "square.grid.2x2").font(.system(size: 28)).foregroundStyle(.secondary)
                    Text(store.followsDock || model.emptyDock ? "No Dock apps available" : "Your ring is empty")
                        .font(.headline)
                    if store.followsDock {
                        Button("Retry", action: store.enterItems)
                    } else {
                        Button("Copy from Dock") { model.emptyDock = !store.copyFromDock() }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .flowerGroup()
            } else {
                ItemTable(model: model, store: store)
                    .frame(maxHeight: CGFloat(store.items.count) * ItemList.height)
                    .clipShape(RoundedRectangle(cornerRadius: 11))
                    .flowerGroup()
                    .help("Drag to reorder or use Option and the arrow keys. Delete removes the selected item.")
            }
            Button { model.editCommand(nil) } label: {
                Label("Add Command…", systemImage: "command").font(.callout)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .padding(.top, 14)
            .padding(.leading, 5)
            Spacer(minLength: 0)
        }
        .disabled(store.problem != nil)
        .onChange(of: store.items) { _ in model.emptyDock = false }
    }

    private var itemDescription: String {
        if store.followsDock { return "Flower follows your Dock until your first edit." }
        return store.items.count == 1 ? "1 item" : "\(store.items.count) items"
    }

    private var saved: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Saved items").font(.title2).bold()
            Text("Add missing apps and commands to the end of your ring. Conflicting commands stay here for review.")
                .fixedSize(horizontal: false, vertical: true)
            List(Array(store.savedItems.enumerated()), id: \.offset) { _, item in
                HStack {
                    Text(item.name).lineLimit(1)
                    Spacer()
                    Text(item.kind).foregroundStyle(.secondary)
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { model.sheet = nil }.keyboardShortcut(.cancelAction)
                Button("Add Saved Items") { store.importSaved(); model.sheet = nil }
                    .keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 450, height: 380)
    }

    private var themes: some View {
        VStack(alignment: .leading, spacing: 16) {
            heading
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(FlowerTheme.all) { theme in
                        let selected = store.theme.id == theme.id
                        Button { store.setTheme(theme) } label: {
                            VStack(spacing: 7) {
                                ThemeSwatch(theme: theme)
                                Text(theme.name).font(.callout)
                            }
                            .frame(maxWidth: .infinity).frame(height: 94)
                            .flowerGroup()
                            .overlay {
                                if selected {
                                    RoundedRectangle(cornerRadius: 11).strokeBorder(Color.accentColor, lineWidth: 2)
                                    Image(systemName: "checkmark.circle").foregroundStyle(Color.accentColor)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                                        .padding(8)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(theme.name)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }.disabled(store.problem != nil)
        }
    }
}

private struct ThemeSwatch: View {
    let theme: FlowerTheme
    var body: some View {
        ZStack {
            Circle().fill(theme.id == "daisy" ? theme.hubBackground : Color(white: 0.17))
                .frame(width: 20, height: 20)
            ForEach(0..<7, id: \.self) { index in
                Circle().fill(pigment.opacity(index == 0 ? 1 : 0.7))
                    .overlay(Circle().strokeBorder(.black.opacity(0.12)))
                    .frame(width: 17, height: 17)
                    .offset(y: -19)
                    .rotationEffect(.degrees(Double(index) * 360 / 7))
            }
        }.frame(width: 56, height: 56).accessibilityHidden(true)
    }

    private var pigment: Color {
        switch theme.petalFill {
        case .material(let tint): return tint == nil ? .gray : theme.highlightStroke
        case .gradient(let top, _): return top
        case .solid(let color): return color
        }
    }
}

private extension PetalItem {
    // Keep links, paths and other command details out of list and recovery previews.
    var kind: String {
        switch action {
        case .openURL: return "Link"
        case .openPath: return "File or folder"
        case .systemAction: return "System action"
        case .runScript(.shell, _): return "Shell script"
        case .launchApp, .runScript(.appleScript, _), .focusWindow, .newWindow: return actionSummary
        }
    }
}
// Native table selection, drag sessions and responder-chain keyboard commands.
private struct ItemTable: NSViewRepresentable {
    let model: SettingsModel
    // Observe each publication even if SwiftUI considers the script strings equivalent.
    @ObservedObject var store: PresetStore

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        let table = ItemList(model: model)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.documentView = table
        model.table = table
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        (view.documentView as? ItemList)?.display(store.items, enabled: store.problem == nil)
    }
}

private final class ItemList: NSTableView, NSTableViewDataSource, NSTableViewDelegate {
    static let height: CGFloat = 53
    private let model: SettingsModel
    private var items: [PetalItem] = []
    private var origin: ItemPosition?
    private let insertion = NSView()
    private var nextSelection: ItemPosition?

    init(model: SettingsModel) {
        self.model = model
        super.init(frame: .zero)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Item"))
        column.resizingMask = .autoresizingMask
        addTableColumn(column)
        headerView = nil
        columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        style = .plain
        rowHeight = Self.height
        intercellSpacing = .zero
        backgroundColor = .clear
        focusRingType = .exterior
        delegate = self
        dataSource = self
        insertion.wantsLayer = true
        insertion.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        setAccessibilityLabel("Flower items")
        setAccessibilityHelp("Option-Up or Option-Down moves the selection. Delete removes it.")
    }

    required init?(coder: NSCoder) { fatalError() }

    func display(_ newItems: [PetalItem], enabled: Bool) {
        guard !newItems.elementsEqual(items, by: PetalItem.sameStoredValue) || isEnabled != enabled else { return }
        isEnabled = enabled
        let old = selectedRow
        let keep = items.indices.contains(old) && newItems.count >= items.count
        let selection = nextSelection ?? (keep ? ItemPosition(index: old, item: items[old]) : nil)
        nextSelection = nil
        items = newItems
        reloadData()
        if let selection, selection.matches(items) {
            selectRowIndexes([selection.index], byExtendingSelection: false)
            scrollRowToVisible(selection.index)
        } else {
            deselectAll(nil)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let position = ItemPosition(index: row, item: items[row])
        return NSHostingView(rootView: ItemRow(position: position, count: items.count,
                                              model: model, enabled: isEnabled,
                                              move: { [weak self] in self?.move(position, to: $0) }))
    }

    override func keyDown(with event: NSEvent) {
        guard isEnabled, items.indices.contains(selectedRow) else { super.keyDown(with: event); return }
        let row = ItemPosition(index: selectedRow, item: items[selectedRow])
        if model.dragging { endDrag(); return }
        switch event.keyCode {
        case 51, 117: model.store.remove(row)
        case 126, 125:
            if event.modifierFlags.contains(.option) {
                move(row, to: row.index + (event.keyCode == 126 ? -1 : 1))
            } else { super.keyDown(with: event) }
        case 36 where row.item.isCommand: model.editCommand(row)
        default: super.keyDown(with: event)
        }
    }

    private func move(_ row: ItemPosition, to index: Int) {
        guard model.store.move(row, to: index) else { return }
        nextSelection = ItemPosition(index: index, item: row.item)
    }

    // A reorder stays inside this table. No pasteboard contents, drag export
    // or global event monitors. Leave row action menus to their own controls.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if visibleRect.contains(local), local.x < bounds.maxX - 54 { return self }
        return super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) {
        let index = row(at: convert(event.locationInWindow, from: nil))
        guard isEnabled, items.indices.contains(index) else { return }
        window?.makeFirstResponder(self)
        selectRowIndexes([index], byExtendingSelection: false)
        origin = ItemPosition(index: index, item: items[index])
        model.dragging = true
    }

    private func destination(_ event: NSEvent) -> Int? {
        let point = convert(event.locationInWindow, from: nil)
        guard visibleRect.contains(point) else { return nil }
        return min(items.count, max(0, Int((point.y / Self.height).rounded())))
    }

    override func mouseDragged(with event: NSEvent) {
        guard origin != nil else { return }
        autoscroll(with: event)
        guard let target = destination(event) else { insertion.removeFromSuperview(); return }
        insertion.frame = NSRect(x: 8, y: max(0, min(bounds.height - 2, CGFloat(target) * Self.height - 1)),
                                 width: bounds.width - 16, height: 2)
        if insertion.superview == nil { addSubview(insertion) }
    }

    override func mouseUp(with event: NSEvent) {
        defer { endDrag() }
        guard let origin, let target = destination(event), insertion.superview != nil else { return }
        move(origin, to: target > origin.index ? target - 1 : target)
    }

    override func cancelOperation(_ sender: Any?) { endDrag() }

    private func endDrag() {
        origin = nil
        model.dragging = false
        insertion.removeFromSuperview()
    }
}

private struct ItemRow: View {
    let position: ItemPosition
    let count: Int
    let model: SettingsModel
    let enabled: Bool
    let move: (Int) -> Void

    var body: some View {
        let item = position.item
        let index = position.index
        HStack(spacing: 12) {
            Grid(horizontalSpacing: 2, verticalSpacing: 2) {
                ForEach(0..<3, id: \.self) { _ in
                    GridRow {
                        Circle().frame(width: 2, height: 2)
                        Circle().frame(width: 2, height: 2)
                    }
                }
            }.foregroundStyle(.secondary).accessibilityHidden(true)
            Group {
                switch item.iconKind {
                case .image(let icon): Image(nsImage: icon).resizable()
                case .symbol(let name): Image(systemName: name).font(.system(size: 19)).foregroundStyle(.secondary)
                }
            }.frame(width: 34, height: 34).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.system(size: 14)).lineLimit(1).truncationMode(.middle)
                if item.isCommand && item.kind != item.name { Text(item.kind).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            Menu {
                if item.isCommand { Button("Edit…") { model.editCommand(position) } }
                Button("Move Up") { move(index - 1) }.disabled(index == 0)
                Button("Move Down") { move(index + 1) }.disabled(index + 1 == count)
                Divider()
                Button("Remove", role: .destructive) { model.store.remove(position) }
            } label: { Image(systemName: "ellipsis") }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 26)
            .disabled(!enabled)
            .accessibilityLabel("Actions for \(item.name)")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) { if index < count - 1 { Divider() } }
        .padding(.horizontal, 14)
    }
}
// MARK: - Login item

/// Thin wrapper over SMAppService for "launch at login".
enum LoginItem {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("FlowerHUD: login item change failed: \(error.localizedDescription)")
        }
    }
}
