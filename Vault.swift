import Foundation
import Security
import CryptoKit

enum Vault {
    static func url(_ address:String) throws -> URL {
        var base = address.trimmingCharacters(in:.whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        if !base.hasSuffix("/chat/completions") { base += "/chat/completions" }
        guard let url = URL(string:base), let host = url.host, !host.isEmpty,
            url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
            url.scheme == "https" || (url.scheme == "http" && ["localhost","127.0.0.1","[::1]"].contains(host))
        else { throw Problem(tr("请输入 HTTPS 地址，密钥请单独填写。本机 localhost 可用 HTTP。")) }
        return url
    }
    static func account(_ address:String,_ model:String) throws -> String {
        let path = try url(address).absoluteString
        guard !model.isEmpty else { throw Problem(tr("请填写模型名称。")) }
        return SHA256.hash(data:Data((path+"\n"+model).utf8)).map{String(format:"%02x",$0)}.joined()
    }
    static func query(_ account:String) -> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:(Bundle.main.bundleIdentifier ?? "local.FuYi")+".summary.v1",kSecAttrAccount as String:account]
    }
    static func check(_ s:OSStatus) throws {
        if s != errSecSuccess { throw Problem("钥匙串操作失败（\(s)）。请检查登录钥匙串是否已解锁。") }
    }
    static func load(_ account:String) throws ->String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        var result:CFTypeRef?
        let s = SecItemCopyMatching(q as CFDictionary,&result)
        if s == errSecItemNotFound { return nil }
        try check(s)
        guard let data = result as? Data, let key = String(data:data,encoding:.utf8) else { throw Problem(tr("钥匙串数据读取失败。")) }
        return key
    }
    static func save(_ key:String,_ account:String) throws {
        let q = query(account)
        let data = [kSecValueData as String:Data(key.utf8)]
        let s = SecItemUpdate(q as CFDictionary,data as CFDictionary)
        if s == errSecItemNotFound {
            var item = q.merging(data){_,v in v}
            item[kSecAttrLabel as String] = tr("浮译 · 总结 API · ")+String(account.prefix(8))
            try check(SecItemAdd(item as CFDictionary,nil))
        } else { try check(s) }
    }
    static func remove(_ account:String) throws {
        let s = SecItemDelete(query(account) as CFDictionary)
        if s != errSecItemNotFound { try check(s) }
    }
}

struct Profile:Codable,Hashable {
    var address:String
    var model:String
    var secured:Bool
}
