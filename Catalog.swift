import SwiftUI

struct CatalogEntry:Codable {
    var path:String
    var attempted:Date?
    var updated:Date?
    var models:[HarnessModel] = []
    var message = ""
    func due(_ now:Date) -> Bool {
        guard let attempted else { return true }
        return !Calendar.current.isDate(attempted,inSameDayAs:now)
    }
}

@MainActor final class Catalog:ObservableObject {
    typealias Fetch = (Provider,String) async throws -> [HarnessModel]
    private let store:UserDefaults
    private let fetch:Fetch
    private let lookup:(Provider)->String?
    private var jobs:[Provider:Task<Void,Never>] = [:]
    private var tokens:[Provider:UUID] = [:]
    @Published var showing = false
    @Published var pending:Provider?
    @Published private(set) var entries:[Provider:CatalogEntry] = [:]
    @Published private(set) var busy = Set<Provider>()
    init(_ defaults:UserDefaults = .standard,lookup:@escaping (Provider)->String? = {$0.exe},fetch:@escaping Fetch = Discovery.fetch) {
        store = defaults
        self.lookup = lookup
        self.fetch = fetch
        for p in Provider.harnesses {
            if let data = defaults.data(forKey:Self.key(p)),let item = try? JSONDecoder().decode(CatalogEntry.self,from:data) {
                entries[p] = item
            }
        }
    }
    static func key(_ p:Provider)->String { "catalog.v1."+p.rawValue }
    func permitted(_ p:Provider)->Bool {
        if p == .api { return true }
        guard let path = entries[p]?.path else { return false }
        return lookup(p) == path
    }
    func rows(_ p:Provider) -> [HarnessModel] { permitted(p) ? entries[p]?.models ?? []:[] }
    func levels(_ plan:Plan) -> [String] {
        let list = rows(plan.provider)
        let item = list.first { row in
            if row.id == plan.model { return true }
            return row.id.contains("{effort}") && row.levels.contains { row.id.replacingOccurrences(of:"{effort}",with:$0) == plan.model }
        }
        return item?.levels ?? plan.suggested
    }
    func allow(_ p:Provider) {
        guard p != .api, let path = lookup(p) else { return }
        revoke(p)
        entries[p] = CatalogEntry(path:path)
        refresh(p,manual:true)
    }
    func revoke(_ p:Provider) {
        tokens[p] = nil
        jobs.removeValue(forKey:p)?.cancel()
        busy.remove(p)
        entries[p] = nil
        store.removeObject(forKey:Self.key(p))
    }
    private func save(_ p:Provider,_ entry:CatalogEntry) {
        entries[p] = entry
        store.set(try? JSONEncoder().encode(entry),forKey:Self.key(p))
    }
    func refreshAll(manual:Bool = false) {
        for p in Provider.harnesses { refresh(p,manual:manual) }
    }
    func refresh(_ p:Provider,manual:Bool = false,now:Date = Date()) {
        guard var entry = entries[p],permitted(p),!busy.contains(p),manual || entry.due(now) else { return }
        let token = UUID()
        tokens[p] = token
        busy.insert(p)
        entry.attempted = now
        entry.message = ""
        save(p,entry)
        jobs[p] = Task { [weak self,fetch] in
            do {
                let models = try await fetch(p,entry.path)
                guard !models.isEmpty else { throw Problem(tr("未返回可用模型")) }
                entry.models = models
                entry.updated = Date()
            } catch {
                entry.message = (error as? Problem)?.message ?? tr("目录读取失败，请检查工具版本或登录状态")
            }
            guard let self, !Task.isCancelled, self.tokens[p] == token else { return }
            self.save(p,entry)
            self.busy.remove(p)
            self.jobs[p] = nil
        }
    }
    func waitForSync(_ p:Provider) async { await jobs[p]?.value }
}

extension Provider {
    var loginCommand:String {
        switch self {
        case .codex:return "codex login"
        case .claude:return "claude auth login"
        case .agy:return "agy login"
        case .api:return ""
        }
    }
}

struct CatalogView:View {
    @ObservedObject var catalog:Catalog
    @ObservedObject var prefs:Presets
    var body:some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Text(tr("模型与授权")).font(.title2.bold())
                Spacer()
                Button(tr("全部刷新")) { catalog.refreshAll(manual:true) }
                    .disabled(!Provider.harnesses.contains{catalog.permitted($0) && !catalog.busy.contains($0)})
                Button(tr("返回")) { catalog.showing = false }
            }
            Text(tr("授权后，浮译每天首次打开时读取模型和推理档位。只有点击生成时，才会把原文交给所选工具。")).foregroundStyle(.secondary)
            ScrollView {
                VStack(spacing:10) {
                    ForEach(Provider.harnesses,id:\.self) { p in
                        card(p)
                    }
                }
            }
            Text(tr("请先在各工具中登录。取消授权会清除本地目录，保留自定义方案和工具登录状态。")).foregroundStyle(.secondary).font(.callout)
        }.alert(tr("允许浮译使用 ")+(catalog.pending?.rawValue ?? "")+"？",isPresented:Binding(get:{catalog.pending != nil},set:{if !$0 { catalog.pending = nil }}),presenting:catalog.pending) { p in
            Button(tr("取消"),role:.cancel) {}
            Button(tr("授权并读取")) { catalog.allow(p) }
        } message: { p in
            Text(tr("请确认命令行工具路径。授权后将每日读取模型，点击生成时会使用该工具的账号和额度。")+(p.exe ?? tr("工具未安装")))
        }
    }
    func card(_ p:Provider)->some View {
        let entry = catalog.entries[p]
        let enabled = catalog.permitted(p)
        let rows = catalog.rows(p)
        let busy = catalog.busy.contains(p)
        return VStack(alignment:.leading,spacing:7) {
            HStack {
                Text(p.rawValue).font(.headline)
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                if enabled {
                    Button(tr("刷新")) { catalog.refresh(p,manual:true) }.disabled(busy)
                }
                if entry != nil { Button(tr("取消授权")) { catalog.revoke(p) } }
                if !enabled {
                    Button(tr("授权")) { catalog.pending = p }.disabled(p.exe == nil)
                }
            }
            if !enabled {
                Text(p.exe == nil ? tr("未检测到工具") : entry == nil ? tr("等待授权"):tr("程序路径已变化，请重新授权")).foregroundStyle(.secondary)
            } else {
                if let warning = entry?.message,!warning.isEmpty { Text(warning).foregroundStyle(.orange) }
                HStack {
                    if !rows.isEmpty {
                        Menu(String(rows.count)+" · "+tr("新建方案")) {
                            ForEach(rows) { row in
                                Button(row.label) {
                                    var plan = Plan(name:row.name,provider:p,model:"",level:"")
                                    row.apply(to:&plan)
                                    prefs.edit(plan)
                                    catalog.showing = false
                                }
                            }
                        }.fixedSize()
                    }
                    if let updated = entry?.updated {
                        Text(updated.formatted(date:.abbreviated,time:.shortened)).foregroundStyle(.secondary)
                    } else { Text(busy ? tr("读取中…"):tr("暂无缓存")).foregroundStyle(.secondary) }
                }
            }
            Text(tr("终端登录  ")+p.loginCommand).font(.system(.caption,design:.monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
        }.padding(12).background(.quaternary,in:RoundedRectangle(cornerRadius:10))
    }
}
