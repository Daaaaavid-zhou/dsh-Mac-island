import AppKit
import QuartzCore

@MainActor
extension IslandWindowController {
    // MARK: - 消息到达与分组

    /// 收到一条来自数据库或合成自测的消息。返回 false 时不展示，也保留系统横幅。
    @discardableResult
    func receiveNotification(_ message: IslandMessage) -> Bool {
        guard SystemNotificationService.shared.inIslandEnabled else {
            DebugLog.line("notification skipped: in-island disabled")
            return false
        }
        guard SystemNotificationService.shared.isAppEnabled(message.bundleID) else {
            DebugLog.line("notification skipped: app disabled")
            return false
        }
        guard !model.locked else { return false }
        DebugLog.line("notification receive bundle=\(message.bundleID) id=\(message.id)")
        notificationPending.append(message)
        if model.notificationVisible, !PowerService.shared.showsCharging, !noticeActive {
            presentPendingNotifications()
        } else if PowerService.shared.showsCharging {
            // 充电弹窗优先占着岛体，充电动画结束后再接上队列。
            notificationAutoDismissWork?.cancel()
        } else if noticeActive {
            scheduleNotificationFlush(after: 0.25)
        } else {
            presentPendingNotifications()
        }
        return true
    }

    /// 关掉「岛内通知」时立刻收起当前队列、丢弃暂存消息，之后到达的通知交回系统横幅。
    func applyInIslandNotificationsEnabled(_ enabled: Bool) {
        guard !enabled else { return }
        notificationFlushWork?.cancel()
        notificationFlushWork = nil
        notificationPending.removeAll()
        notificationAutoDismissWork?.cancel()
        notificationAutoDismissWork = nil
        if model.notificationVisible || !model.notificationGroups.isEmpty {
            dismissNotificationQueue(reason: "in-island-disabled")
        }
    }

    /// 关掉某个应用来源后，撤下岛内和暂存的该应用消息；其他来源继续显示并重新适配高度。
    func applyNotificationAppEnabled(_ bundleID: String, enabled: Bool) {
        guard !enabled else { return }
        let id = bundleID.lowercased()
        notificationPending.removeAll { $0.bundleID.lowercased() == id }
        if notificationPending.isEmpty {
            notificationFlushWork?.cancel()
            notificationFlushWork = nil
        }
        guard model.notificationVisible else { return }
        let remaining = model.notificationGroups.filter { $0.bundleID.lowercased() != id }
        guard remaining.count != model.notificationGroups.count else { return }
        guard !remaining.isEmpty else {
            if !SystemNotificationService.shared.hasAnyEnabledApp {
                suppressCapsuleTransition = true
            }
            dismissNotificationQueue(reason: "app-disabled")
            return
        }
        model.notificationGroups = remaining
        if model.expanded {
            animateFrame(expanded: true, notice: false)
        }
        scheduleNotificationAutoDismissIfNeeded()
    }

    private func scheduleNotificationFlush(after delay: TimeInterval) {
        notificationFlushWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.flushPendingNotificationsIfPossible() }
        }
        notificationFlushWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// 任务提示结束、充电结束或非锁定状态恢复后，把暂存的新消息一次接入。
    func flushPendingNotificationsIfPossible() {
        guard !notificationPending.isEmpty,
              !PowerService.shared.showsCharging,
              !noticeActive,
              !model.locked else {
            if noticeActive, !notificationPending.isEmpty { scheduleNotificationFlush(after: 0.25) }
            return
        }
        notificationFlushWork?.cancel()
        notificationFlushWork = nil
        presentPendingNotifications()
    }

    private func presentPendingNotifications() {
        guard !notificationPending.isEmpty else { return }
        let incoming = notificationPending
        notificationPending.removeAll()
        let wasVisible = model.notificationVisible
        if !wasVisible {
            notificationWasExpandedBefore = model.expanded
            expandWork?.cancel()
            expandWork = nil
            collapseWork?.cancel()
            collapseWork = nil
            dismissUnlockPrompt()
        }
        for message in incoming {
            insertNotificationIntoModel(message)
        }
        DebugLog.line("notification present count=\(model.notificationGroups.count) rows=\(model.notificationGroups.reduce(0) { $0 + $1.messages.count }) expanded=\(model.expanded)")
        if !wasVisible {
            model.notificationExpanded = false
            model.notificationVisible = true
            taskBar.alphaValue = 0
            taskBar.isHidden = true
            taskHit.isHidden = true
            hideCapsule(animated: true)
            installNotificationMonitorsIfNeeded()
            if !model.expanded {
                setExpanded(true)
            } else {
                animateFrame(expanded: true, notice: false)
            }
        } else if model.expanded {
            // 已经展开：新应用占一组，同一应用只多一条独立行；收起态新应用会让外框再长高一张卡。
            animateFrame(expanded: true, notice: false)
        }
        scheduleNotificationAutoDismissIfNeeded()
    }

    /// 最新消息置顶；同一应用合成一组，最新应用排到最上面，其他组向下。
    private func insertNotificationIntoModel(_ message: IslandMessage) {
        var groups = model.notificationGroups
        if let index = groups.firstIndex(where: { $0.bundleID.lowercased() == message.bundleID.lowercased() }) {
            var group = groups.remove(at: index)
            group.messages.removeAll { $0.id == message.id }
            group.messages.insert(message, at: 0)
            groups.insert(group, at: 0)
        } else {
            groups.insert(IslandNotificationGroup(bundleID: message.bundleID, appName: message.appName, messages: [message]), at: 0)
        }
        model.notificationGroups = groups
    }

    // MARK: - 计时与交互

    private func scheduleNotificationAutoDismissIfNeeded() {
        notificationAutoDismissWork?.cancel()
        notificationAutoDismissWork = nil
        guard model.notificationVisible, !model.notificationExpanded else { return }
        DebugLog.line("notification timer 5.0")
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.dismissNotificationQueue(reason: "timer") }
        }
        notificationAutoDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0, execute: work)
    }

    /// 点击一组：只有「一个应用且只有一条」时直接打开；否则先展开整个队列并停止自动消失。
    func handleNotificationGroupTap(_ group: IslandNotificationGroup) {
        guard model.notificationVisible else { return }
        DebugLog.line("notification group tap groups=\(model.notificationGroups.count) count=\(group.messages.count) expanded=\(model.notificationExpanded)")
        if !model.notificationExpanded,
           model.notificationGroups.count == 1,
           group.messages.count == 1,
           let only = group.messages.first {
            openNotificationMessage(only)
            return
        }
        guard !model.notificationExpanded else { return }
        notificationAutoDismissWork?.cancel()
        notificationAutoDismissWork = nil
        model.notificationExpanded = true
        if model.expanded { animateFrame(expanded: true, notice: false) }
    }

    /// 点击某条消息：先打开对应应用，再从队列移除；最后一条消失时整列收起。
    func openNotificationMessage(_ message: IslandMessage) {
        DebugLog.line("notification open bundle=\(message.bundleID) id=\(message.id)")
        launchNotificationApp(bundleID: message.bundleID)
        removeNotificationFromModel(id: message.id)
        if model.notificationGroups.isEmpty {
            dismissNotificationQueue(reason: "opened-last-message")
        } else if model.notificationExpanded {
            animateFrame(expanded: true, notice: false)
        }
    }

    private func removeNotificationFromModel(id: Int64) {
        let groups = model.notificationGroups.compactMap { group -> IslandNotificationGroup? in
            var copy = group
            copy.messages.removeAll { $0.id == id }
            return copy.messages.isEmpty ? nil : copy
        }
        model.notificationGroups = groups
    }

    private func launchNotificationApp(bundleID: String) {
        let lowered = bundleID.lowercased()
        if let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier?.lowercased() == lowered && !$0.isTerminated }) {
            if app.activate(options: [.activateAllWindows]) { return }
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
            if let error { DebugLog.line("notification open failed: \(error.localizedDescription)") }
        }
    }

    /// 自动消失、点岛外或 Esc 都走这里。整列收起；若之前本就展开着别的板块则留下原界面。
    func dismissNotificationQueue(reason: String = "direct") {
        guard model.notificationVisible || !model.notificationGroups.isEmpty else { return }
        DebugLog.line("notification dismiss reason=\(reason)")
        notificationAutoDismissWork?.cancel()
        notificationAutoDismissWork = nil
        removeNotificationMonitors()
        let wasExpandedBefore = notificationWasExpandedBefore
        model.notificationExpanded = false
        model.notificationVisible = false
        model.notificationGroups = []
        notificationWasExpandedBefore = false
        if wasExpandedBefore, model.expanded {
            animateFrame(expanded: true, notice: false)
        } else if model.expanded {
            notificationHoverSuppressedUntil = Date().addingTimeInterval(0.6)
            expandWork?.cancel()
            expandWork = nil
            setExpanded(false)
        }
        updateCapsulePresentation(animated: true)
        if !notificationPending.isEmpty { scheduleNotificationFlush(after: 0.35) }
    }

    // MARK: - 岛外点击与 Esc

    private func installNotificationMonitorsIfNeeded() {
        guard notificationMonitors.isEmpty else { return }
        let globalClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            // 后台 App 的 nonactivating panel 收点击时，全局监视器也可能先收到同一事件；
            // 只把落在通知面板之外的点击当作「点岛外」。
            let point = NSEvent.mouseLocation
            Task { @MainActor in
                guard let self, self.model.notificationVisible else { return }
                let inside = self.panel.frame.contains(point)
                DebugLog.line("notification global click point=\(point) frame=\(self.panel.frame) visibleHit=\(inside)")
                if inside { return }
                self.dismissNotificationQueue(reason: "global-click-outside")
            }
        }
        let localClick = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, self.model.notificationVisible else { return event }
            DebugLog.line("notification local click window=\(String(describing: event.window)) point=\(NSEvent.mouseLocation) frame=\(self.panel.frame)")
            // 同样按几何范围判断：后台面板的 NSEvent.window 偶尔不是 panel 本身。
            if !self.panel.frame.contains(NSEvent.mouseLocation) {
                self.dismissNotificationQueue(reason: "local-click-outside")
            }
            return event
        }
        let globalKey = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return }
            Task { @MainActor in self?.dismissNotificationQueue(reason: "escape-global") }
        }
        let localKey = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self,
                  self.model.notificationVisible,
                  event.keyCode == 53,
                  event.window === self.panel else { return event }
            self.dismissNotificationQueue(reason: "escape-local")
            return nil
        }
        for monitor in [globalClick, localClick, globalKey, localKey].compactMap({ $0 }) {
            notificationMonitors.append(monitor)
        }
    }

    private func removeNotificationMonitors() {
        for monitor in notificationMonitors { NSEvent.removeMonitor(monitor) }
        notificationMonitors.removeAll()
    }
}
