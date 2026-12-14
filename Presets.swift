import SwiftUI

struct Plan:Identifiable,Codable,Equatable {
    var id = UUID()
    var name:String
    var provider:Provider
    var model:String
    var level:String
    var endpoint = ""
    var chunk = 12000
    var seconds = 600
    var prompt = "用简体中文写一句话概括、关键要点和明确的行动项（没有则省略）。保留人名、数字、否定与争议，不猜测。控制在 600 字以内。"
    var temperature = ""
    var keyID:String? { provider == .api ? try? Vault.account(endpoint,model):nil }
    var resolved:String { model.replacingOccurrences(of:"{effort}",with:level) }
    var description:String { [tr(provider.rawValue),resolved,level.isEmpty ? tr("服务默认"):level].joined(separator:" · ") }
    static let levels = ["none","minimal","low","medium","high","xhigh","max","ultra"]
    var suggested:[String] {
        switch provider {
        case .codex: return ["low","medium","high","xhigh","max","ultra"]
        case .claude: return ["low","medium","high","xhigh","max"]
        case .agy:
            if model.contains("carbon") || model.contains("claude-") { return ["low","medium","high"] }
            return ["low","medium","high","xhigh"]
        case .api: return Self.levels
        }
    }
    static var examples:[Plan] { [
        Plan(name:"Terra",provider:.codex,model:"gpt-6.1-terra",level:"low"),
        Plan(name:"Astra",provider:.codex,model:"gpt-6.3-astra",level:"max"),
        Plan(name:"Sonnet",provider:.claude,model:"sonnet",level:"low"),
        Plan(name:"Fable",provider:.claude,model:"fable",level:"max"),
        Plan(name:"Hydrogen",provider:.agy,model:"gemini-4-hydrogen-{effort}",level:"low"),
        Plan(name:"Neon",provider:.agy,model:"gemini-4-neon-{effort}",level:"xhigh")
    ] }
    func validate() throws {
        guard !name.isEmpty,!model.isEmpty,!resolved.hasPrefix("-"),!model.contains("\n") else { throw Problem(tr("请填写名称和有效模型 ID。")) }
        guard level.range(of:"^[A-Za-z0-9_-]*$",options:.regularExpression) != nil else { throw Problem(tr("档位只能包含字母、数字、短横线或下划线。")) }
        if level.isEmpty && model.contains("{effort}") { throw Problem(tr("模型 ID 中有 {effort}，请指定推理档位。")) }
        guard chunk >= 256,seconds > 0 else { throw Problem("分段最少 256 字符，超时需大于 0。") }
        if provider == .agy,let suffix = model.split(separator:"-").last, Self.levels.contains(String(suffix)),!level.isEmpty,level != suffix {
            throw Problem(tr("请将模型 ID 中固定的档位后缀改为 {effort} 或与推理档位保持一致。"))
        }
        if provider == .api {
            _ = try Vault.url(endpoint)
            guard !model.contains("{effort}") else { throw Problem(tr("自建 API 需填写固定的模型 ID。")) }
            if !temperature.isEmpty && Double(temperature)?.isFinite != true { throw Problem(tr("温度需为数字或留空。")) }
        }
    }
    func service() throws -> Service {
        try validate()
        var secret = ""
        if let keyID { secret = try Vault.load(keyID) ?? "" }
        return Service(provider:provider,address:endpoint,model:resolved,key:secret,selectedLevel:level,chunk:chunk,seconds:seconds,instructions:prompt,temperature:Double(temperature))
    }
}

@MainActor final class Presets:ObservableObject {
    private let store:UserDefaults
    @Published private(set) var plans:[Plan] = []
    @Published var selected = UUID() { didSet { store.set(selected.uuidString,forKey:"chosenPlan") } }
    @Published var editing = false
    @Published var draft = Plan(name:"",provider:.codex,model:"",level:"")
    @Published var secret = ""
    @Published var chunk = ""
    @Published var seconds = ""
    @Published var error = ""
    @Published var confirm = false
    @Published var eraseKey = false
    init(_ d:UserDefaults = .standard) {
        store = d
        if let data = d.data(forKey:"plans.v1"),let saved = try? JSONDecoder().decode([Plan].self,from:data) {
            plans = saved
        } else {
            let previous = Provider(rawValue:d.string(forKey:"backend") ?? "") ?? .codex
            for (p,key) in [(Provider.codex,"codexModel"),(.claude,"claudeModel"),(.agy,"agyModel")] {
                guard let m = d.string(forKey:key),!m.isEmpty else { continue }
                let suffix = String(m.split(separator:"-").last ?? "")
                plans.append(Plan(name:p.rawValue+tr(" · 原配置"),provider:p,model:m,level:p == .agy && Plan.levels.contains(suffix) ? suffix:"low"))
            }
            if let data = d.data(forKey:"apiProfiles"),let items = try? JSONDecoder().decode([Profile].self,from:data) {
                for item in items { plans.append(Plan(name:item.model,provider:.api,model:item.model,level:"",endpoint:item.address)) }
            }
            plans += Plan.examples
            selected = (plans.first{$0.provider == previous} ?? plans[0]).id
            persist()
        }
        selected = UUID(uuidString:d.string(forKey:"chosenPlan") ?? "") ?? selected
        if !plans.contains(where:{$0.id == selected}),let first = plans.first { selected = first.id }
    }
    func persist() {
        store.set(try? JSONEncoder().encode(plans),forKey:"plans.v1")
        store.set(selected.uuidString,forKey:"chosenPlan")
    }
    func active(_ count:Int) ->Plan? {
        return plans.first{$0.id == selected}
    }
    func choose(_ p:Provider,_ row:HarnessModel) {
        if let existing = plans.first(where:{$0.provider == p && $0.model == row.id}) { selected = existing.id; return }
        var value = Plan(name:row.name,provider:p,model:"",level:"low")
        row.apply(to:&value)
        plans.append(value)
        selected = value.id
        persist()
    }
    func edit(_ item:Plan?,copy:Bool = false) {
        draft = item ?? Plan(name:"",provider:.codex,model:"",level:"low")
        if copy { draft.id = UUID(); draft.name += tr(" 副本") }
        secret = ""; error = ""; eraseKey = false
        seconds = String(draft.seconds); chunk = String(draft.chunk)
        editing = true
    }
    func quick(_ plan:Plan,_ level:String) {
        guard let index = plans.firstIndex(where:{$0.id == plan.id}) else { return }
        if plan.provider == .agy, !level.isEmpty,let cut = plan.model.lastIndex(of:"-"),Plan.levels.contains(String(plan.model[plan.model.index(after:cut)...])) {
            plans[index].model = String(plan.model[...cut])+"{effort}"
        }
        plans[index].level = level
        persist()
    }
    func close() { secret = ""; editing = false; error = ""; eraseKey = false }
    func save() {
        do {
            var v = draft
            v.name = v.name.trimmingCharacters(in:.whitespacesAndNewlines)
            v.model = v.model.trimmingCharacters(in:.whitespacesAndNewlines)
            v.level = v.level.trimmingCharacters(in:.whitespacesAndNewlines)
            v.seconds = Int(seconds) ?? 0
            v.chunk = Int(chunk) ?? 0
            if v.provider != .api { v.endpoint = ""; v.temperature = "" }
            try v.validate()
            if let id = v.keyID {
                if eraseKey { try Vault.remove(id) }
                else if !secret.isEmpty { try Vault.save(secret,id) }
            }
            if let i = plans.firstIndex(where:{$0.id == v.id}) { plans[i] = v } else { plans.append(v) }
            selected = v.id
            persist(); close()
        } catch { self.error = error.localizedDescription }
    }
    func delete() {
        do {
            guard let original = plans.first(where:{$0.id == draft.id}) else { return }
            if let id = original.keyID,!plans.contains(where:{$0.id != original.id && $0.keyID == id}) { try Vault.remove(id) }
            plans.removeAll{$0.id == original.id}
            if selected == original.id { selected = plans.first?.id ?? UUID() }
            persist(); close()
        } catch { self.error = error.localizedDescription }
    }
}

struct PlanEditor:View {
    @ObservedObject var prefs:Presets
    @ObservedObject var catalog:Catalog
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text(tr("编辑总结方案")).font(.title2.bold())
                Spacer()
                Button(tr("取消")) { prefs.close() }
                Button(tr("保存方案")) { prefs.save() }.buttonStyle(.borderedProminent)
            }
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    TextField(tr("方案名称"),text:$prefs.draft.name)
                    Picker(tr("服务"),selection:$prefs.draft.provider) {
                        ForEach(Provider.allCases,id:\.self) { Text(tr($0.rawValue)).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden()
                    HStack {
                        TextField(tr("模型 ID 或别名"),text:$prefs.draft.model)
                        if prefs.draft.provider != .api {
                            let p = prefs.draft.provider
                            if !catalog.permitted(p) {
                                Button(tr("模型与授权")) { catalog.showing = true }
                            } else {
                                Menu(tr("选择模型")) {
                                    ForEach(catalog.rows(p)) { row in
                                        Button(row.label) { row.apply(to:&prefs.draft) }
                                    }
                                    Divider()
                                    Button(tr("刷新目录")) { catalog.refresh(p,manual:true) }.disabled(catalog.busy.contains(p))
                                }.fixedSize()
                                if catalog.busy.contains(p) { ProgressView().controlSize(.small) }
                            }
                        }
                    }
                    HStack {
                        TextField(tr("推理档位（留空使用服务默认）"),text:$prefs.draft.level)
                        Menu(tr("选择档位")) {
                            Button(tr("服务默认")) { prefs.draft.level = "" }
                            ForEach(catalog.levels(prefs.draft),id:\.self) { level in Button(level) { prefs.draft.level = level } }
                        }.fixedSize()
                    }
                    if prefs.draft.provider == .agy {
                        Text(tr("在模型 ID 中写 {effort} 可跟随档位变化，例如 gemini-4-neon-{effort}。")).font(.callout).foregroundStyle(.secondary)
                    }
                    if prefs.draft.provider == .api {
                        TextField(tr("OpenAI 兼容接口地址"),text:$prefs.draft.endpoint)
                        HStack {
                            SecureField(tr("API Key · 留空沿用已保存的密钥"),text:$prefs.secret).disabled(prefs.eraseKey)
                            TextField(tr("温度（可选）"),text:$prefs.draft.temperature).frame(width:115)
                        }
                        Toggle(tr("保存时移除此地址与模型共用的钥匙串密钥"),isOn:$prefs.eraseKey)
                    }
                    HStack {
                        field(tr("每段字符数"),tr("至少 256"),$prefs.chunk)
                        field(tr("超时（秒）"),tr("每次请求"),$prefs.seconds)
                    }
                    Text(tr("总结提示词")).font(.headline)
                    TextEditor(text:$prefs.draft.prompt).font(.body).frame(height:90).padding(5).background(.quaternary,in:RoundedRectangle(cornerRadius:7))
                    if prefs.plans.contains(where:{$0.id == prefs.draft.id}) {
                        Button(tr("删除方案"),role:.destructive) { prefs.confirm = true }
                        .alert(tr("删除此方案？没有其他方案使用的对应密钥也会删除。"),isPresented:$prefs.confirm) {
                            Button(tr("取消"),role:.cancel) {}
                            Button(tr("删除"),role:.destructive) { prefs.delete() }
                        }
                    }
                }.padding(3)
            }
            if !prefs.error.isEmpty { Text(prefs.error).foregroundStyle(.orange) }
        }.onChange(of:prefs.draft.provider) {
            if prefs.draft.provider == .api { prefs.draft.level = "" }
        }.onChange(of:prefs.draft.keyID) { prefs.secret = ""; prefs.eraseKey = false }
    }
    func field(_ title:String,_ hint:String,_ value:Binding<String>) -> some View {
        VStack(alignment:.leading) { Text(title).font(.callout); TextField(hint,text:value) }
    }
}
