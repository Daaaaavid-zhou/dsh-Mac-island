import AppKit
import Combine
import ImageIO

struct NeteaseState: Equatable {
    var title = ""
    var artist = ""
    var elapsed: Double = 0
    /// 网易云歌词页当前行的起始时间；没有歌词时为 -1。
    var lyricTime: Double = -1
    var duration: Double = 0
    var playing = false
    var cover = ""
    /// 网易云的播放模式：order / loop / singleloop / shuffle。
    var mode = ""
    /// 当前歌曲在网易云的 ID；直接从页面 data-log 读取，用来精准获取歌词。
    var songId: Int64 = 0
    var album = ""

    var hasTrack: Bool { !title.isEmpty && duration > 0.5 }
}

/// 通过网易云内置 CEF 的调试端口读状态、发指令。
/// 前提：网易云以 --remote-debugging-port=9222 启动。
@MainActor
final class NeteaseBridge: ObservableObject {
    static let shared = NeteaseBridge()

    @Published private(set) var state = NeteaseState()
    @Published private(set) var connected = false
    @Published private(set) var appRunning = false
    @Published private(set) var restarting = false
    @Published private(set) var cover: NSImage?

    private var coverKey = ""
    private var coverCache: [String: NSImage] = [:]
    private var coverOrder: [String] = []
    private var coverRequests: Set<String> = []
    /// 封面只留最近几首，并在下载时缩到 384px：原图常见 1000×1000，缓存 20 张会占几十 MB。
    private let coverLimit = 4
    private static let coverMaxPixel = 384

    private let client = CDPClient()
    private var timer: Timer?
    private var connecting = false
    private var ticks = 0
    private var failures = 0
    private var emptyTicks = 0
    private var pendingClick: (selector: String, at: Date)?
    /// 空态里不再放「接管网易云」按钮：等正常连接尝试一会儿，仍连不上就自动带调试端口重启。
    private var autoTakeOverWork: DispatchWorkItem?
    private var stateClearWork: DispatchWorkItem?
    private var connectTimeoutWork: DispatchWorkItem?
    private var connectionID = 0

    private init() {
        client.onOpen = { [weak self] in
            guard let self else { return }
            self.connected = true
            self.connecting = false
            self.autoTakeOverWork?.cancel()
            self.autoTakeOverWork = nil
            self.failures = 0
            self.emptyTicks = 0
            self.connectTimeoutWork?.cancel()
            self.connectTimeoutWork = nil
            self.stateClearWork?.cancel()
            self.stateClearWork = nil
            if let pending = self.pendingClick {
                self.pendingClick = nil
                if Date().timeIntervalSince(pending.at) < 4 {
                    self.evaluateClick(pending.selector, allowRetry: false)
                }
            }
        }
        client.onClose = { [weak self] in
            guard let self else { return }
            self.connected = false
            self.connecting = false
            self.scheduleStateClear()
        }
    }

    func start() {
        guard timer == nil else { return }
        appRunning = Self.isAppRunning()
        let t = Timer(timeInterval: 0.3, repeats: true) { _ in
            MainActor.assumeIsolated { NeteaseBridge.shared.tick() }
        }
        t.tolerance = 0.05
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        ticks += 1
        if connected {
            fetchState()
        } else if ticks % 2 == 0 {
            appRunning = Self.isAppRunning()
            if !connecting { tryConnect() }
        }
    }

    private func tryConnect() {
        guard !connecting else { return }
        connecting = true
        connectTimeoutWork?.cancel()
        let timeout = DispatchWorkItem { [weak self] in
            guard let self, self.connecting else { return }
            self.connecting = false
            self.client.close()
            self.scheduleStateClear()
        }
        connectTimeoutWork = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: timeout)
        Self.pagePath { [weak self] path in
            Task { @MainActor in
                guard let self else { return }
                guard self.connecting else { return }
                guard let path else {
                    self.connecting = false
                    self.connectTimeoutWork?.cancel()
                    self.connectTimeoutWork = nil
                    return
                }
                self.appRunning = true
                self.connectionID += 1
                self.client.open(path: path)
            }
        }
    }

    private func scheduleStateClear() {
        stateClearWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.connected else { return }
            self.state = NeteaseState()
            self.emptyTicks = 0
            self.cover = nil
            self.coverKey = ""
        }
        stateClearWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    private func fetchState() {
        let generation = connectionID
        client.evaluate(Self.snapshotJS) { [weak self] value in
            guard let self, self.connectionID == generation else { return }
            guard let json = value as? String,
                  let data = json.data(using: .utf8),
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                self.failures += 1
                if self.failures >= 3 {
                    self.failures = 0
                    self.connected = false
                    self.client.close()
                    self.scheduleStateClear()
                }
                return
            }
            self.failures = 0
            var next = NeteaseState()
            next.title = (dict["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            // 网易云切页/刷新时会短暂读不到标题；保留上一首两秒，避免岛闪一下就空。
            if next.title.isEmpty, self.state.hasTrack {
                self.emptyTicks += 1
                if self.emptyTicks < 3 { return }
            } else {
                self.emptyTicks = 0
            }
            next.artist = Self.cleanArtist(dict["artist"] as? String ?? "")
            next.playing = dict["playing"] as? Bool ?? false
            next.elapsed = dict["el"] as? Double ?? 0
            next.lyricTime = dict["lyric"] as? Double ?? -1
            next.duration = dict["dur"] as? Double ?? 0
            next.cover = dict["cover"] as? String ?? ""
            next.mode = dict["mode"] as? String ?? ""
            next.album = (dict["album"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if let number = dict["sid"] as? NSNumber {
                next.songId = number.int64Value
            } else if let text = dict["sid"] as? String {
                next.songId = Int64(text) ?? 0
            }
            if next != self.state { self.state = next }
            self.updateCover(next.cover)
        }
    }

    // MARK: - 封面

    private func updateCover(_ url: String) {
        guard url != coverKey else { return }
        coverKey = url
        if url.isEmpty { cover = nil; return }
        if let cached = coverCache[url] {
            touchCover(url)
            cover = cached
            return
        }
        guard !coverRequests.contains(url), let link = URL(string: url) else { return }
        coverRequests.insert(url)
        var request = URLRequest(url: link)
        request.timeoutInterval = 5
        request.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
            Task { @MainActor in
                guard let self else { return }
                self.coverRequests.remove(url)
                guard let data, let image = Self.downsampledCover(data) else { return }
                self.cacheCover(image, for: url)
                if self.coverKey == url { self.cover = image }
            }
        }.resume()
    }

    /// 只保留缩略图，避免把原图整张留在内存里。
    private static func downsampledCover(_ data: Data) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return NSImage(data: data)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: coverMaxPixel,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return NSImage(data: data)
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    /// 访问即移到队尾；按最近使用淘汰，不再把当前封面从 LRU 里漏掉。
    private func touchCover(_ url: String) {
        coverOrder.removeAll { $0 == url }
        coverOrder.append(url)
    }

    private func cacheCover(_ image: NSImage, for url: String) {
        coverCache[url] = image
        touchCover(url)
        while coverOrder.count > coverLimit {
            let stale = coverOrder.removeFirst()
            if stale == coverKey {
                coverOrder.append(stale)
                continue
            }
            coverCache.removeValue(forKey: stale)
        }
    }

    // MARK: - 控制

    func togglePlayPause() {
        evaluateClick("[data-testid=tid_playbar_play_btn]")
    }

    func next() {
        evaluateClick("[data-testid=tid_playbar_next_btn]")
    }

    func previous() {
        evaluateClick("[data-testid=tid_playbar_prev_btn]")
    }

    func seek(to seconds: Double) {
        guard state.duration > 0 else { return }
        let ratio = min(max(seconds / state.duration, 0), 1)
        let js = "(()=>{const s=[...document.querySelectorAll('.slider-default')].find(e=>(e.getAttribute('aria-label')||'').includes('进度'));if(!s)return '';const r=s.getBoundingClientRect();return JSON.stringify({x:r.left+r.width*\(ratio),y:r.top+r.height/2});})()"
        client.evaluate(js) { [weak self] raw in
            guard let self, let text = raw as? String,
                  let data = text.data(using: .utf8),
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let x = dict["x"] as? Double, let y = dict["y"] as? Double else { return }
            let base: [String: Any] = ["x": x, "y": y, "button": "left", "clickCount": 1]
            var press = base
            press["type"] = "mousePressed"
            self.client.call("Input.dispatchMouseEvent", params: press) { _ in
                var release = base
                release["type"] = "mouseReleased"
                self.client.call("Input.dispatchMouseEvent", params: release) { _ in
                    self.fetchState()
                }
            }
        }
    }

    private func evaluateClick(_ selector: String, allowRetry: Bool = true) {
        guard connected else {
            pendingClick = (selector, Date())
            tryConnect()
            return
        }
        let generation = connectionID
        let js = "(()=>{const e=document.querySelector('\(selector)');if(e){e.click();return 'ok';}return 'missing';})()"
        client.evaluate(js) { [weak self] value in
            guard let self, self.connectionID == generation else { return }
            if (value as? String) == "ok" {
                self.pendingClick = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    guard let self, self.connectionID == generation else { return }
                    self.fetchState()
                }
            } else if allowRetry {
                // DOM 刚切页时按钮可能还没挂上，半秒后补一次。
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    guard let self, self.connectionID == generation else { return }
                    self.evaluateClick(selector, allowRetry: false)
                }
            } else {
                self.failures += 1
            }
        }
    }

    // MARK: - 播放模式

    /// 在「列表循环 / 单曲循环 / 随机播放」之间轮转。
    /// 网易云自己还有第四态「顺序播放」，这里按完一轮遇到它就再点一下跳过去。
    func cyclePlayMode() {
        guard connected else { return }
        clickPlayMode { [weak self] label in
            guard let self, label == "order" else { return }
            self.clickPlayMode { _ in }
        }
    }

    /// 网易云的按钮只认真实指针事件（el.click() 无效），所以手动派发一整套。
    private func clickPlayMode(then finish: @escaping (String) -> Void) {
        client.evaluate(Self.clickPlayModeJS) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                guard let self else { return }
                self.client.evaluate(Self.readPlayModeJS) { value in
                    let label = value as? String ?? ""
                    if !label.isEmpty, label != self.state.mode { self.state.mode = label }
                    finish(label)
                }
            }
        }
    }

    private static let clickPlayModeJS = "(()=>{const d=document.querySelector('[data-testid=tid_playmode_btn]');if(!d)return 'missing';const b=d.querySelector('button')||d;const r=b.getBoundingClientRect();const x=r.left+r.width/2||1;const y=r.top+r.height/2||1;const o={view:window,clientX:x,clientY:y,button:0};function m(t,extra){return new MouseEvent(t,Object.assign({bubbles:true,cancelable:true},o,extra||{}))}b.dispatchEvent(new PointerEvent('pointerdown',Object.assign({bubbles:true,cancelable:true,pointerId:1,isPrimary:true,buttons:1},o)));b.dispatchEvent(m('mousedown',{buttons:1}));b.dispatchEvent(new PointerEvent('pointerup',Object.assign({bubbles:true,cancelable:true,pointerId:1,isPrimary:true,buttons:0},o)));b.dispatchEvent(m('mouseup',{buttons:0}));b.dispatchEvent(m('click',{buttons:0}));return 'ok';})()"

    private static let readPlayModeJS = "(()=>{const d=document.querySelector('[data-testid=tid_playmode_btn]');const s=d?d.querySelector('span[aria-label]'):null;return s?(s.getAttribute('aria-label')||''):'';})()"

    // MARK: - 接管（带调试端口重启）

    /// 空态出现/用户点刷新时调用：先给正常连接 2 秒，连不上再自动接管，
    /// 不把「接管网易云」这种操作甩给用户。
    func autoTakeOverIfNeeded(after delay: TimeInterval = 2.0) {
        guard !connected, !restarting else { return }
        autoTakeOverWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.appRunning, !self.connected, !self.restarting else { return }
            self.takeOver()
        }
        autoTakeOverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func takeOver() {
        guard appRunning, !connected, !restarting else { return }
        restarting = true
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID) {
            app.terminate()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self else { return }
            let url = URL(fileURLWithPath: "/Applications/NeteaseMusic.app")
            let config = NSWorkspace.OpenConfiguration()
            config.arguments = ["--remote-debugging-port=9222"]
            NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in
                Task { @MainActor in
                    self.restarting = false
                    self.ticks = 3
                }
            }
        }
    }

    // MARK: - 工具

    static let bundleID = "com.netease.163music"

    static func isAppRunning() -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    private static func cleanArtist(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\n", with: " / ")
            .split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " / ")
    }

    private static func pagePath(completion: @escaping (String?) -> Void) {
        guard let url = URL(string: "http://127.0.0.1:9222/json") else { completion(nil); return }
        var request = URLRequest(url: url)
        request.timeoutInterval = 1.5
        URLSession.shared.dataTask(with: request) { data, _, _ in
            guard let data,
                  let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
                  let page = list.first(where: { ($0["type"] as? String) == "page" }),
                  let ws = page["webSocketDebuggerUrl"] as? String,
                  let path = URLComponents(string: ws)?.path else {
                completion(nil)
                return
            }
            completion(path)
        }.resume()
    }

    private static let snapshotJS = "(()=>{const t=document.querySelector('[data-testid=tid_minibar_title]');const b=document.querySelector('[data-testid=tid_playbar_play_btn]');const s=[...document.querySelectorAll('.slider-default')].find(e=>(e.getAttribute('aria-label')||'').includes('进度'));const i=s?s.querySelector('input'):null;const lc=document.querySelector('li.line.current');const lt=lc?parseFloat(lc.getAttribute('data-time')||'-1'):-1;let ti='';if(t){const m=t.querySelector('.main-title');if(m){const d=m.querySelector('div');ti=((d?d.textContent:m.textContent)||'').split(String.fromCharCode(10)).join(' ').trim();}}const an=t?t.querySelector('.author'):null;const ar=an?((an.textContent||'').split(String.fromCharCode(10)).join(' ').trim()):'';const pl=b?!!b.querySelector('.cmd-icon-pause'):false;const pm=document.querySelector('[data-testid=tid_playmode_btn]');const ms=pm?pm.querySelector('span[aria-label]'):null;const md=ms?(ms.getAttribute('aria-label')||''):'';const v=document.querySelector('[data-testid=tid_btn_pc_minibar_vinyl] img');let cv=v?(v.getAttribute('src')||''):'';if(cv.indexOf('orpheus://cache/?')===0)cv=cv.slice(17);cv=cv.replace('http://','https://');let sid=0;const dls=document.querySelectorAll('[data-log]');for(const e of dls){const raw=e.getAttribute('data-log')||'';if(raw.indexOf('page_pc_songplay')<0&&raw.indexOf('page_pc_mini_bar')<0)continue;try{const o=JSON.parse(raw);if((o.oid==='page_pc_songplay'||o.oid==='page_pc_mini_bar')&&o.params&&o.params.s_ctype==='song'&&o.params.s_cid){const n=parseInt(o.params.s_cid,10);if(n>0){sid=n;break;}}}catch(x){}}const albEl=document.querySelector('[data-testid=tid_tracktitle_album]');let al=albEl?(albEl.textContent||''):'';al=al.split('：').pop().split(':').pop().trim();return JSON.stringify({title:ti,artist:ar,playing:pl,el:i?parseFloat(i.value):0,dur:i?parseFloat(i.max):0,cover:cv,mode:md,lyric:isFinite(lt)?lt:-1,sid:sid,album:al});})()"
}
