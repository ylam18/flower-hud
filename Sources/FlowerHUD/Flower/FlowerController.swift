import AppKit
import SwiftUI

/// Gesture state, callbacks and all presentation live on the main run loop.
final class FlowerController {
    var onSelect: ((PetalItem) -> Void)?
    let panel = FlowerPanel(size: FlowerLayout.panelSize)
    let model = FlowerModel()
    let previewPanel = PreviewPanel()
    let previewModel = PreviewModel()

    private let itemsProvider: () -> [PetalItem]
    private let themeProvider: () -> FlowerTheme
    private let icons: PetalIcons
    private let access: WindowEnumerator.Access
    private let source: WindowCapture.Source
    private let discovery = LatestWork<[WindowEnumerator.OpenWindow]>()
    private let capture = LatestWork<WindowCapture.Thumbnail?>()

    private var center = CGPoint.zero
    private var current: GestureSelection?
    private var requestedApp: Int?
    private var fanDrawn = false
    private var hover: UUID?
    private var previewCache: [UUID: NSImage] = [:]

    init(itemsProvider: @escaping () -> [PetalItem], themeProvider: @escaping () -> FlowerTheme,
         icons: PetalIcons = PetalIcons(), access: WindowEnumerator.Access = .init(),
         source: WindowCapture.Source = .init()) {
        self.itemsProvider = itemsProvider
        self.themeProvider = themeProvider
        self.icons = icons
        self.access = access
        self.source = source
        model.onDraw = { [weak self] session, fan in
            guard let self, let fan, session == self.model.session,
                  fan == self.model.subItems.first?.id, self.current != nil else { return }
            self.fanDrawn = true
            // Avoid mutating SwiftUI during a draw. Re-check the exact fan on return.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.fanDrawn, fan == self.model.subItems.first?.id else { return }
                self.updatePreview()
            }
        }

        let hosting = NSHostingView(rootView: FlowerView(model: model))
        hosting.frame = panel.contentView!.bounds
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
        let preview = NSHostingView(rootView: PreviewView(model: previewModel))
        preview.autoresizingMask = [.width, .height]
        previewPanel.contentView = preview
    }

    func prepareIcons() {
        icons.prepare(itemsProvider()) { _ in }
    }

    func show(at point: CGPoint) {
        cancel()
        let items = itemsProvider()
        guard !items.isEmpty else {
            NSSound.beep()
            return
        }
        center = point
        current = GestureSelection(point, from: center)
        let session = UUID()
        model.session = session
        model.theme = themeProvider()
        model.highlightedIndex = nil
        model.icons = icons.icons(for: items)
        model.items = items
        icons.prepare(items) { [weak self] prepared in
            guard let self, self.current != nil, self.model.session == session,
                  self.model.icons != prepared else { return }
            self.model.icons = prepared
        }

        // Reserve the gesture synchronously, then leave the global event tap
        // before asking the window server to order or draw anything.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.current != nil, self.model.session == session else { return }
            let half = FlowerLayout.panelSize / 2
            self.panel.setFrameOrigin(CGPoint(x: point.x - half, y: point.y - half))
            self.panel.orderFrontRegardless()
            self.panel.contentView?.layoutSubtreeIfNeeded()
            self.model.visible = true
        }
    }

    func hideAndSelect(at point: CGPoint) {
        guard current != nil else { return }
        // No discovery or capture on release. Until first draw, even an already
        // populated fan must yield to the primary direction at the release point.
        let last = GestureSelection(point, from: center)
        let selection: PetalItem?
        if fanDrawn, let anchor = model.expandedIndex,
           let index = last.window(anchor: anchor, apps: model.items.count, windows: model.subItems.count) {
            selection = model.subItems[index]
        } else {
            selection = last.primary(count: model.items.count).map { model.items[$0] }
        }
        cancel()
        if let selection { onSelect?(selection) }
    }

    func cancel() {
        guard current != nil else { return }
        current = nil
        collapse()
        model.visible = false
        let session = model.session
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
            guard let self, self.model.session == session, self.current == nil else { return }
            self.panel.orderOut(nil)
        }
    }

    func move(to point: CGPoint) {
        guard current != nil else { return }
        let sample = GestureSelection(point, from: center)
        current = sample

        if fanDrawn, let anchor = model.expandedIndex,
           let index = sample.window(anchor: anchor, apps: model.items.count, windows: model.subItems.count) {
            if model.subHighlightedIndex != index {
                model.subHighlightedIndex = index
                updatePreview()
            }
            return
        }

        let primary = sample.primary(count: model.items.count)
        if requestedApp != nil,
           primary != requestedApp || sample.distance < FlowerLayout.collapseThreshold {
            collapse()
        }
        if model.highlightedIndex != primary { model.highlightedIndex = primary }
        if let anchor = model.expandedIndex {
            // Results arrived, but no native draw yet. Aim can still change.
            let index = sample.window(anchor: anchor, apps: model.items.count, windows: model.subItems.count)
            if model.subHighlightedIndex != index { model.subHighlightedIndex = index }
        } else if let primary, requestedApp == nil, sample.distance >= FlowerLayout.expandThreshold,
                  case .launchApp(let app) = model.items[primary].action {
            expand(app, at: primary)
        }
    }

    private func expand(_ app: AppItem, at anchor: Int) {
        requestedApp = anchor
        discovery.submit(target: app.url.path, { [access] in
            WindowEnumerator.windows(for: app, access: access)
        }, publish: { [weak self] windows in
            guard let self, let sample = self.current, self.requestedApp == anchor else { return }
            var items = windows.map {
                PetalItem(name: $0.title, action: .focusWindow(WindowRef(element: $0.element, pid: $0.pid)),
                          symbolName: "macwindow")
            }
            items.append(PetalItem(name: "New Window", action: .newWindow(app),
                                   symbolName: "plus.rectangle.on.rectangle"))
            self.model.subItems = items
            self.model.subHighlightedIndex = sample.window(anchor: anchor, apps: self.model.items.count,
                                                          windows: items.count)
            self.model.expandedIndex = anchor
        })
    }

    private func collapse() {
        guard requestedApp != nil else { return }
        discovery.cancel()
        requestedApp = nil
        fanDrawn = false
        model.expandedIndex = nil
        model.subHighlightedIndex = nil
        model.subItems = []
        clearPreview()
        previewCache.removeAll()
    }

    private func clearPreview() {
        capture.cancel()
        hover = nil
        guard previewModel.image != nil else { return }
        previewPanel.orderOut(nil)
        previewModel.visible = false
        previewModel.image = nil
    }

    private func updatePreview() {
        guard let index = model.subHighlightedIndex,
              case .focusWindow(let ref) = model.subItems[index].action else {
            clearPreview()
            return
        }
        let id = model.subItems[index].id
        guard hover != id else { return }
        clearPreview()
        hover = id   // Includes failed requests, until the pointer actually leaves.
        if let image = previewCache[id] {
            presentPreview(image, forSubIndex: index)
            return
        }

        let scale = NSScreen.screens.first { $0.frame.contains(center) }?.backingScaleFactor ?? 1
        capture.submit({ [source] in
            await WindowCapture.image(for: ref.element, scale: scale, source: source)
        }, publish: { [weak self] thumbnail in
            guard let self, self.hover == id, let thumbnail else { return }
            let image = NSImage(cgImage: thumbnail.pixels, size: thumbnail.points)
            self.previewCache[id] = image
            self.presentPreview(image, forSubIndex: index)
        })
    }

    private func presentPreview(_ image: NSImage, forSubIndex j: Int) {
        previewModel.theme = model.theme
        previewModel.image = image
        previewModel.visible = true
        let chrome = 2 * (PreviewView.framePadding + PreviewView.shadowPadding)
        let size = NSSize(width: image.size.width + chrome, height: image.size.height + chrome)
        previewPanel.setContentSize(size)
        previewPanel.setFrameOrigin(previewOrigin(forSubIndex: j, panelSize: size))
        previewPanel.contentView?.displayIfNeeded()
        previewPanel.orderFrontRegardless()
    }

    /// Screen-space origin for the preview: push the card radially outward from the sub-petal so it
    /// sits beyond the ring (never covering a petal), then clamp so it stays fully on screen.
    private func previewOrigin(forSubIndex j: Int, panelSize: NSSize) -> CGPoint {
        guard let e = model.expandedIndex else {
            return CGPoint(x: center.x - panelSize.width / 2, y: center.y - panelSize.height / 2)
        }
        let base = FlowerLayout.angle(for: e, count: model.items.count)
        let a = FlowerLayout.subAngle(for: j, count: model.subItems.count, base: base)

        // Unit vector along the petal's direction (CGFloat to disambiguate cos/sin overloads).
        let ux = CGFloat(cos(a))
        let uy = CGFloat(sin(a))

        // Sub-petal center in AppKit screen coords (y up), then the card center pushed outward by
        // the petal's radius plus the card's bounding radius so the two never overlap.
        let petalX = center.x + ux * FlowerLayout.subRadius
        let petalY = center.y + uy * FlowerLayout.subRadius
        let push = FlowerLayout.subPetalSize / 2 + 10 + hypot(panelSize.width, panelSize.height) / 2
        var origin = CGPoint(x: petalX + ux * push - panelSize.width / 2,
                             y: petalY + uy * push - panelSize.height / 2)

        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.main
        if let frame = screen?.frame {
            origin.x = min(max(origin.x, frame.minX + 4), frame.maxX - panelSize.width - 4)
            origin.y = min(max(origin.y, frame.minY + 4), frame.maxY - panelSize.height - 4)
        }
        return origin
    }
}
