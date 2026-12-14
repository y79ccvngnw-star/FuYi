import SwiftUI
import AppKit
import Translation

struct Caption:View {
    @ObservedObject var live:Live
    @ObservedObject var notes:Notes
    init(live:Live) { self.live = live; self.notes = live.notes }
    @AppStorage("size") var size = 26.0
    @AppStorage("showOriginal") var original = true
    let mint = Color(red:0.42,green:0.94,blue:0.82)
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:13) {
                Image(systemName:"waveform").foregroundStyle(mint).font(.title2)
                Text("浮译").font(.headline)
                Text(tr(live.status)).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(.secondary).font(.callout)
                Spacer()
                HStack(spacing:5) {
                    languageMenu(true)
                    Button { let old = live.src; live.src = live.dst; live.dst = old; live.error = "" } label:{ Image(systemName:"arrow.left.arrow.right").foregroundStyle(mint) }
                        .buttonStyle(.plain).disabled(!inputs.contains(live.dst)).help(tr("交换翻译方向"))
                    languageMenu(false)
                }.disabled(live.active || live.testing)
                Menu {
                    Menu(tr("界面语言")) {
                        ForEach(uiLanguages,id:\.self) { code in
                            Button((live.ui == code ? "✓ ":"")+(Locale(identifier:code).localizedString(forLanguageCode:code) ?? code)) { live.ui = code }
                        }
                    }
                    Toggle(tr("显示原文"),isOn:$original)
                    Button(tr("放大字幕")) { size = min(size+2,44) }.disabled(size>=44)
                    Button(tr("缩小字幕")) { size = max(size-2,16) }.disabled(size<=16)
                    Divider()
                    Button(tr("请求权限并开始内录")) { live.startSystem() }.disabled(live.active || live.testing)
                    Button(tr("打开录音权限设置")) { live.privacy() }
                    Button(tr("在访达中显示浮译")) { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
                    Divider()
                    Button(tr("模型与授权")) {
                        notes.catalog.showing = true
                        DispatchQueue.main.asyncAfter(deadline:.now()+0.2) { notes.open = true }
                    }.disabled(!notes.progress.isEmpty)
                    Button(tr("试译一句")) { demo() }.disabled(live.active || live.testing)
                    Button(tr("清空记录")) { live.lines.removeAll(); notes.reset() }.disabled(live.active || live.testing)
                    Button(tr("退出浮译")) { NSApp.terminate(nil) }
                } label:{ Image(systemName:"ellipsis.circle").font(.title3) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(tr("字幕与试译"))
            }
            Divider()
            if !live.error.isEmpty {
                ScrollView { Text(tr(live.error)).foregroundStyle(.orange).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }
                if live.system && (!live.active || live.status == "等待系统授权") {
                    HStack {
                        Button(tr("打开录音权限设置")) { live.privacy() }
                        Button(tr("在访达中显示浮译")) { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
                        if !live.active { Button(live.compatibility ? tr("改用仅系统声音"):tr("改用兼容模式")) { live.compatibility.toggle(); live.start() } }
                    }
                }
            } else if live.status == "未检测到声音" {
                VStack(alignment:.leading,spacing:8) {
                    Text(tr("请播放一段声音。若仍无字幕，请检查系统录音权限。"))
                    Button(tr("打开录音权限设置")) { live.privacy() }
                }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
            } else if let line = live.displayed {
                GeometryReader { geo in
                    VStack(alignment:.leading,spacing:7) {
                        if original && geo.size.height > 88 {
                            Text(line.raw).font(.system(size:min(18,max(14,size*0.65))))
                                .lineLimit(geo.size.height > 137 ? 2:1).truncationMode(.head)
                                .foregroundStyle(.white.opacity(0.72))
                        }
                        Text(line.output.isEmpty ? "…":line.output)
                            .font(.system(size:size,weight:.medium)).lineSpacing(3)
                            .minimumScaleFactor(0.68).truncationMode(.head)
                            .layoutPriority(1)
                    }.textSelection(.enabled).frame(width:geo.size.width,height:geo.size.height,alignment:.leading)
                }
            } else {
                VStack(alignment:.leading,spacing:7) {
                    Text(live.active ? (live.system ? tr("等待 Mac 播放声音…"):tr("请开始讲话…")) : (live.system ? tr("翻译 Mac 播放的声音"):tr("翻译麦克风里的讲话")))
                        .font(.system(size:22,weight:.medium))
                    Text(live.active ? tr("识别到语音后，这里会显示实时译文。") : (live.system ? tr("点「开始」自动申请录音权限，已授权时直接同传。") : tr("在上方选择语言，点「开始」显示实时字幕。")))
                        .foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
            }
            HStack(spacing:14) {
                Menu {
                    Button(tr("麦克风")) { live.system = false; live.error = ""; live.status = "准备就绪" }
                    Button(tr("仅系统声音")) { live.system = true; live.compatibility = false; live.error = ""; live.status = "准备就绪" }
                    Button(tr("系统声音 · 兼容模式")) { live.system = true; live.compatibility = true; live.error = ""; live.status = "准备就绪" }
                    Divider()
                    Button(tr("请求权限并开始内录")) { live.startSystem() }.disabled(live.testing)
                    Button(tr("打开录音权限设置")) { live.privacy() }
                } label:{ Label(live.system ? (live.compatibility ? tr("兼容模式"):tr("系统声音")):tr("麦克风"),systemImage:live.system ? "desktopcomputer":"mic") }
                .fixedSize().disabled(live.active)
                Button { live.voice.toggle() } label:{
                    Image(systemName:live.voice ? "speaker.wave.2.fill":"speaker.slash")
                        .foregroundStyle(live.voice ? mint:Color.white)
                }.help(live.voice ? tr("关闭译文朗读"):tr("朗读译文（建议使用耳机）"))
                Button { live.copy(false) } label:{ Image(systemName:"doc.on.doc") }
                    .disabled(live.displayed?.output.isEmpty != false).help(tr("复制译文"))
                Button { live.history.toggle() } label:{ Image(systemName:"clock.arrow.circlepath") }
                    .help(tr("双语记录")).popover(isPresented:$live.history) {
                        VStack {
                            HStack {
                                Text(tr("双语记录")).font(.headline)
                                Spacer()
                                Button(tr("总结")) { live.history = false; DispatchQueue.main.asyncAfter(deadline:.now()+0.28) { notes.open = true } }
                                Button(tr("复制全部")) { live.copy(true) }.disabled(live.lines.isEmpty)
                            }
                            Divider()
                            ScrollView {
                                if live.lines.isEmpty { Text(tr("暂无记录")).foregroundStyle(.secondary) }
                                LazyVStack(alignment:.leading,spacing:8) {
                                    ForEach(live.lines.reversed()) { l in
                                        Text(l.raw).foregroundStyle(.secondary)
                                        Text(l.output).font(.title3)
                                        Divider()
                                    }
                                }.textSelection(.enabled)
                            }
                        }.padding().frame(width:420,height:315)
                    }
                Button { notes.open.toggle() } label:{
                    Label(notes.progress.isEmpty ? tr("总结"):tr("生成中"),systemImage:"sparkles").font(.callout.weight(.medium)).foregroundStyle(mint)
                }.popover(isPresented:$notes.open) { SummaryView(notes:notes,live:live) }
                Spacer()
                Button { if live.active { live.stop() } else { live.start() } } label:{
                    Label(live.active ? tr("停止"):tr("开始"),systemImage:live.active ? "stop.fill":"play.fill")
                        .font(.headline).foregroundStyle(.black).lineLimit(1).minimumScaleFactor(0.65).frame(width:92,height:34)
                        .background(live.active ? Color(red:1,green:0.6,blue:0.55):mint,in:Capsule())
                }.buttonStyle(.plain).keyboardShortcut(.return,modifiers:.command).disabled(live.testing)
            }.buttonStyle(.borderless).font(.system(size:15))
        }.padding(.horizontal,20).padding(.vertical,16)
        .frame(minWidth:560,maxWidth:.infinity,minHeight:205,maxHeight:.infinity)
        .background(Color(red:0.065,green:0.093,blue:0.135)).preferredColorScheme(.dark)
    }
    func languageMenu(_ source:Bool) -> some View {
        let code = source ? live.src:live.dst
        return Menu {
            ForEach(source ? inputs:outputs,id:\.self) { id in
                Button((code == id ? "✓ ":"")+(Locale(identifier:live.ui).localizedString(forIdentifier:id) ?? id)) {
                    if source {live.src = id} else {live.dst = id}
                    live.error = ""
                }.disabled(id.prefix(2) == (source ? live.dst:live.src).prefix(2))
            }
        } label:{Text(code.uppercased()).font(.caption.bold())}.fixedSize()
    }
    func demo() {
        live.testing = true
        live.error = ""
        live.status = "正在试译"
        Task {
            defer { live.testing = false }
            do {
                let t = try await live.translator()
                let raw = samples[inputs.firstIndex(of:live.src) ?? 0]
                let text = try await t.translate(raw).targetText
                live.lines.append(Line(raw:raw,output:text,done:true))
                live.status = "试译完成"
            } catch { live.error = error.localizedDescription; live.status = "试译失败" }
        }
    }
}

@MainActor final class Delegate:NSObject,NSApplicationDelegate,NSWindowDelegate {
    let live = Live()
    var panel:NSPanel!
    func applicationDidFinishLaunching(_ notification:Notification) {
        live.notes.catalog.refreshAll()
        buildMenu()
        NotificationCenter.default.addObserver(self,selector:#selector(buildMenu),name:Notification.Name("FuYiLanguage"),object:nil)
        panel = NSPanel(contentRect:NSRect(x:0,y:0,width:620,height:235),styleMask:[.titled,.closable,.resizable,.utilityWindow],backing:.buffered,defer:false)
        panel.title = tr("浮译")
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.backgroundColor = NSColor(srgbRed:0.065,green:0.093,blue:0.135,alpha:1)
        panel.appearance = NSAppearance(named:.darkAqua)
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.contentView = NSHostingView(rootView:Caption(live:live))
        panel.setContentSize(NSSize(width:620,height:235))
        panel.center()
        panel.setFrameAutosaveName("FuYiPanel")
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
    }
    @objc func buildMenu() {
        let menu = NSMenu()
        let item = menu.addItem(withTitle:tr("浮译"),action:nil,keyEquivalent:"")
        let sub = NSMenu()
        sub.addItem(withTitle:tr("退出浮译"),action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        item.submenu = sub
        let edit = NSMenu(title:tr("编辑"))
        edit.addItem(withTitle:tr("剪切"),action:#selector(NSText.cut(_:)),keyEquivalent:"x")
        edit.addItem(withTitle:tr("复制"),action:#selector(NSText.copy(_:)),keyEquivalent:"c")
        edit.addItem(withTitle:tr("粘贴"),action:#selector(NSText.paste(_:)),keyEquivalent:"v")
        edit.addItem(withTitle:tr("全选"),action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
        menu.addItem(withTitle:tr("编辑"),action:nil,keyEquivalent:"").submenu = edit
        NSApp.mainMenu = menu
    }
    func windowWillClose(_ notification:Notification) { NSApp.terminate(nil) }
    func applicationWillTerminate(_ notification:Notification) { live.stop() }
}
@main struct FuYi {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = Delegate()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
