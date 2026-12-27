import AppKit
import SwiftUI
import UniformTypeIdentifiers

@main
enum CtransApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let controller = ApplicationController()
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }
}

@MainActor
final class ApplicationController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model: TranslatorModel
    let panel: TranslatePanel
    let capture = CaptureService()
    private let selection = SelectionService()
    private let shortcuts = GlobalShortcuts()
    private let badge = SelectionBadge()
    private let notice = BriefNotice()
    private var statusItem: NSStatusItem?
    private var selectionTask: Task<Void, Never>?
    private var captureTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    private var wasTransient = false
    private var manualFrame: NSRect?
    private var promptInProgress = false
    private var permissionTimer: Timer?
    private var requestedPermissions = Set<PrivacyAccess>()
    private var permissionState: (Bool, Bool)?
    private let frameKey = "translator.manualFrame"
    private var isUnderTest = false

    override init() {
        #if DEBUG
            let underTest = CommandLine.arguments.contains("--ui-audit")
            isUnderTest = underTest
            if underTest {
                let defaults = UserDefaults(suiteName: "app.ctrans.audit." + UUID().uuidString)!
                model = TranslatorModel(defaults: defaults, historyURL: nil)
            } else {
                model = TranslatorModel()
            }
        #else
            model = TranslatorModel()
        #endif
        panel = TranslatePanel(
            contentRect: NSRect(x: 0, y: 0, width: 510, height: 480),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        configurePanel()
        model.perform = { [weak self] in self?.perform($0) }
        model.invalidateExternalRead = { [weak self] in
            self?.selectionTask?.cancel()
            self?.loadTask?.cancel()
        }
        configureMainMenu()
        #if DEBUG
            if isUnderTest {
                show()
                Task { await UIAudit.run(self) }
                return
            }
        #endif
        NSApp.servicesProvider = self
        configureStatusItem()
        registerShortcuts()
        refreshPermissions()
        show()
    }

    private func configurePanel() {
        panel.delegate = self
        panel.title = "Ctrans"
        panel.isReleasedWhenClosed = false
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.titlebarSeparatorStyle = .none
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = false
        panel.level = .normal
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.minSize = NSSize(width: 436, height: 433)
        panel.maxSize = NSSize(width: 1_120, height: 1_300)
        panel.contentView = FrostedPanelContent(
            content: TranslatorView(model: model),
            frame: NSRect(origin: .zero, size: panel.frame.size))
        panel.setContentSize(NSSize(width: 510, height: 480))
        panel.center()
        if !isUnderTest, model.preferences.rememberPosition, let stored = UserDefaults.standard.string(forKey: frameKey)
        {
            let rect = NSRectFromString(stored)
            if rect.width >= panel.minSize.width, rect.height >= panel.minSize.height,
                rect.width <= panel.maxSize.width, rect.height <= panel.maxSize.height,
                NSScreen.screens.contains(where: { $0.visibleFrame.contains(rect) })
            {
                panel.setFrame(rect, display: false)
            }
        }
        manualFrame = panel.frame
        panel.onEscape = { [weak self] in self?.escape() }
        panel.onShortcut = { [weak self] event in self?.handleKeys(event) ?? false }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if captureTask == nil { show() }
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if !isUnderTest { refreshPermissions() }
    }

    func applicationDidResignActive(_ notification: Notification) {
        if wasTransient, !model.pinned, !promptInProgress, panel.attachedSheet == nil,
            model.page == .translate, model.state != .preparing, captureTask == nil
        {
            panel.orderOut(nil)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        saveFrame()
        selection.stopMonitoring()
        badge.hide()
        shortcuts.unregisterAll()
        selectionTask?.cancel()
        captureTask?.cancel()
        loadTask?.cancel()
        model.resetWork()
        permissionTimer?.invalidate()
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { hide(); return false }
    func windowDidEndLiveResize(_ notification: Notification) { saveFrame() }
    func windowDidMove(_ notification: Notification) { saveFrame() }

    private func saveFrame() {
        guard !isUnderTest, !wasTransient, panel.isVisible, !panel.isMiniaturized else { return }
        manualFrame = panel.frame
        if model.preferences.rememberPosition {
            UserDefaults.standard.set(NSStringFromRect(panel.frame), forKey: frameKey)
        } else {
            UserDefaults.standard.removeObject(forKey: frameKey)
        }
    }

    func show(at point: NSPoint? = nil, page: Page = .translate) {
        badge.hide()
        selectionTask?.cancel()
        model.page = page
        if let point, !model.pinned {
            if !wasTransient { saveFrame() }
            let wasAlreadyOpen = wasTransient && panel.isVisible
            wasTransient = true
            model.compact = true
            panel.minSize = NSSize(width: 436, height: 371)
            if let screen = WindowPosition.screen(at: point) {
                let size = wasAlreadyOpen ? panel.frame.size : NSSize(width: 450, height: 391)
                let origin = WindowPosition.near(point, size: size, on: screen.visibleFrame)
                panel.setFrame(NSRect(origin: origin, size: size), display: true)
            }
        } else if point == nil {
            let restore = wasTransient
            model.compact = false
            panel.minSize = NSSize(width: 436, height: 433)
            if restore, let manualFrame, model.preferences.rememberPosition,
                NSScreen.screens.contains(where: { $0.visibleFrame.contains(manualFrame) })
            {
                panel.setFrame(manualFrame, display: false)
            } else if restore || (!model.preferences.rememberPosition && !panel.isVisible) {
                panel.setContentSize(NSSize(width: 510, height: 480))
                panel.center()
            }
            wasTransient = false
        }
        if panel.isMiniaturized { panel.deminiaturize(nil) }
        if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(panel.frame) }) { panel.center() }
        panel.level = model.pinned || wasTransient ? .floating : .normal
        if NSApp.isHidden { NSApp.unhide(nil) }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        if page == .translate { model.focus() }
    }

    func hide() {
        saveFrame()
        model.resetWork()
        loadTask?.cancel()
        badge.hide()
        panel.orderOut(nil)
        if NSApp.isActive && !isUnderTest { NSApp.deactivate() }
    }

    private func escape() {
        if model.page != .translate {
            model.page = .translate; model.focus()
        } else if model.state.busy {
            model.resetWork()
        } else {
            hide()
        }
    }

    private func perform(_ action: AppAction) {
        switch action {
        case let .quick(kind): run(kind)
        case .paste: paste()
        case .openImage: chooseImage()
        case let .pasteImage(image): model.recognize(image, capture: capture)
        case let .drop(url): importImage(url)
        case .pin:
            model.pinned.toggle()
            panel.level = model.pinned || wasTransient ? .floating : .normal
        case .close: escape()
        case .quit: NSApp.terminate(nil)
        case .guide:
            if let guide = Bundle.main.url(forResource: "Guide", withExtension: "html") {
                NSWorkspace.shared.open(guide)
            } else {
                model.notify("可在项目的 Docs 目录查看使用说明。")
            }
        case .shortcutsChanged: registerShortcuts()
        case .monitorChanged: updateMonitor()
        case let .requestAccess(kind): requestPermission(kind)
        case let .openPrivacy(kind): openPrivacy(kind)
        case .confirmOnline: confirmOnline()
        }
    }

    private func registerShortcuts() {
        guard !isUnderTest else { return }
        shortcuts.unregisterAll()
        var conflicts = Set<QuickAction>()
        for item in QuickAction.allCases {
            let binding = model.preferences[item]
            guard binding.modifiers != .off else { continue }
            let ok = shortcuts.register(key: binding.letter, modifiers: binding.modifiers.flags) { [weak self] in
                self?.run(item)
            }
            if !ok { conflicts.insert(item) }
        }
        let blocked = conflicts
        // Publish after SwiftUI finishes committing the Settings binding.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.model.conflicts != blocked else { return }
            self.model.conflicts = blocked
            if !blocked.isEmpty { self.model.notify("部分快捷键已被占用，请在设置中更改。") }
        }
    }

    private func run(_ item: QuickAction) {
        guard captureTask == nil, !promptInProgress, panel.attachedSheet == nil else { return }
        badge.hide()
        selectionTask?.cancel()
        loadTask?.cancel()
        switch item {
        case .input:
            show()
            model.focus(selectAll: true)
        case .selection:
            let at = NSEvent.mouseLocation
            if NSApp.isActive, panel.isKeyWindow, let view = panel.firstResponder as? NSTextView,
                view.selectedRange().length > 0
            {
                let text = (view.string as NSString).substring(with: view.selectedRange())
                model.accept(text)
                return
            }
            guard selection.isAuthorized else { requestPermission(.selection); return }
            selectionTask = Task { [weak self] in
                guard let self else { return }
                do {
                    let text = try await self.selection.selectedText()
                    try Task.checkCancellation()
                    self.show(at: at)
                    self.model.accept(text)
                } catch {
                    guard !Task.isCancelled else { return }
                    if error as? SelectionError == .changed {
                        self.notice.show("选区已变更，请重新划词", success: false)
                        return
                    }
                    self.show(at: at)
                    self.model.fail(error.localizedDescription, access: self.selection.isAuthorized ? nil : .selection)
                }
            }
        case .screenshot, .ocrOnly:
            guard capture.isAuthorized else { requestPermission(.screen); return }
            startCapture(onlyCopy: item == .ocrOnly)
        }
    }

    private func startCapture(onlyCopy: Bool) {
        let previouslyVisible = panel.isVisible && !panel.isMiniaturized
        let origin = panel.frame
        let fromMainPanel = panel.isKeyWindow && !wasTransient
        let previousState = model.page
        panel.orderOut(nil)
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        captureTask = Task { [weak self] in
            guard let self else { return }
            defer { self.captureTask = nil }
            do {
                let image = try await self.capture.capture()
                try Task.checkCancellation()
                if onlyCopy {
                    let text = try await self.capture.recognize(image)
                    try Task.checkCancellation()
                    guard self.model.copy(text, message: "已复制识别文字") else {
                        self.show()
                        return
                    }
                    if previouslyVisible {
                        self.restoreAfterCapture(frame: origin, page: previousState)
                    } else {
                        self.notice.show("已复制 \(text.count) 个字符")
                    }
                } else {
                    self.show(at: fromMainPanel ? nil : NSEvent.mouseLocation)
                    self.model.recognize(image, capture: self.capture)
                }
            } catch is CancellationError {
                if previouslyVisible && !Task.isCancelled {
                    self.restoreAfterCapture(frame: origin, page: previousState)
                }
            } catch {
                self.show()
                let denied = error as? CaptureFailure == .permission || !self.capture.isAuthorized
                self.model.fail(error.localizedDescription, access: denied ? .screen : nil)
            }
        }
    }

    private func restoreAfterCapture(frame: NSRect, page: Page) {
        model.page = page
        panel.setFrame(frame, display: false)
        panel.makeKeyAndOrderFront(nil)
    }

    private func paste() {
        let pasteboard = NSPasteboard.general
        if let image = ImageLoader.pasteboardImage(pasteboard) {
            model.recognize(image, capture: capture)
        } else if let text = SelectionText.cleaned(pasteboard.string(forType: .string)) {
            model.accept(text)
        } else {
            model.notify("剪贴板中没有可翻译的文字或图片。")
        }
    }

    private func chooseImage() {
        let dialog = NSOpenPanel()
        dialog.allowedContentTypes = [.image]
        dialog.canChooseDirectories = false
        dialog.allowsMultipleSelection = false
        dialog.prompt = "识别并翻译"
        dialog.beginSheetModal(for: panel) { [weak self] response in
            if response == .OK, let url = dialog.url { self?.importImage(url) }
        }
    }

    private func importImage(_ url: URL) {
        loadTask?.cancel()
        model.resetWork()
        loadTask = Task { [weak self] in
            do {
                let image = try await Task.detached(priority: .userInitiated) { try ImageLoader.read(url) }.value
                guard let self, !Task.isCancelled else { return }
                self.model.recognize(image, capture: self.capture)
            } catch {
                guard !Task.isCancelled else { return }
                self?.model.fail((error as? ImageLoader.Failure ?? .unreadable).localizedDescription)
            }
        }
    }

    @objc func translateSelection(
        _ pasteboard: NSPasteboard, userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        guard let text = SelectionText.cleaned(pasteboard.string(forType: .string)) else {
            error.pointee = "未收到选中文字。" as NSString
            return
        }
        show(at: NSEvent.mouseLocation)
        model.accept(text)
    }

    private func confirmOnline() {
        guard panel.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "切换到 MyMemory 在线翻译？"
        alert.informativeText =
            "本次运行中，翻译会将输入的文字、选中文字或图片中识别出的文字发给 MyMemory。图片仅在本机处理。请勿发送敏感内容。匿名额度每天约 5,000 字符，重启后恢复 Apple 翻译。"
        alert.addButton(withTitle: "使用在线翻译")
        alert.addButton(withTitle: "取消")
        alert.beginSheetModal(for: panel) { [weak self] choice in
            if choice == .alertFirstButtonReturn { self?.model.selectProvider(.online, confirmed: true) }
        }
    }
}

extension ApplicationController {
    private func refreshPermissions() {
        let selectionOK = selection.isAuthorized
        let screenOK = capture.isAuthorized
        let old = permissionState
        permissionState = (selectionOK, screenOK)
        if old?.0 != selectionOK {
            model.authorizedSelection = selectionOK
            updateMonitor()
            if selectionOK { requestedPermissions.remove(.selection) }
        }
        if old?.1 != screenOK {
            model.authorizedScreen = screenOK
            if screenOK { requestedPermissions.remove(.screen) }
        }
        if let kind = model.permissionHint, (kind == .selection ? selectionOK : screenOK) {
            model.permissionHint = nil
            model.resetWork()
            model.notify("已允许" + kind.rawValue + "，可再次使用快捷键。")
        }
    }

    private func updateMonitor() {
        badge.hide()
        guard !isUnderTest, model.preferences.showSelectionButton, selection.isAuthorized else {
            selection.stopMonitoring()
            return
        }
        selection.startMonitoring { [weak self] text, location in
            guard let self, self.captureTask == nil, !self.promptInProgress, self.panel.attachedSheet == nil else {
                return
            }
            let source = NSWorkspace.shared.frontmostApplication?.processIdentifier
            self.badge.present(at: location) { [weak self] in
                guard let self, self.selection.isAuthorized,
                    source == NSWorkspace.shared.frontmostApplication?.processIdentifier
                else { return }
                self.show(at: location)
                self.model.accept(text)
            }
        }
    }

    private func requestPermission(_ kind: PrivacyAccess) {
        guard !isUnderTest else { return }
        refreshPermissions()
        if kind == .selection ? model.authorizedSelection : model.authorizedScreen {
            model.notify("已允许" + kind.rawValue)
            return
        }
        if requestedPermissions.contains(kind) { openPrivacy(kind); return }
        requestedPermissions.insert(kind)
        promptInProgress = true
        let inSettings = panel.isKeyWindow && model.page == .settings
        if !inSettings {
            show()
            let message =
                kind == .selection
                ? "允许「Ctrans」使用辅助功能后，在其他应用中选中文字，点击「译」或按划词快捷键。"
                : "允许「Ctrans」录制屏幕后，再次框选需要翻译的区域。也可以直接打开图片。"
            model.fail(message, access: kind)
        }
        if kind == .selection { selection.requestAccess() } else { _ = capture.requestAccess() }
        promptInProgress = false
        refreshPermissions()
        watchPermissionChange()
    }

    private func openPrivacy(_ kind: PrivacyAccess) {
        let pane = kind == .selection ? "Privacy_Accessibility" : "Privacy_ScreenCapture"
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane) {
            NSWorkspace.shared.open(url)
        }
        watchPermissionChange()
    }

    private func watchPermissionChange() {
        permissionTimer?.invalidate()
        let deadline = Date().addingTimeInterval(90)
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.6, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, Date() < deadline else { timer.invalidate(); return }
                self.refreshPermissions()
                if self.requestedPermissions.isEmpty { timer.invalidate() }
            }
        }
    }

    private func configureStatusItem() {
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = status.button else { return }
        button.image = NSImage(systemSymbolName: "character.bubble", accessibilityDescription: "Ctrans")
        button.image?.isTemplate = true
        button.image?.size = NSSize(width: 20, height: 18)
        if button.image == nil { button.title = "译" }
        button.toolTip = "Ctrans · 点击打开，右键显示菜单"
        button.target = self
        button.action = #selector(statusClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = status
    }

    @objc private func statusClicked(_ button: NSStatusBarButton) {
        guard captureTask == nil else { return }
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            let menu = makeStatusMenu()
            statusItem?.menu = menu
            button.performClick(nil)
            statusItem?.menu = nil
        } else if panel.isKeyWindow, panel.isVisible, !panel.isMiniaturized {
            hide()
        } else {
            show()
        }
    }

    private func makeStatusMenu() -> NSMenu {
        let menu = NSMenu()
        for item in QuickAction.allCases {
            let binding = model.preferences[item]
            let shortcut =
                model.conflicts.contains(item) ? " · 已占用" : (binding.modifiers == .off ? "" : "    " + binding.display)
            let entry = menu.addItem(
                withTitle: item.title + shortcut, action: #selector(runMenuAction(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = item.rawValue
            entry.image = NSImage(
                systemSymbolName: item == .selection ? "text.cursor" : item.symbol, accessibilityDescription: nil)
        }
        menu.addItem(.separator())
        add(menu, "打开图片…", #selector(openImageMenu), symbol: "photo")
        add(menu, "历史与收藏", #selector(showHistory), symbol: "clock.arrow.circlepath")
        add(menu, "设置…", #selector(showSettings), symbol: "gearshape")
        add(menu, "使用说明", #selector(showGuide), symbol: "questionmark.circle")
        menu.addItem(.separator())
        add(menu, "退出 Ctrans", #selector(quitMenu), key: "q")
        return menu
    }

    @objc private func runMenuAction(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let action = QuickAction(rawValue: id) else { return }
        run(action)
    }
    @objc private func showSettings() { show(page: .settings) }
    @objc private func showHistory() { show(page: .history) }
    @objc private func showGuide() { perform(.guide) }
    @objc private func openImageMenu() { show(); chooseImage() }
    @objc private func quitMenu() { NSApp.terminate(nil) }

    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, key: String = "", symbol: String? = nil) {
        let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        entry.target = self
        if let symbol { entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }

    private func configureMainMenu() {
        let menu = NSMenu()
        let appMenu = NSMenu(title: "Ctrans")
        menu.addItem(withTitle: "Ctrans", action: nil, keyEquivalent: "").submenu = appMenu
        add(appMenu, "设置…", #selector(showSettings), key: ",")
        appMenu.addItem(.separator())
        add(appMenu, "退出 Ctrans", #selector(quitMenu), key: "q")
        let edit = NSMenu(title: "编辑")
        menu.addItem(withTitle: "编辑", action: nil, keyEquivalent: "").submenu = edit
        for (name, selector, key) in [
            ("撤销", "undo:", "z"), ("重做", "redo:", "Z"), ("剪切", "cut:", "x"),
            ("复制", "copy:", "c"), ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a"),
        ] { edit.addItem(withTitle: name, action: Selector(selector), keyEquivalent: key) }
        NSApp.mainMenu = menu
    }

    private func handleKeys(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if event.keyCode == 53, flags.isEmpty { escape(); return true }
        guard flags == .command || flags == [.command, .shift] else { return false }
        let key = event.charactersIgnoringModifiers?.lowercased()
        if flags == [.command, .shift] {
            if key == "c", model.page == .translate, let record = model.result {
                model.copy(record.translation, message: "译文已复制")
                return true
            }
            if key == "v" { model.page = .translate; paste(); return true }
            return false
        }
        switch key {
        case "w": hide()
        case "q": NSApp.terminate(nil)
        case ",": showSettings()
        case "y": model.page = model.page == .history ? .translate : .history
        case "p": perform(.pin)
        case "o": openImageMenu()
        case "k" where model.page == .translate: model.clear()
        case "t" where model.page == .translate: model.swap()
        case "r" where model.page == .translate: model.retry()
        case "i": model.page = .translate; model.focus()
        case "\r" where model.page == .translate: model.retry()
        default: return false
        }
        return true
    }
}
