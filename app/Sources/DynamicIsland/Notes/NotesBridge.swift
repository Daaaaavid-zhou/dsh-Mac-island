import Foundation

enum NotesBridgeError: Error, Equatable {
    case automationDenied
    case noteNotFound
    case timedOut(TimeInterval)
    case cancelled
    case script(String)

    var message: String {
        switch self {
        case .automationDenied: return "需要允许灵动岛访问备忘录"
        case .noteNotFound: return "这篇备忘录已不在专用文件夹中"
        case .timedOut(let seconds): return "备忘录超过 \(Int(seconds)) 秒未响应，请稍后重试"
        case .cancelled: return "已取消读取备忘录"
        case .script(let message): return message
        }
    }
}

struct NotesSnapshot {
    var accountName: String
    var folderID: String
    var notes: [IslandNote]
}

/// 和 Apple 备忘录通信的唯一出口。进程在后台串行队列运行，不占用主线程。
enum NotesBridge {
    /// actor 串行化读写，避免多个脚本同时修改同一篇备忘录；每次脚本有独立超时。
    private actor Executor {
        func run(_ arguments: [String]) async -> Result<String, NotesBridgeError> {
            do {
                let output = try await ProcessRunner.run(
                    executable: "/usr/bin/osascript",
                    arguments: ["-"] + arguments,
                    stdin: Data(NotesBridge.script.utf8),
                    timeout: arguments.first == "snapshot" ? 12 : 20
                )
                let stdout = String(data: output.stdout, encoding: .utf8) ?? ""
                let stderr = String(data: output.stderr, encoding: .utf8) ?? ""
                if output.terminationStatus == 0 {
                    return .success(stdout.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                return .failure(NotesBridge.classify(stderr, status: output.terminationStatus))
            } catch let error as ProcessRunnerError {
                switch error {
                case .timedOut(let seconds): return .failure(.timedOut(seconds))
                case .cancelled: return .failure(.cancelled)
                case .launch(let reason): return .failure(.script(reason))
                }
            } catch {
                return .failure(.script(error.localizedDescription))
            }
        }
    }

    private static let executor = Executor()

    fileprivate static let script = #"""
    use framework "Foundation"
    use scripting additions

    on run argv
        set operation to item 1 of argv
        if operation is "snapshot" then return my snapshot()
        if operation is "create" then return my createNote(item 2 of argv)
        if operation is "update" then return my updateNote(item 2 of argv, item 3 of argv)
        if operation is "delete" then return my deleteNote(item 2 of argv)
        error "UNKNOWN_OPERATION"
    end run

    on targetFolderInfo()
        tell application "Notes"
            set targetAccount to missing value
            set fallbackAccount to missing value
            set targetAccountName to ""
            repeat with a in accounts
                set accountTitle to (name of a) as text
                if accountTitle is "iCloud" then
                    if targetAccount is missing value then
                        set targetAccount to a
                        set targetAccountName to accountTitle
                    end if
                else if fallbackAccount is missing value then
                    set fallbackAccount to a
                end if
            end repeat
            if targetAccount is missing value then
                if fallbackAccount is missing value then error "NO_NOTES_ACCOUNT"
                set targetAccount to fallbackAccount
                set targetAccountName to (name of fallbackAccount) as text
            end if
            repeat with f in folders of targetAccount
                if ((name of f) as text) is "灵动岛备忘录" then return {targetAccountName, f}
            end repeat
            set newFolder to make new folder at targetAccount with properties {name:"灵动岛备忘录"}
            return {targetAccountName, newFolder}
        end tell
    end targetFolderInfo

    on snapshot()
        set info to my targetFolderInfo()
        set chosenAccountName to item 1 of info
        set targetFolder to item 2 of info
        set payloadDict to current application's NSMutableDictionary's dictionary()
        payloadDict's setObject:"ok" forKey:"status"
        payloadDict's setObject:chosenAccountName forKey:"account"
        set noteArray to current application's NSMutableArray's array()
        set nowDate to current date
        tell application "Notes"
            set targetID to (id of targetFolder) as text
            payloadDict's setObject:targetID forKey:"folderID"
            repeat with n in notes of targetFolder
                set d to current application's NSMutableDictionary's dictionary()
                d's setObject:((id of n) as text) forKey:"id"
                d's setObject:((name of n) as text) forKey:"title"
                d's setObject:((body of n) as text) forKey:"html"
                set creationAge to nowDate - (creation date of n)
                set modificationAge to nowDate - (modification date of n)
                d's setObject:(current application's NSNumber's numberWithDouble:creationAge) forKey:"age"
                d's setObject:(current application's NSNumber's numberWithDouble:modificationAge) forKey:"modifiedAge"
                noteArray's addObject:d
            end repeat
        end tell
        payloadDict's setObject:noteArray forKey:"notes"
        set jsonData to current application's NSJSONSerialization's dataWithJSONObject:payloadDict options:0 |error|:(missing value)
        if jsonData is missing value then error "JSON_ENCODE_FAILED"
        return (current application's NSString's alloc()'s initWithData:jsonData encoding:(current application's NSUTF8StringEncoding)) as text
    end snapshot

    on createNote(htmlBody)
        set info to my targetFolderInfo()
        set targetFolder to item 2 of info
        tell application "Notes"
            set newNote to make new note at targetFolder with properties {body:htmlBody}
            show newNote
            delay 0.08
            return (id of newNote) as text
        end tell
    end createNote

    on updateNote(targetID, htmlBody)
        set info to my targetFolderInfo()
        set targetFolder to item 2 of info
        tell application "Notes"
            set matched to (every note of targetFolder whose id is targetID)
            if (count of matched) is 0 then error "NOTE_NOT_FOUND"
            set targetNote to item 1 of matched
            set body of targetNote to htmlBody
            show targetNote
            delay 0.08
            return (id of targetNote) as text
        end tell
    end updateNote

    on deleteNote(targetID)
        set info to my targetFolderInfo()
        set targetFolder to item 2 of info
        tell application "Notes"
            set matched to (every note of targetFolder whose id is targetID)
            if (count of matched) is 0 then error "NOTE_NOT_FOUND"
            delete item 1 of matched
        end tell
        return "ok"
    end deleteNote
    """#

    static func snapshot() async -> Result<NotesSnapshot, NotesBridgeError> {
        await run(["snapshot"]).flatMap { output in
            do {
                guard let data = output.data(using: .utf8),
                      let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let rawNotes = root["notes"] as? [[String: Any]] else {
                    return .failure(.script("备忘录数据格式错误"))
                }
                let now = Date()
                let notes: [IslandNote] = rawNotes.compactMap { raw in
                    guard let id = raw["id"] as? String,
                          let title = raw["title"] as? String,
                          let html = raw["html"] as? String else { return nil }
                    let age = (raw["age"] as? NSNumber)?.doubleValue ?? 0
                    let modifiedAge = (raw["modifiedAge"] as? NSNumber)?.doubleValue ?? age
                    let createdAt = now.addingTimeInterval(-age)
                    let modifiedAt = now.addingTimeInterval(-modifiedAge)
                    return NotesHTMLCodec.parse(
                        id: id,
                        name: title,
                        html: html,
                        createdAt: createdAt,
                        modifiedAt: modifiedAt
                    )
                }
                .sorted { lhs, rhs in
                    if lhs.modifiedAt == rhs.modifiedAt { return lhs.id < rhs.id }
                    return lhs.modifiedAt > rhs.modifiedAt
                }
                return .success(NotesSnapshot(
                    accountName: root["account"] as? String ?? "iCloud",
                    folderID: root["folderID"] as? String ?? "",
                    notes: notes
                ))
            } catch {
                return .failure(.script("无法读取备忘录数据"))
            }
        }
    }

    static func create(html: String, title: String, items: [IslandNoteItem]) async -> Result<String, NotesBridgeError> {
        let created = await run(["create", html]).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard case .success = created else { return created }
        if case .failure(let error) = NotesNativeFormatter.format(
            title: title,
            itemTexts: items.map(\.text),
            completed: items.map(\.isStruck)
        ) {
            // The AppleScript write already succeeded. Native heading/checklist
            // styling is a best-effort enhancement; reporting failure here would
            // make callers retry creation and produce duplicate notes.
            DebugLog.line("notes native format skipped after create: \(error.message)")
        }
        return created
    }

    static func update(id: String, html: String, title: String, items: [IslandNoteItem]) async -> Result<Void, NotesBridgeError> {
        let updated = await run(["update", id, html]).map { _ in () }
        guard case .success = updated else { return updated }
        if case .failure(let error) = NotesNativeFormatter.format(
            title: title,
            itemTexts: items.map(\.text),
            completed: items.map(\.isStruck)
        ) {
            DebugLog.line("notes native format skipped after update: \(error.message)")
        }
        return .success(())
    }

    /// 只删除专用文件夹里 id 精确匹配的那一篇，不触碰其他账户或备忘录。
    static func delete(id: String) async -> Result<Void, NotesBridgeError> {
        await run(["delete", id]).map { _ in () }
    }

    private static func run(_ arguments: [String]) async -> Result<String, NotesBridgeError> {
        await executor.run(arguments)
    }

    fileprivate static func classify(_ stderr: String, status: Int32) -> NotesBridgeError {
        let lower = stderr.lowercased()
        if lower.contains("-1743")
            || lower.contains("not authorized to send apple events")
            || lower.contains("不允许发送 apple 事件")
            || lower.contains("not permitted to send apple events") {
            return .automationDenied
        }
        if stderr.contains("NOTE_NOT_FOUND") || lower.contains("can’t get note") || lower.contains("无法获得") {
            return .noteNotFound
        }
        let firstLine = stderr.split(whereSeparator: { $0.isNewline }).first.map(String.init) ?? "osascript \(status)"
        let cleaned = firstLine
            .replacingOccurrences(of: "execution error: ", with: "")
            .replacingOccurrences(of: "osascript: ", with: "")
        return .script(String(cleaned.prefix(160)))
    }
}
