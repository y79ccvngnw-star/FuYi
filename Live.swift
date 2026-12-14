import SwiftUI
import Speech
import Translation

struct Line:Identifiable {
    let id = UUID()
    var raw:String
    var output = ""
    var done = false
}
let inputs = ["zh-CN","zh-TW","zh-HK","en-US","ja-JP","ko-KR","fr-FR","de-DE","es-ES","it-IT","pt-BR","hi-IN"]
let outputs = inputs + ["ar-SA","da","fi","he","id","ms","nb","nl","pl","ru","sv","th","tr","uk","vi"]
let samples = ["明天九点开会。","明天九點開會。","聽日九點開會。","The meeting starts tomorrow at nine.","会議は明日九時に始まります。","회의는 내일 아홉 시에 시작합니다.","La réunion commence demain à neuf heures.","Die Sitzung beginnt morgen um neun Uhr.","La reunión comienza mañana a las nueve.","La riunione inizia domani alle nove.","A reunião começa amanhã às nove.","बैठक कल नौ बजे शुरू होगी।"]
@MainActor final class Live:ObservableObject {
    @Published var ui = UserDefaults.standard.string(forKey:"ui") ?? "zh" { didSet { UserDefaults.standard.set(ui,forKey:"ui"); NotificationCenter.default.post(name:Notification.Name("FuYiLanguage"),object:nil) } }
    @Published var src = UserDefaults.standard.string(forKey:"src") ?? (UserDefaults.standard.bool(forKey:"english") ? "en-US":"zh-CN") { didSet {UserDefaults.standard.set(src,forKey:"src")} }
    @Published var dst = UserDefaults.standard.string(forKey:"dst") ?? (UserDefaults.standard.bool(forKey:"english") ? "zh-CN":"en-US") { didSet {UserDefaults.standard.set(dst,forKey:"dst")} }
    var english:Bool { !["zh","ja"].contains(String(src.prefix(2))) }
    func translator() async throws -> TranslationSession {
        let source = Locale.Language(identifier:src), target = Locale.Language(identifier:dst)
        let status = await LanguageAvailability().status(from:source,to:target)
        guard status == .installed else { throw Problem(tr(status == .unsupported ? "此语言组合不受支持。":"请在系统设置中下载所选语言的翻译包。")) }
        return TranslationSession(installedSource:source,target:target)
    }
    @Published var system = UserDefaults.standard.bool(forKey:"system") { didSet { UserDefaults.standard.set(system,forKey:"system") } }
    @Published var compatibility = UserDefaults.standard.bool(forKey:"compatibility") {
        didSet { UserDefaults.standard.set(compatibility,forKey:"compatibility") }
    }
    @Published var testing = false; @Published var history = false
    @Published var voice = false { didSet { if !voice { speaker.stopSpeaking(at:.immediate) } } }
    @Published var active = false
    @Published var status = "准备就绪"
    @Published var error = ""
    @Published var lines = [Line]()
    var last:Line? { lines.last }
    private var spoken = Set<UUID>()
    let notes = Notes()
    private let speaker = AVSpeechSynthesizer()
    private var feed:Feed?
    private var analyzer:SpeechAnalyzer?
    private var reader:Task<Void,Never>?
    private var setup:Task<Void,Never>?
    var session:TranslationSession?
    private var worker:Task<Void,Never>?
    var idle:Bool { worker == nil }
    private var epoch = 0
    private var base = 0
    private var startIndex = 0
    var displayed:Line? {
        if !active { return lines.last(where:{ !$0.output.isEmpty }) ?? last }
        let current = lines.dropFirst(startIndex)
        return current.last(where:{ !$0.output.isEmpty }) ?? current.last
    }
    private var pending = [UUID]()
    func stop(_ reason:String = "") {
        active = false
        epoch += 1

        setup?.cancel()
        reader?.cancel()
        if let a = analyzer { Task { await a.cancelAndFinishNow() } }
        analyzer = nil
        feed?.stop()
        feed = nil

        speaker.stopSpeaking(at:.immediate)
        error = reason
        status = reason.isEmpty ? "已停止":"需要处理"
        if let l = last, !l.done { lines[lines.count-1].done = true; enqueue(l.id) }
    }
    func startSystem() {
        guard !active else { return }
        system = true
        start()
    }
    func privacy() {
        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }
    // Request once per start. Keep the audio-only tap through setup so the
    // same capture request is used when the analyser is ready.
    private func authorizeSystem() async throws -> SystemTap? {
        status = "正在请求系统录音"
        NSApp.activate(ignoringOtherApps:true)
        if !compatibility {
            let tap = SystemTap()
            try tap.prepare()
            return tap
        }
        if CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() { return nil }
        status = "等待系统授权"
        error = tr("请在「屏幕与系统录音」允许浮译。授权后将自动重试，可点停止取消。")
        for _ in 0..<60 {
            try await Task.sleep(for:.seconds(1))
            try Task.checkCancellation()
            if CGPreflightScreenCaptureAccess() {
                error = ""
                return nil
            }
        }
        throw Problem(tr("未检测到授权。请在系统设置中允许浮译，若系统要求重启应用，请退出后重新打开。"))
    }
    func start() {
        guard !active else { return }
        epoch += 1
        let id = epoch
        worker?.cancel()
        worker = nil
        pending.removeAll()
        active = true
        error = ""
        startIndex = lines.count
        status = "正在准备"
        base = lines.count
        setup = Task { [self] in
            do {
                let preparedTap = system ? try await authorizeSystem() : nil
                try Task.checkCancellation()
                status = "正在准备"
                let translation = try await translator()
                try Task.checkCancellation()
                session = translation
                if !system {
                    let granted = await AVCaptureDevice.requestAccess(for:.audio)
                    try Task.checkCancellation()
                    guard granted else { throw Problem(tr("请在系统设置 → 隐私与安全性 → 麦克风中允许浮译。")) }
                }
                let locale = Locale(identifier:src)
                let m = SpeechTranscriber(locale:locale,preset:.progressiveTranscription)
                guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:[m]) else { throw Problem(tr("找不到对应语言的语音模型。")) }
                let a = SpeechAnalyzer(modules:[m])
                do { try await a.prepareToAnalyze(in:format) }
                catch {
                    guard let install = try await AssetInventory.assetInstallationRequest(supporting:[m]) else { throw error }
                    try await install.downloadAndInstall()
                    try Task.checkCancellation()
                    try await a.prepareToAnalyze(in:format)
                }
                try Task.checkCancellation()
                analyzer = a
                let f = Feed(format)
                reader = Task {
                    do {
                        for try await result in m.results {
                            if id != epoch { return }
                            receive(String(result.text.characters),final:result.isFinal)
                        }
                    } catch { if id == epoch { stop(error.localizedDescription) } }
                }
                try await a.start(inputSequence:f.input)
                try Task.checkCancellation()
                feed = f
                f.failure = { [weak self] message in Task { @MainActor [weak self] in
                    if self?.epoch == id { self?.stop(message) }
                }}
                if system {
                    status = "正在连接系统声音"
                    if let preparedTap {
                        try f.systemOnly(preparedTap)
                    } else {
                    do { try await f.system() }
                    catch { throw Problem(tr("请检查「隐私与安全性 → 屏幕与系统录音」权限，授权后重新打开浮译。")+error.localizedDescription) }
                    }
                } else { try f.mic() }
                try Task.checkCancellation()
                status = "正在听 · 连续转写"
                if system {
                    try await Task.sleep(for:.seconds(7))
                    if id == epoch && !f.hasSound {
                        status = "未检测到声音"
                    }
                }
            } catch { if id == epoch { stop(error.localizedDescription) } }
        }
    }
    // Each partial replaces only the current model utterance. Final punctuation
    // can move clause boundaries, so reconcile the entire mutable suffix.
    func receive(_ raw:String,final:Bool) {
        status = "正在听 · 连续转写"
        let parts = splitCaption(raw.trimmingCharacters(in:.whitespacesAndNewlines),english:english)
        guard !parts.isEmpty else { return }
        if lines.count > base + parts.count { lines.removeLast(lines.count-base-parts.count) }
        for (offset,text) in parts.enumerated() {
            let i = base + offset
            let done = final || offset < parts.count-1
            if i == lines.count {
                lines.append(Line(raw:text,done:done))
            } else {
                let old = lines[i]
                if old.raw == text && old.done == done { continue }
                lines[i].raw = text
                lines[i].done = done
                if !text.hasPrefix(old.raw) && !old.raw.hasPrefix(text) && old.raw.prefix(8) != text.prefix(8) {
                    lines[i].output = ""
                }
            }
            if done || text.count >= (english ? 10:4) { enqueue(lines[i].id) }
        }
        if final {
            base = lines.count
        }
    }
    private func enqueue(_ id:UUID) {
        if !pending.contains(id) { pending.append(id) }
        guard worker == nil, let session else { return }
        worker = Task {
            while !pending.isEmpty {
                if Task.isCancelled { return }
                let key = pending.removeFirst()
                guard let line = lines.first(where:{$0.id == key}) else { continue }
                do {
                    let translated = try await session.translate(line.raw).targetText
                    if Task.isCancelled { return }
                    if let i = lines.firstIndex(where:{$0.id == key}), lines[i].raw == line.raw || lines[i].raw.hasPrefix(line.raw) {
                        lines[i].output = translated
                        error = ""
                        if active && line.done && voice && spoken.insert(line.id).inserted {
                            let phrase = AVSpeechUtterance(string:translated)
                            phrase.voice = AVSpeechSynthesisVoice(language:dst)
                            phrase.rate = 0.53
                            speaker.speak(phrase)
                        }
                    }
                } catch {
                    if Task.isCancelled { return }
                    self.error = tr("翻译失败。")+error.localizedDescription
                }
                try? await Task.sleep(for:.milliseconds(160))
                if Task.isCancelled { return }
            }
            worker = nil
        }
    }
    func copy(_ all:Bool) {
        let text = all ? lines.map { $0.raw+"\n"+$0.output }.joined(separator:"\n\n") : displayed?.output ?? ""
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType:.string)
    }
}
