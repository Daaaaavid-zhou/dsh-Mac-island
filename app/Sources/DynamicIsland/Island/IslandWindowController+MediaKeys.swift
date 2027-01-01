import AppKit
import CoreGraphics

/// 展开态可用的媒体快捷键。
enum IslandMediaShortcut: String {
    case togglePlayPause = "space"
    case previous = "cmd-left"
    case next = "cmd-right"
}

@MainActor
extension IslandWindowController {
    /// 岛展开时接管空格和 ⌘←/⌘→；收起、正在输入文字或没有曲目信息时不拦截。
    @discardableResult
    func handleMediaShortcut(for event: NSEvent) -> Bool {
        let key = Int64(event.keyCode)
        if event.type == .keyUp {
            return mediaKeyConsumedKeys.remove(key) != nil
        }
        guard event.type == .keyDown else { return false }
        if event.isARepeat {
            return mediaKeyConsumedKeys.contains(key)
        }
        guard let shortcut = mediaShortcut(for: event) else { return false }
        mediaKeyConsumedKeys.insert(key)
        performMediaShortcut(shortcut)
        return true
    }

    private func mediaShortcut(for event: CGEvent) -> IslandMediaShortcut? {
        let key = event.getIntegerValueField(.keyboardEventKeycode)
        let modifiers = event.flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl])
        return mediaShortcut(keyCode: key, modifiers: modifiers, isRepeat: false)
    }

    private func mediaShortcut(for event: NSEvent) -> IslandMediaShortcut? {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        var flags: CGEventFlags = []
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        if modifiers.contains(.shift) { flags.insert(.maskShift) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        return mediaShortcut(
            keyCode: Int64(event.keyCode),
            modifiers: flags,
            isRepeat: event.isARepeat
        )
    }

    private func mediaShortcut(
        keyCode: Int64,
        modifiers: CGEventFlags,
        isRepeat: Bool
    ) -> IslandMediaShortcut? {
        // 相机页的空格是快门，不要求后台有歌在播；其他页面仍是媒体播放/暂停。
        let cameraOwnsSpace = model.section == .camera
        guard !isRepeat, !CalendarService.shared.isComposing, !NotesService.shared.isEditingText,
              model.expanded, !IslandFlags.emptyPreview,
              cameraOwnsSpace || media.nowPlaying.hasTrack else { return nil }
        if panel.isKeyWindow,
           let responder = panel.firstResponder,
           Self.isEditableTextResponder(responder) {
            return nil
        }

        let shortcut: IslandMediaShortcut
        switch (keyCode, modifiers) {
        case (49, []):
            shortcut = .togglePlayPause
        case (123, .maskCommand):
            shortcut = .previous
        case (124, .maskCommand):
            shortcut = .next
        default:
            return nil
        }
        // 外部音源（视频 / 播客等）只保留播放暂停，和界面上的按钮保持一致。
        if shortcut != .togglePlayPause, media.nowPlaying.isExternal { return nil }
        return shortcut
    }

    private static func isEditableTextResponder(_ responder: NSResponder) -> Bool {
        if let textView = responder as? NSTextView { return textView.isEditable }
        if let textField = responder as? NSTextField { return textField.isEditable }
        return false
    }

    func performMediaShortcut(_ shortcut: IslandMediaShortcut) {
        DebugLog.line("media shortcut \(shortcut.rawValue)")
        // 交互自测时只验证按键是否被展开态接管，不真的切歌 / 暂停正在播放的音乐。
        // 相机页的空格不是媒体控制，仍走真实快门，便于验证空格只拍照不切歌。
        let cameraOwnsSpace = model.section == .camera
        guard ProcessInfo.processInfo.environment["ISLAND_KEY_TEST"] != "1" || cameraOwnsSpace else { return }
        switch shortcut {
        case .togglePlayPause:
            if cameraOwnsSpace {
                DebugLog.line("camera space shutter")
                CameraService.shared.shootWithFlash()
            } else {
                media.togglePlayPause()
            }
        case .previous:
            media.previous()
        case .next:
            media.next()
        }
    }

    func installMediaKeyShortcuts() {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
            | CGEventMask(1 << CGEventType.keyUp.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let controller = Unmanaged<IslandWindowController>.fromOpaque(userInfo).takeUnretainedValue()
            return MainActor.assumeIsolated {
                controller.handleTappedEvent(type: type, event: event)
                    ? nil
                    : Unmanaged.passUnretained(event)
            }
        }
        if let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) {
            mediaKeyTap = tap
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            mediaKeyTapSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            DebugLog.line("media shortcuts: event tap ready")
            return
        }

        DebugLog.line("media shortcuts: event tap unavailable; using NSEvent monitors")
        let local = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self else { return event }
            return self.handleMediaShortcut(for: event) ? nil : event
        }
        if let local { mediaKeyMonitors.append(local) }
        let global = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            let keyCode = Int64(event.keyCode)
            let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
            let isKeyDown = event.type == .keyDown
            let isRepeat = event.isARepeat
            Task { @MainActor [weak self] in
                guard let self, isKeyDown, !isRepeat,
                      let shortcut = self.mediaShortcut(
                          keyCode: keyCode,
                          modifierFlags: modifiers,
                          isRepeat: false
                      ) else { return }
                self.performMediaShortcut(shortcut)
            }
        }
        if let global { mediaKeyMonitors.append(global) }
    }

    private func mediaShortcut(
        keyCode: Int64,
        modifierFlags: NSEvent.ModifierFlags,
        isRepeat: Bool
    ) -> IslandMediaShortcut? {
        var flags: CGEventFlags = []
        if modifierFlags.contains(.command) { flags.insert(.maskCommand) }
        if modifierFlags.contains(.shift) { flags.insert(.maskShift) }
        if modifierFlags.contains(.option) { flags.insert(.maskAlternate) }
        if modifierFlags.contains(.control) { flags.insert(.maskControl) }
        return mediaShortcut(keyCode: keyCode, modifiers: flags, isRepeat: isRepeat)
    }

    private func handleTappedEvent(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let mediaKeyTap { CGEvent.tapEnable(tap: mediaKeyTap, enable: true) }
            return false
        }
        let key = event.getIntegerValueField(.keyboardEventKeycode)
        if type == .keyUp {
            return mediaKeyConsumedKeys.remove(key) != nil
        }
        guard type == .keyDown else { return false }
        if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 {
            return mediaKeyConsumedKeys.contains(key)
        }
        guard let shortcut = mediaShortcut(for: event) else { return false }
        mediaKeyConsumedKeys.insert(key)
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.performMediaShortcut(shortcut) }
        }
        return true
    }

}
