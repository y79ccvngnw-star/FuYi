import Foundation
let uiLanguages = ["zh","en","ja","ko","fr","de","es"]
private let labels:[String:[String:String]] = {
    guard let url = Bundle.main.url(forResource:"Languages",withExtension:"json"), let data = try? Data(contentsOf:url) else { return [:] }
    return (try? JSONDecoder().decode([String:[String:String]].self,from:data)) ?? [:]
}()
func tr(_ value:String)->String {
    let lang = UserDefaults.standard.string(forKey:"ui") ?? "zh"
    if lang == "zh" { return value }
    return labels[lang]?[value] ?? labels["en"]?[value] ?? value
}
