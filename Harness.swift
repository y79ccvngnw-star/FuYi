import Foundation
import Darwin

struct HarnessModel:Codable,Equatable,Identifiable {
    let id:String
    var name:String
    var levels:[String]
    var preferred:String = ""
    var label:String { name == id ? id : name+" · "+id }
    func apply(to plan:inout Plan) {
        plan.model = id
        if !levels.contains(plan.level) { plan.level = levels.contains(preferred) ? preferred : levels.first ?? "" }
        if plan.name.isEmpty { plan.name = name }
    }
}

enum Discovery {
    typealias Object = [String:Any]
    static func parseCodex(_ page:Object) -> [HarnessModel] {
        (page["data"] as? [Object] ?? []).compactMap { row in
            guard let id = row["id"] as? String,!id.isEmpty,row["hidden"] as? Bool != true else { return nil }
            let levels = (row["supportedReasoningEfforts"] as? [Object] ?? []).compactMap{$0["reasoningEffort"] as? String}
            return HarnessModel(id:id,name:row["displayName"] as? String ?? id,levels:levels,preferred:row["defaultReasoningEffort"] as? String ?? "")
        }
    }
    static func parseClaude(_ response:Object) -> [HarnessModel] {
        (response["models"] as? [Object] ?? []).compactMap { row in
            guard let id = row["value"] as? String,!id.isEmpty else { return nil }
            let levels = row["supportsEffort"] as? Bool == false ? [] : row["supportedEffortLevels"] as? [String] ?? []
            return HarnessModel(id:id,name:row["displayName"] as? String ?? id,levels:levels)
        }
    }
    static func parseAgy(_ text:String) -> [HarnessModel] {
        var rows = [HarnessModel]()
        for line in text.split(whereSeparator:{$0.isNewline}) {
            let parts = line.split(separator:"\t",maxSplits:1)
            guard parts.count == 2,!parts[0].contains(where:{$0.isWhitespace}) else { continue }
            let id = String(parts[0]), name = String(parts[1]).trimmingCharacters(in:.whitespaces)
            if let cut = id.lastIndex(of:"-"),Plan.levels.contains(String(id[id.index(after:cut)...])) {
                let model = String(id[...cut])+"{effort}"
                let level = String(id[id.index(after:cut)...])
                if let index = rows.firstIndex(where:{$0.id == model}) {
                    if !rows[index].levels.contains(level) { rows[index].levels.append(level) }
                } else {
                    let base = name.components(separatedBy:" (").first ?? name
                    rows.append(HarnessModel(id:model,name:base,levels:[level],preferred:level))
                }
            } else { rows.append(HarnessModel(id:id,name:name,levels:[])) }
        }
        for i in rows.indices {
            rows[i].levels = Plan.levels.filter{rows[i].levels.contains($0)}
            rows[i].preferred = rows[i].levels.first ?? ""
        }
        return rows
    }
    static func fetch(_ p:Provider,_ path:String) async throws ->[HarnessModel] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("FuYiModels-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? FileManager.default.removeItem(at:dir) }
        let check:[String]
        switch p {
        case .codex: check = ["login","status"]
        case .claude: check = ["auth","status","--json"]
        case .agy: check = ["login","--status"]
        case .api: return []
        }
        let auth = try await communicate(path,dir,check,nil)
        if p == .claude {
            guard let obj = try? JSONSerialization.jsonObject(with:auth) as? Object,obj["loggedIn"] as? Bool == true else { throw Problem(tr("请先登录 Claude Code")) }
        }
        try Task.checkCancellation()
        let args:[String]
        switch p {
        case .codex: args = ["app-server","--listen","stdio://"]
        case .claude: args = ["-p","--input-format","stream-json","--output-format","stream-json","--verbose","--disable-slash-commands","--strict-mcp-config","--no-session-persistence","--tools",""]
        case .agy: args = ["models"]
        case .api: return []
        }
        let data = try await communicate(path,dir,args,p)
        let items = p == .agy ? parseAgy(String(decoding:data,as:UTF8.self)) : try JSONDecoder().decode([HarnessModel].self,from:data)
        var ids = Set<String>()
        let rows = items.filter{ids.insert($0.id).inserted}
        guard !rows.isEmpty else { throw Problem(tr("未获取到模型，请检查登录或 CLI 版本")) }
        return rows
    }

    // Only requests CLI metadata. No inference turn or user message is sent.
    private static func communicate(_ path:String,_ directory:URL,_ args:[String],_ kind:Provider?) async throws -> Data {
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath:path)
        process.currentDirectoryURL = directory
        process.arguments = args
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.environment = Provider.environment
        try process.run()
        let writer = input.fileHandleForWriting
        let fd = output.fileHandleForReading.fileDescriptor
        defer {
            try? writer.close()
            if process.isRunning { process.terminate() }
        }
        guard fcntl(fd,F_SETFL,O_NONBLOCK) != -1 else { throw Problem(tr("无法连接 CLI")) }
        _ = fcntl(writer.fileDescriptor,F_SETNOSIGPIPE,1)
        func send(_ obj:Object) throws {
            var data = try JSONSerialization.data(withJSONObject:obj)
            data.append(10)
            try writer.write(contentsOf:data)
        }
        if kind == .codex {
            try send(["id":1,"method":"initialize","params":["clientInfo":["name":"fuyi","version":"1.5"]]])
            try send(["method":"initialized"])
            try send(["id":2,"method":"model/list","params":["limit":100]])
        } else if kind == .claude {
            try send(["type":"control_request","request_id":"catalog","request":["subtype":"initialize"]])
        } else { try? writer.close() }
        let deadline = Date().addingTimeInterval(50)
        var data = Data(), bytes = [UInt8](repeating:0,count:32768)
        var all = [HarnessModel](), page = 2
        while Date() < deadline {
            try Task.checkCancellation()
            let n = read(fd,&bytes,bytes.count)
            if n > 0 {
                data.append(contentsOf:bytes.prefix(n))
                guard data.count < 16*1024*1024 else { throw Problem(tr("模型目录响应过大")) }
                if kind != .codex && kind != .claude { continue }
                while let end = data.firstIndex(of:10) {
                    let line = data[..<end]
                    data.removeSubrange(...end)
                    guard let obj = try? JSONSerialization.jsonObject(with:line) as? Object else { continue }
                    if kind == .codex, obj["id"] as? Int == page {
                        guard let result = obj["result"] as? Object else { throw Problem(tr("Codex 目录请求失败")) }
                        all += parseCodex(result)
                        if let cursor = result["nextCursor"] as? String,!cursor.isEmpty {
                            page += 1
                            try send(["id":page,"method":"model/list","params":["limit":100,"cursor":cursor] as Object])
                        } else { return try JSONEncoder().encode(all) }
                    }
                    if kind == .claude, obj["type"] as? String == "control_response",
                       let reply = obj["response"] as? Object, reply["request_id"] as? String == "catalog",
                       let root = reply["response"] as? Object {
                        return try JSONEncoder().encode(parseClaude(root))
                    }
                }
            } else if !process.isRunning {
                guard process.terminationStatus == 0 else { throw Problem(kind == nil ? tr("请先在终端登录此工具"):tr("模型读取失败，请检查 CLI 和网络")) }
                return data
            } else { try await Task.sleep(for:.milliseconds(80)) }
        }
        throw Problem(tr("读取超时，请稍后刷新"))
    }
}
