import AVFoundation
import Speech

final class Converter: @unchecked Sendable {
    let target: AVAudioFormat
    private var resampler: AVAudioConverter?
    init(_ target:AVAudioFormat) { self.target = target }
    func convert(_ pcm:AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if resampler?.inputFormat != pcm.format {
            resampler = AVAudioConverter(from:pcm.format,to:target)
            resampler?.primeMethod = .none
        }
        let count = AVAudioFrameCount(ceil(Double(pcm.frameLength)*target.sampleRate/pcm.format.sampleRate))+32
        guard let resampler, let out = AVAudioPCMBuffer(pcmFormat:target,frameCapacity:count) else { return nil }
        var sent = false
        let result = resampler.convert(to:out,error:nil) { _,status in
            if sent { status.pointee = .noDataNow; return nil }
            sent = true
            status.pointee = .haveData
            return pcm
        }
        return result == .error || out.frameLength == 0 ? nil : out
    }
}

func splitCaption(_ raw:String,english:Bool) -> [String] {
    var result = [String]()
    var chunk = ""
    var words = 0
    let units = english ? raw.split(whereSeparator:{$0.isWhitespace}).map(String.init) : raw.map(String.init)
    for (index,unit) in units.enumerated() {
        if english && !chunk.isEmpty { chunk += " " }
        chunk += unit
        words += 1
        let end = unit.last!
        let terminal = "。！？!?；;".contains(end) || (end == "." && unit.count > 2 && !["Mr.","Mrs.","Ms.","Dr.","U.S.","e.g."].contains(unit))
        let clause = "，,：:".contains(end) && words >= (english ? 6:12)
        let next = index+1 < units.count ? units[index+1].lowercased() : ""
        let pivot = words >= (english ? 11:22) && ["and","but","because","which","who","so","而","但","因"].contains(next)
        if terminal || (clause && !["who","which","that"].contains(next)) || (pivot && !["who","which"].contains(next)) || words >= (english ? 25:38) {
            result.append(chunk)
            chunk = ""
            words = 0
        }
    }
    if !chunk.isEmpty { result.append(chunk) }
    return result
}
