import Speech
import ScreenCaptureKit
import AVFoundation

final class Feed: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var signal = false
    var hasSound:Bool { lock.lock(); defer { lock.unlock() }; return signal }
    private let converter:Converter
    let input:AsyncStream<AnalyzerInput>
    private let pipe:AsyncStream<AnalyzerInput>.Continuation
    init(_ format:AVAudioFormat) {
        converter = Converter(format)
        (input,pipe) = AsyncStream.makeStream(bufferingPolicy:.bufferingNewest(600))
        super.init()
    }
    func push(_ pcm:AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        if let converted = converter.convert(pcm) {
            if !signal, let samples = converted.int16ChannelData?[0] {
                signal = UnsafeBufferPointer(start:samples,count:Int(converted.frameLength)).contains { $0 > 10 || $0 < -10 }
            } else if converted.int16ChannelData == nil { signal = true }
            pipe.yield(AnalyzerInput(buffer:converted))
        }
    }
    private var tap:SystemTap?
    func systemOnly(_ t:SystemTap) throws {
        tap = t
        try t.start(self)
    }
    private var engine: AVAudioEngine?
    private var stream: SCStream?
    var failure: ((String)->Void)?
    func mic() throws {
        let e = AVAudioEngine()
        let input = e.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Problem(tr("未找到麦克风，请检查系统声音输入。")) }
        engine = e
        input.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer,_ in
            self?.push(buffer)
        }
        try e.start()
    }
    @MainActor func system() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true)
        guard let display = content.displays.first else { throw Problem(tr("无法连接显示器。")) }
        let filter = SCContentFilter(display:display, excludingWindows:[])
        let c = SCStreamConfiguration()
        c.width = 2
        c.height = 2
        c.minimumFrameInterval = CMTime(value:1,timescale:1)
        c.capturesAudio = true
        c.excludesCurrentProcessAudio = true
        c.sampleRate = 16000
        c.channelCount = 1
        let s = SCStream(filter:filter, configuration:c, delegate:self)
        try s.addStreamOutput(self,type:.audio,sampleHandlerQueue:DispatchQueue(label:"FuYi.audio"))
        try Task.checkCancellation()
        stream = s
        try await s.startCapture()
        if Task.isCancelled { try? await s.stopCapture() }
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio else { return }
        accept(buffer)
    }
    func accept(_ buffer:CMSampleBuffer) {
        guard buffer.isValid, buffer.numSamples > 0 else { return }
        guard let desc = buffer.formatDescription else { return }
        guard let pcm = AVAudioPCMBuffer(pcmFormat:AVAudioFormat(cmAudioFormatDescription:desc),frameCapacity:AVAudioFrameCount(buffer.numSamples)) else { return }
        pcm.frameLength = pcm.frameCapacity
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(buffer,at:0,frameCount:Int32(buffer.numSamples),into:pcm.mutableAudioBufferList) == noErr else { return }
        push(pcm)
    }
    func stream(_ stream:SCStream,didStopWithError error:Error) { failure?(error.localizedDescription) }
    func stop() {
        pipe.finish()
        tap?.stop()
        tap = nil
        engine?.stop()
        engine?.inputNode.removeTap(onBus:0)
        engine = nil
        if let s = stream { stream = nil; s.stopCapture(completionHandler:nil) }
    }
}
struct Problem: LocalizedError {
    let message: String
    init(_ message:String) { self.message = message }
    var errorDescription:String? { message }
}
