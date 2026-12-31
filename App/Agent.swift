import AppKit
import SwiftUI

@MainActor
final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
}

@main
@MainActor
final class Agent: NSResponder, NSApplicationDelegate, NSWindowDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = Agent()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    #if DEBUG
    private let model = Store(isolated:CommandLine.arguments.contains("--inspect"))
    #else
    private let model = Store()
    #endif
    private var item: NSStatusItem!
    private let panel = KeyPanel(contentRect: .zero, styleMask: [.borderless,.nonactivatingPanel,.fullSizeContentView], backing: .buffered, defer: false)
    private var settings: NSWindow?
    private var phase = PanelState.closed
    private var pending: Task<Void,Never>?
    private var heartbeat: Timer?
    private var keyMonitor: Any?
    private var buttonInside = false
    private var panelInside = false
    private var suppressClick = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let b = item.button else { return }
        b.target = self
        b.action = #selector(clicked)
        b.sendAction(on: [.leftMouseUp,.rightMouseUp])
        b.setAccessibilityLabel("Snowbar")
        b.addTrackingArea(tracking(b))
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.delegate = self
        let host = NSHostingView(rootView: Dashboard(model: model))
        host.sizingOptions = []
        host.addTrackingArea(tracking(host))
        panel.contentView = host
        model.settings = { [weak self] in self?.showSettings() }
        model.changed = { [weak self] in self?.updateItem() }
        model.pin = { [weak self] in self?.present(.pinned) }
        updateItem()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] e in
            let handled = MainActor.assumeIsolated {
                guard let self, self.panel.isVisible else { return false }
                if e.type == .keyDown && e.keyCode == 53 && self.panel.isKeyWindow {
                    self.dismiss()
                    return true
                }
                if e.type == .leftMouseDown && e.window === self.panel && self.phase == .hoverOpen {
                    self.present(.pinned)
                }
                return false
            }
            return handled ? nil : e
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector:#selector(wake), name:NSWorkspace.didWakeNotification, object:nil)
        NotificationCenter.default.addObserver(self, selector:#selector(reposition), name:NSApplication.didChangeScreenParametersNotification, object:nil)
        heartbeat = Timer.scheduledTimer(withTimeInterval: 60, repeats:true) { [weak self] _ in
            Task { @MainActor in self?.wake() }
        }
        heartbeat?.tolerance = 6
        #if DEBUG
        if CommandLine.arguments.contains("--inspect") { inspect(); return }
        #endif
        model.refreshDue()
        if model.favorites.isEmpty { DispatchQueue.main.asyncAfter(deadline:.now()+0.35) { self.present(.pinned) } }
    }

    func tracking(_ view:NSView) -> NSTrackingArea {
        NSTrackingArea(rect:.zero, options:[.activeAlways,.inVisibleRect,.mouseEnteredAndExited], owner:self, userInfo:["button":view is NSStatusBarButton])
    }
    override func mouseEntered(with event:NSEvent) { crossing(event, entered:true) }
    override func mouseExited(with event:NSEvent) { crossing(event, entered:false) }
    private func crossing(_ event:NSEvent, entered:Bool) {
        let onButton = event.trackingArea?.userInfo?["button"] as? Bool == true
        if onButton { buttonInside = entered } else { panelInside = entered }
        pending?.cancel()
        if phase == .pinned { return }
        let open = buttonInside || panelInside
        if open && (!model.hover || !buttonInside || phase != .closed) { return }
        pending = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for:.milliseconds(open ? self.model.delay : 400))
            guard !Task.isCancelled, self.phase != .pinned else { return }
            var next = self.phase
            if open && self.buttonInside && self.model.hover { next.enter() }
            if !open && !self.buttonInside && !self.panelInside { next.leave() }
            if next != self.phase {
                if next == .closed { self.dismiss() } else { self.present(next) }
            }
        }
    }
    @objc func clicked() {
        pending?.cancel()
        if NSApp.currentEvent?.type == .rightMouseUp {
            dismiss()
            let menu = NSMenu()
            for (label, action, key) in [("Refresh",#selector(refresh),"r"),("Settings…",#selector(showSettings),","),("About Snowbar",#selector(about),""),("Quit Snowbar",#selector(quit),"q")] {
                menu.addItem(withTitle:label,action:action,keyEquivalent:key).target = self
            }
            if let b = item.button { menu.popUp(positioning:nil, at:NSPoint(x:0,y:b.bounds.maxY+4), in:b) }
        } else if suppressClick { suppressClick = false }
        else {
            var next = phase
            next.click()
            if next == .closed { dismiss() } else { present(next) }
        }
    }
    private var lastBarText:String?
    private var lastBarMode:BarLabel?
    private func snowfallImage(_ text:String) -> NSImage? {
        // A single template lets macOS tint both symbols and the amount together.
        let row = HStack(spacing:4) {
            Image(systemName:"snowflake").font(.system(size:13,weight:.medium))
            Text(text).font(.system(size:13,weight:.medium)).fixedSize()
            Image(systemName:"mountain.2.fill").font(.system(size:12))
        }.foregroundStyle(.black).frame(height:18)
        let renderer = ImageRenderer(content:row)
        renderer.scale = 2
        let image = renderer.nsImage
        image?.isTemplate = true
        return image
    }
    private func updateItem() {
        guard let b = item?.button else { return }
        let (text, description) = model.status
        let mode = model.options.label
        if text != lastBarText || mode != lastBarMode {
            if mode == .forecast, !text.isEmpty, let badge = snowfallImage(text) {
                b.title = ""
                b.imagePosition = .imageOnly
                b.image = badge
            } else {
                b.image = NSImage(systemSymbolName:"snowflake",accessibilityDescription:"Snowbar")
                b.imagePosition = .imageLeading
                b.title = text.isEmpty ? "" : " " + text
            }
            lastBarText = text
            lastBarMode = mode
            DispatchQueue.main.async { self.reposition() }
        }
        b.setAccessibilityLabel("Snowbar, " + description)
        b.toolTip = description
    }
    @objc private func reposition() {
        guard phase != .closed, let b = item.button, let window = b.window, let screen = window.screen ?? NSScreen.main else { return }
        let rect = window.convertToScreen(b.convert(b.bounds,to:nil))
        let frame = screen.visibleFrame.insetBy(dx:6,dy:6)
        let top = min(frame.maxY,rect.minY-5)
        let size = NSSize(width:min(392,frame.width),height:min(624,max(140,top-frame.minY)))
        let x = min(max(frame.minX, rect.midX-size.width/2),frame.maxX-size.width)
        panel.setFrame(NSRect(x:x,y:max(frame.minY,top-size.height),width:size.width,height:size.height),display:true)
    }
    private func present(_ state:PanelState) {
        pending?.cancel()
        if phase == .closed { model.onOpen() }
        phase = state
        reposition()
        if state == .pinned { panel.makeKeyAndOrderFront(nil) } else { panel.orderFrontRegardless() }
    }
    private func dismiss() {
        pending?.cancel()
        phase = .closed
        panelInside = false
        panel.orderOut(nil)
    }
    func windowDidResignKey(_ notification:Notification) {
        guard phase == .pinned, notification.object as? NSWindow === panel else { return }
        if let w = item.button?.window, w.frame.contains(NSEvent.mouseLocation), NSEvent.pressedMouseButtons != 0 {
            suppressClick = true
            DispatchQueue.main.asyncAfter(deadline:.now()+0.5) { self.suppressClick = false }
        }
        dismiss()
    }
    @objc private func showSettings() {
        dismiss()
        if settings == nil {
            let w = NSWindow(contentRect:NSRect(x:0,y:0,width:544,height:536),styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
            w.isReleasedWhenClosed = false
            w.title = "Snowbar Settings"
            w.contentView = NSHostingView(rootView: Preferences(model:model))
            w.center()
            settings = w
        }
        NSApp.activate(ignoringOtherApps:true)
        settings?.makeKeyAndOrderFront(nil)
    }
    @objc private func wake() { model.refreshDue(); updateItem() }
    @objc private func refresh() { model.reload() }
    @objc private func about() { NSApp.activate(ignoringOtherApps:true); NSApp.orderFrontStandardAboutPanel(nil) }
    @objc private func quit() { NSApp.terminate(nil) }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows:Bool) -> Bool { present(.pinned); return true }
    func applicationWillTerminate(_ notification: Notification) {
        pending?.cancel()
        heartbeat?.invalidate()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        NSStatusBar.system.removeStatusItem(item)
    }
    #if DEBUG
    private func capture(_ window:NSWindow?,_ name:String) {
        guard let view = window?.contentView else { return }
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { return }
        view.cacheDisplay(in:view.bounds,to:rep)
        if let png = rep.representation(using:.png,properties:[:]) {
            print("PNG",name,png.base64EncodedString())
        }
    }
    // Exercise the actual panel's hit-tested views with local events only.
    private func inspectFavorites() async {
        func find(_ v:NSView)->FavoriteScrollView? {
            if let s=v as? FavoriteScrollView {return s}
            for child in v.subviews {if let s=find(child) {return s}}
            return nil
        }
        func settle() async {try? await Task.sleep(for:.milliseconds(240))}
        let first=model.favorites[0]
        for id in ["whiteface","stowe","vail","keystone","park-city","whistler"] {
            model.add(Resort.catalog.first{$0.id==id}!)
        }
        await settle()
        let root=panel.contentView!,strip=find(root)!,row=strip.documentView!
        let end=row.subviews.last!
        func wheel(_ dy:Int32,_ dx:Int32=0) {
            let point=strip.convert(NSPoint(x:strip.bounds.midX,y:14),to:nil)
            let target=root.hitTest(root.superview!.convert(point,from:nil))!
            let wheel=CGEvent(scrollWheelEvent2Source:nil,units:.line,wheelCount:2,wheel1:dy,wheel2:dx,wheel3:0)!
            target.scrollWheel(with:NSEvent(cgEvent:wheel)!)
        }
        func check(_ ok:Bool,_ name:String) {
            precondition(ok,name)
            print("PASS",name)
        }
        check(strip.documentVisibleRect.contains(end.frame),"newly added Whistler is visible")
        model.select(first)
        await settle()
        check(strip.documentVisibleRect.contains(row.subviews[0].frame),"selecting home reveals it")
        wheel(-1)
        check(strip.documentVisibleRect.minX>0,"vertical wheel moves favorites horizontally")
        for _ in 0..<40 { wheel(-1) }
        await settle()
        check(strip.documentVisibleRect.contains(end.frame) && model.resort==first,"reach last button without switching forecasts")
        capture(panel,"favorites-wheel")
        let pt=end.convert(NSPoint(x:end.bounds.midX,y:14),to:nil)
        for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
            let e=NSEvent.mouseEvent(with:type,location:pt,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:panel.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
            panel.sendEvent(e)
        }
        await settle()
        check(model.resort?.id=="whistler","click selects Whistler")
        capture(panel,"favorites-selected")
        for _ in 0..<40 { wheel(1) }
        check(strip.documentVisibleRect.minX==0,"reverse wheel stops at first resort")
        wheel(0,-1)
        check(strip.documentVisibleRect.minX>0,"horizontal wheel still works")
        model.options.remember=true
        model.onOpen()
        await settle()
        check(strip.documentVisibleRect.contains(end.frame),"remembered resort visible on reopen after scrolling away")
        model.options.remember=false
        model.onOpen()
        await settle()
        check(strip.documentVisibleRect.contains(row.subviews[0].frame),"home visible on reopen when remember is off")
        model.options.favorites=Resort.catalog
        model.select(Resort.catalog[0])
        await settle()
        for _ in 0..<200 { wheel(-1) }
        check(strip.documentVisibleRect.contains(row.subviews.last!.frame),"reach end of full catalog")
        model.options.favorites=[first]
        model.select(first)
        await settle()
        wheel(-1)
        check(strip.documentVisibleRect.minX==0,"no movement with a single resort")
    }
    private func inspect() {
        Task {
            func settle() async { try? await Task.sleep(for:.milliseconds(440)) }
            await settle()
            self.present(.hoverOpen)
            await settle()
            print("hover panel", self.panel.isVisible, self.panel.frame, "status", self.item.button?.window?.frame as Any)
            self.clicked()
            print("pin",self.phase, self.panel.isKeyWindow)
            self.capture(panel,"onboarding")
            self.model.options.theme = .dark
            self.model.demoForecast()
            await settle()
            if CommandLine.arguments.contains("--favorites") {
                await self.inspectFavorites()
                self.quit()
                return
            }
            self.capture(panel,"dashboard")
            if CommandLine.arguments.contains("--history") {
                self.quit()
                return
            }
            self.capture(self.item.button?.window,"menu-forecast")
            print("forecast badge", self.model.status.0, self.item.button?.image?.size as Any, self.item.button?.image?.isTemplate as Any)
            self.model.inspectMap=true
            await settle()
            self.capture(panel,"hunter-panel")
            self.model.inspectMap=false
            let test=NSPanel(contentRect:NSRect(x:panel.frame.minX,y:panel.frame.minY,width:390,height:480),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            for (r,dark,sample) in Resort.catalog.prefix(4).map({ ($0,true,false) }) + [(Resort.catalog[3],false,false),(Resort.catalog[1],false,false),(Resort.catalog[1],true,true)] {
                self.model.previewTrail=sample
                let ink=Ink(dark:dark,contrast:false)
                test.contentView=NSHostingView(rootView:TrailCard(model:model,r:r,ink:ink)
                    .frame(width:362).padding(14).background(ink.background).foregroundStyle(ink.main).tint(ink.accent)
                    .environment(\.colorScheme,dark ? .dark:.light))
                test.orderFrontRegardless()
                await settle()
                self.capture(test,sample ? "trail-map":"ridge-"+r.id+(dark ? "":"-light"))
            }
            self.model.previewTrail=false
            if CommandLine.arguments.contains("--epic") {
                for r in Resort.catalog.dropFirst(4) {
                    let ink=Ink(dark:true,contrast:false)
                    test.contentView=NSHostingView(rootView:TrailCard(model:model,r:r,ink:ink)
                        .frame(width:362).padding(14).background(ink.background).foregroundStyle(ink.main).tint(ink.accent)
                        .environment(\.colorScheme,.dark))
                    try? await Task.sleep(for:.milliseconds(r.id=="whistler" ? 850:340))
                    self.capture(test,"epic-"+r.id)
                    let total=MapScene.areaCount(r.id)
                    for view in 1..<total {
                        model.inspectView=view
                        try? await Task.sleep(for:.milliseconds(160))
                        self.capture(test,"epic-"+r.id+"-"+String(view))
                    }
                    model.inspectView=0
                }
            }
            test.orderOut(nil)
            self.model.options.theme = .light
            self.model.options.metric = true
            await settle()
            self.capture(panel,"metric")
            self.model.compare = true
            await settle()
            self.capture(panel,"comparison")
            self.model.compare = false
            self.model.options.theme = .dark
            self.model.snapshots.removeAll()
            self.model.errors[self.model.currentKey] = "Network unavailable"
            await settle()
            self.capture(panel,"offline")
            if self.panel.isVisible { self.clicked() }
            print("closed", !self.panel.isVisible)
            self.showSettings()
            await settle()
            print("settings", self.settings?.isVisible == true)
            self.capture(settings,"settings")
            self.model.settingsTab=3
            await settle()
            self.capture(settings,"trail-settings")
            self.quit()
        }
    }
    #endif
}
