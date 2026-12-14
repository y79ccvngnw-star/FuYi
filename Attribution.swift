import Foundation

struct CallResult {
    let text:String
    var info = ""
}

extension Service {
    var requestedModel:String { model }
    var effort:String { selectedLevel }
    func attributed(_ body:String,_ metadata:String) throws -> CallResult {
        var text = body
        var reported = [String]()
        var level = ""
        var usageOnly = false
        func add(_ value:Any?) {
            if let id = value as? String, !id.isEmpty, id.count < 160, !id.contains("\n"), !reported.contains(id) { reported.append(id) }
        }
        if provider == .codex {
            var inHeader = false
            for part in metadata.prefix(16384).split(separator:"\n") {
                let line = part.trimmingCharacters(in:.whitespacesAndNewlines)
                if line == "user" || line.hasPrefix("session id:") { break }
                if line.hasPrefix("OpenAI Codex v") { inHeader = true }
                guard inHeader else { continue }
                if line.hasPrefix("model: ") { add(String(line.dropFirst(7))) }
                if line.hasPrefix("reasoning effort: ") { level = String(line.dropFirst("reasoning effort: ".count)) }
            }
        } else if provider == .claude || provider == .agy {
            var usage = [String]()
            var lastModel:String?
            var result:[String:Any]?
            for line in body.split(separator:"\n") {
                guard let event = try? JSONSerialization.jsonObject(with:Data(line.utf8)) as? [String:Any] else { continue }
                if provider == .claude {
                    if event["type"] as? String == "assistant", let message = event["message"] as? [String:Any],let id = message["model"] as? String { lastModel = id }
                    if event["type"] as? String == "result" { result = event }
                } else if event["event"] as? String == "result" { result = event["result"] as? [String:Any] }
            }
            guard let result, result["is_error"] as? Bool != true, result["status"] as? String != "ERROR",
                  let output = result[provider == .claude ? "result":"response"] as? String else {
                throw Problem("\(provider.rawValue) 未返回有效总结，请检查模型和登录状态。")
            }
            text = output
            if let dict = result["modelUsage"] as? [String:Any] { usage = dict.keys.sorted() }
            add(lastModel)
            if reported.isEmpty { add(result["model"] ?? result["model_id"]) }
            if reported.isEmpty, let u = result["usage"] as? [String:Any] { add(u["model"] ?? u["model_id"]) }
            if reported.isEmpty { usage.forEach { add($0) }; usageOnly = !reported.isEmpty }
            level = (result["reasoning_effort"] ?? result["effort"]) as? String ?? ""
        }
        let clean = text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !clean.isEmpty else { throw Problem(tr("未收到总结，请检查服务是否登录。")) }
        if provider == .api { return CallResult(text:clean) }
        let label = reported.isEmpty ? (requestedModel.isEmpty ? tr("模型未回报") : tr("请求模型 ")+requestedModel) :
            (usageOnly ? tr("用量记录 ") : "") + reported.joined(separator:"、")
        let detail = level.isEmpty ? (effort.isEmpty ? tr("档位由服务决定"):tr("请求档位 ")+effort) : tr("推理档位 ")+level
        return CallResult(text:clean,info:label+" · "+detail)
    }
    func format(_ final:CallResult,_ parts:[String]) -> String {
        guard provider != .api else { return final.text }
        var footer = provider.rawValue+" · "+final.info
        if !parts.isEmpty {
            footer += " · 共 \(parts.count+1) 次调用"
            let others = Set(parts).subtracting([final.info]).sorted()
            if !others.isEmpty { footer += "\n分段另用 "+others.joined(separator:"；") }
        }
        return final.text+"\n\n—— "+footer
    }
}
