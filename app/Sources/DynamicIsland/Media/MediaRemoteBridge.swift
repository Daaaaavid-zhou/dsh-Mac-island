import AppKit

/// MediaRemote 私有框架的薄封装：读全局正在播放、发播放控制、订阅变更通知。
/// 走 dlopen 是因为该框架没有公开头文件，链接期不可用。
final class MediaRemoteBridge {
    static let shared = MediaRemoteBridge()

    typealias GetInfoFn = @convention(c) (DispatchQueue, @escaping ([String: Any]) -> Void) -> Void
    typealias GetBoolFn = @convention(c) (DispatchQueue, @escaping (Bool) -> Void) -> Void
    typealias GetDisplayFn = @convention(c) (DispatchQueue, @escaping @convention(block) (CFString?) -> Void) -> Void
    typealias SendCommandFn = @convention(c) (Int32, NSDictionary?) -> Void
    typealias RegisterFn = @convention(c) (DispatchQueue) -> Void
    typealias SetElapsedFn = @convention(c) (Double) -> Void

    private let handle: UnsafeMutableRawPointer?
    private let getInfoFn: GetInfoFn?
    private let getIsPlayingFn: GetBoolFn?
    private let getDisplayFn: GetDisplayFn?
    private let sendCommandFn: SendCommandFn?
    private let setElapsedFn: SetElapsedFn?

    var isAvailable: Bool { handle != nil && getInfoFn != nil }

    enum Command: Int32 {
        case play = 0
        case pause = 1
        case togglePlayPause = 2
        case stop = 3
        case nextTrack = 4
        case previousTrack = 5
        case backFifteen = 12
        case forwardFifteen = 13
    }

    private init() {
        let path = "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote"
        let opened = dlopen(path, RTLD_NOW)
        handle = opened

        // 只捕获局部变量，避免在全部存储属性就绪前触碰 self
        func sym<T>(_ name: String, _ type: T.Type) -> T? {
            guard let opened, let p = dlsym(opened, name) else { return nil }
            return unsafeBitCast(p, to: T.self)
        }

        getInfoFn = sym("MRMediaRemoteGetNowPlayingInfo", GetInfoFn.self)
        getIsPlayingFn = sym("MRMediaRemoteGetNowPlayingApplicationIsPlaying", GetBoolFn.self)
        getDisplayFn = sym("MRMediaRemoteGetNowPlayingApplicationDisplayID", GetDisplayFn.self)
        sendCommandFn = sym("MRMediaRemoteSendCommand", SendCommandFn.self)
        setElapsedFn = sym("MRMediaRemoteSetElapsedTime", SetElapsedFn.self)

        if let register = sym("MRMediaRemoteRegisterForNowPlayingNotifications", RegisterFn.self) {
            register(DispatchQueue.main)
        }
    }

    func fetchInfo(_ completion: @escaping ([String: Any]) -> Void) {
        guard let fn = getInfoFn else { completion([:]); return }
        fn(DispatchQueue.main, completion)
    }

    func fetchIsPlaying(_ completion: @escaping (Bool) -> Void) {
        guard let fn = getIsPlayingFn else { completion(false); return }
        fn(DispatchQueue.main, completion)
    }

    /// 当前 Now Playing 应用的 bundle id（QQ音乐 / 酷狗等）。
    func fetchDisplayID(_ completion: @escaping (String?) -> Void) {
        guard let fn = getDisplayFn else { completion(nil); return }
        fn(DispatchQueue.main) { value in
            completion(value as String?)
        }
    }

    func send(_ command: Command) {
        sendCommandFn?(command.rawValue, nil)
    }

    func seek(to seconds: Double) {
        setElapsedFn?(seconds)
    }

    // MediaRemote 广播的通知名
    enum Event {
        static let infoDidChange = Notification.Name("kMRMediaRemoteNowPlayingInfoDidChangeNotification")
        static let playingDidChange = Notification.Name("kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification")
        static let applicationDidChange = Notification.Name("kMRMediaRemoteNowPlayingApplicationDidChangeNotification")
    }
}
