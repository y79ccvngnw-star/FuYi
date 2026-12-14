import Foundation

@main struct Tests {
    @MainActor static func main() async throws {
        let suite = "test.fuyi."+UUID().uuidString
        let d = UserDefaults(suiteName:suite)!
        defer { d.removePersistentDomain(forName:suite) }
        d.set("my-old-model",forKey:"codexModel")
        let p = Presets(d)
        precondition(p.active(3)?.model == "my-old-model")
        let expected = ["low","max","low","max","low","xhigh"]
        for (index,item) in Plan.examples.enumerated() {
            let service = try item.service()
            let args = service.arguments("answer")
            let flag = item.provider == .codex ? "model_reasoning_effort=\""+expected[index]+"\"":expected[index]
            precondition(args.filter{$0==flag}.count == 1 && args.contains(item.resolved))
            precondition(!args.contains("{effort}"))
        }
        let model = HarnessModel(id:"demo",name:"Demo",levels:["low"])
        p.choose(.codex,model)
        precondition(p.active(0)?.model == "demo" && p.active(50000)?.model == "demo")
        let again = Presets(d)
        again.edit(nil)
        again.draft = Plan(name:"custom",provider:.codex,model:"unlisted",level:"future")
        again.save()
        let plan = again.active(12345)!
        let args = try plan.service().arguments("answer")
        precondition(args.contains("model_reasoning_effort=\"future\""))
        again.quick(plan,"")
        let plain = try again.active(12345)!.service().arguments("answer")
        precondition(!plain.contains("-c"))
        let agy = Discovery.parseAgy("Fetching...\nneon-high\tNeon (High)\nneon-low\tNeon (Low)\nsolo\tSolo")
        precondition(agy.count == 2 && agy[0].levels == ["low","high"] && agy[1].levels.isEmpty)
        let cc = Discovery.parseClaude(["models":[["value":"default","supportedEffortLevels":["max"]],["value":"custom","supportsEffort":false]]])
        precondition(cc.count == 2 && cc[1].levels.isEmpty)
        let cx = Discovery.parseCodex(["data":[["id":"test","supportedReasoningEfforts":[["reasoningEffort":"persistent"]]],["id":"hidden","hidden":true]]])
        precondition(cx.count == 1 && cx[0].levels == ["persistent"])
        var count = 0
        var fail = false
        let loader:Catalog.Fetch = { _,_ in
            count += 1
            if fail { throw Problem("Offline") }
            return cx
        }
        let catalog = Catalog(d,lookup:{_ in "/test"},fetch:loader)
        catalog.refreshAll()
        precondition(count == 0 && catalog.busy.isEmpty && !catalog.permitted(.codex))
        catalog.allow(.codex)
        catalog.refreshAll(manual:true)
        await catalog.waitForSync(.codex)
        precondition(count == 1 && catalog.rows(.codex) == cx)
        let restart = Catalog(d,lookup:{_ in "/test"},fetch:loader)
        restart.refreshAll()
        await restart.waitForSync(.codex)
        precondition(count == 1 && restart.rows(.codex) == cx)
        restart.refreshAll(manual:true)
        await restart.waitForSync(.codex)
        precondition(count == 2)
        fail = true
        let tomorrow = Calendar.current.date(byAdding:.day,value:1,to:Date())!
        restart.refresh(.codex,now:tomorrow)
        await restart.waitForSync(.codex)
        restart.refresh(.codex,now:tomorrow)
        await restart.waitForSync(.codex)
        precondition(count == 3 && restart.rows(.codex) == cx && restart.entries[.codex]?.message == "Offline")
        let moved = Catalog(d,lookup:{_ in "/other"},fetch:loader)
        precondition(!moved.permitted(.codex) && moved.rows(.codex).isEmpty)
        restart.revoke(.codex)
        precondition(Catalog(d,lookup:{_ in "/test"},fetch:loader).entries.isEmpty)
        print("PASS: manual permission, daily sync, refresh, stale cache, revocation, path change, model parsing")
        print("PASS: routing, migration, persistence, model IDs, custom levels, CLI arguments")
    }
}
