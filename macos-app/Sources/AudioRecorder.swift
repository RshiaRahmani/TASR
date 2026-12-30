import AVFoundation
import Foundation

final class AudioRecorder {
    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16,
        sampleRate: 16_000,
        channels: 1,
        interleaved: true
    )!

    private let bufferQueue = DispatchQueue(label: "com.tasr.audio.buffer")
    private var pendingPCM = Data()
    private let flushThresholdBytes = 5120 // ~160 ms at 16 kHz mono Int16
    private var isRunning = false

    var onAudioChunk: ((Data) -> Void)?
    var onAudioLevel: ((Float) -> Void)?

    func start() throws {
        guard !isRunning else { return }

        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw NSError(
                domain: "TASR.AudioRecorder",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "No active microphone input found."]
            )
        }

        converter = AVAudioConverter(from: inputFormat, to: targetFormat)
        bufferQueue.sync { pendingPCM.removeAll(keepingCapacity: true) }

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
            self?.process(buffer: buffer)
        }

        engine.prepare()
        try engine.start()
        isRunning = true
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false

        engine.inputNode.removeTap(onBus: 0)
        engine.stop()

        let remaining: Data = bufferQueue.sync {
            let copy = pendingPCM
            pendingPCM.removeAll(keepingCapacity: false)
            return copy
        }
        if !remaining.isEmpty {
            onAudioChunk?(remaining)
        }
        onAudioLevel?(0)
    }

    private func process(buffer: AVAudioPCMBuffer) {
        guard let converter else { return }

        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let outFrames = AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio)) + 16
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outFrames) else {
            return
        }

        var error: NSError?
        var providedInput = false
        converter.convert(to: outBuffer, error: &error) { _, outStatus in
            if providedInput {
                outStatus.pointee = .noDataNow
                return nil
            }
            providedInput = true
            outStatus.pointee = .haveData
            return buffer
        }

        guard error == nil, outBuffer.frameLength > 0, let int16Ptr = outBuffer.int16ChannelData?[0] else {
            return
        }

        let frameCount = Int(outBuffer.frameLength)
        let byteCount = frameCount * MemoryLayout<Int16>.size
        let chunk = Data(bytes: int16Ptr, count: byteCount)

        // Compute RMS level normalized to 0...1 for the HUD visualizer
        var sumSq: Float = 0
        for i in 0..<frameCount {
            let s = Float(int16Ptr[i]) / Float(Int16.max)
            sumSq += s * s
        }
        let rms = sqrt(sumSq / Float(max(1, frameCount)))
        let level = min(1.0, max(0.0, (rms - 0.01) * 5.0))
        onAudioLevel?(level)

        var toEmit: Data?
        bufferQueue.sync {
            pendingPCM.append(chunk)
            if pendingPCM.count >= flushThresholdBytes {
                toEmit = pendingPCM
                pendingPCM.removeAll(keepingCapacity: true)
            }
        }
        if let toEmit {
            onAudioChunk?(toEmit)
        }
    }
}
