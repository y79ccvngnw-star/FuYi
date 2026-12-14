import CoreAudio
import AVFoundation

final class SystemTap {
    private let uid = UUID()
    private var tap:AudioObjectID = 0
    private var device:AudioObjectID = 0
    private var io:AudioDeviceIOProcID?
    private let queue = DispatchQueue(label:"FuYi.systemAudio")
    private func check(_ status:OSStatus,_ action:String) throws {
        if status != noErr { throw Problem("\(action)失败（\(status)）。请检查「仅系统录音」权限，或从音源菜单切换到兼容模式。") }
    }
    func prepare() throws {
        var pid = getpid()
        var own:AudioObjectID = 0
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyTranslatePIDToProcessObject,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        _ = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),&address,UInt32(MemoryLayout<pid_t>.size),&pid,&size,&own)
        let desc = CATapDescription(monoGlobalTapButExcludeProcesses:own == 0 ? []:[own])
        desc.name = tr("浮译 · 系统声音")
        desc.uuid = uid
        desc.isPrivate = true
        desc.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(desc,&tap),tr("连接系统声音"))
    }
    func start(_ feed:Feed) throws {
        guard tap != 0 else { throw Problem(tr("未能连接系统音频接口。")) }
        var address = AudioObjectPropertyAddress(mSelector:kAudioTapPropertyFormat,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        var size:UInt32 = 0
        var asbd = AudioStreamBasicDescription()
        size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        address.mSelector = kAudioTapPropertyFormat
        try check(AudioObjectGetPropertyData(tap,&address,0,nil,&size,&asbd),tr("获取声音格式"))
        guard let format = AVAudioFormat(streamDescription:&asbd) else { throw Problem(tr("不支持当前输出格式，请尝试兼容模式。")) }
        let config:[String:Any] = [
            kAudioAggregateDeviceNameKey:tr("浮译 · 系统声音"),
            kAudioAggregateDeviceUIDKey:UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey:true,
            kAudioAggregateDeviceTapAutoStartKey:true,
            kAudioAggregateDeviceTapListKey:[[kAudioSubTapUIDKey:uid.uuidString,kAudioSubTapDriftCompensationKey:true]]
        ]
        try check(AudioHardwareCreateAggregateDevice(config as CFDictionary,&device),tr("创建音频输入"))
        try check(AudioDeviceCreateIOProcIDWithBlock(&io,device,queue) { [weak feed] _,data,_,_,_ in
            guard let feed, data.pointee.mNumberBuffers > 0, data.pointee.mBuffers.mDataByteSize > 0,
                  let pcm = AVAudioPCMBuffer(pcmFormat:format,bufferListNoCopy:data,deallocator:nil) else { return }
            feed.push(pcm)
        },tr("连接音频输入"))
        try check(AudioDeviceStart(device,io),tr("启动系统录音"))
    }
    func stop() {
        if let io {
            AudioDeviceStop(device,io)
            AudioDeviceDestroyIOProcID(device,io)
            self.io = nil
        }
        if device != 0 { AudioHardwareDestroyAggregateDevice(device); device = 0 }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap); tap = 0 }
    }
    deinit { stop() }
}
