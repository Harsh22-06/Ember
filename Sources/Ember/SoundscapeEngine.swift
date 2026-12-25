import AVFoundation
import Combine
import EmberCore
import Foundation

/// Lock-free, allocation-free procedural audio DSP core executed on the real-time audio thread.
private final class SoundscapeDSP: @unchecked Sendable {
    // Control parameters updated from MainActor (single-word aligned scalar writes)
    var modeRaw: Int32 = 0
    var targetGain: Float = 0.0
    var masterVolume: Float = 0.45

    private let sampleRate: Float
    private let fadeInCoeff: Float
    private let fadeOutCoeff: Float
    private var currentGain: Float = 0.0

    // Per-channel decorrelated xorshift64* PRNG states
    private var rngL: UInt64 = 0x9E3779B97F4A7C15
    private var rngR: UInt64 = 0xD1B54A32D192ED03
    private var eventRng: UInt64 = 0x94D049BB133111EB

    // Brown noise integrator & low-pass states
    private var brownL: Float = 0.0
    private var brownR: Float = 0.0
    private var brownLpL: Float = 0.0
    private var brownLpR: Float = 0.0

    // Paul Kellet pink noise states (L & R)
    private var pL0: Float = 0, pL1: Float = 0, pL2: Float = 0, pL3: Float = 0, pL4: Float = 0, pL5: Float = 0, pL6: Float = 0
    private var pR0: Float = 0, pR1: Float = 0, pR2: Float = 0, pR3: Float = 0, pR4: Float = 0, pR5: Float = 0, pR6: Float = 0
    private var rainLpL: Float = 0, rainLpR: Float = 0
    private var rainHpL: Float = 0, rainHpR: Float = 0

    // Rain droplet impulse state
    private var dropEnvL: Float = 0.0
    private var dropEnvR: Float = 0.0
    private var dropPhaseL: Float = 0.0
    private var dropPhaseR: Float = 0.0
    private var dropFreqIncL: Float = 0.0
    private var dropFreqIncR: Float = 0.0
    private var dropDecay: Float = 0.996

    // Hearth rumble & crackle states
    private var lfoPhase: Float = 0.0
    private let lfoInc: Float
    private var hearthBrownL: Float = 0.0
    private var hearthBrownR: Float = 0.0
    private var hearthLpL: Float = 0.0
    private var hearthLpR: Float = 0.0
    private var popEnvL: Float = 0.0
    private var popEnvR: Float = 0.0
    private var popHpL: Float = 0.0
    private var popHpR: Float = 0.0
    private var burstRemaining: Int32 = 0
    private var burstCooldown: Int32 = 0

    // Filter coefficients computed once for the output sample rate
    private let brownLpCoeff: Float
    private let rainLpCoeff: Float
    private let rainHpCoeff: Float
    private let hearthLpCoeff: Float
    private let popDecay: Float
    private let rainDropProb: Float
    private let crackleProb: Float

    init(sampleRate: Double) {
        let sr = Float(max(8000.0, sampleRate))
        self.sampleRate = sr

        // Smooth ~0.6s fade-in and ~0.5s fade-out
        self.fadeInCoeff = 1.0 - expf(-1.0 / (sr * 0.20))
        self.fadeOutCoeff = 1.0 - expf(-1.0 / (sr * 0.16))

        self.brownLpCoeff = 1.0 - expf(-2.0 * Float.pi * 240.0 / sr)
        self.rainLpCoeff = 1.0 - expf(-2.0 * Float.pi * 4200.0 / sr)
        self.rainHpCoeff = 1.0 - expf(-2.0 * Float.pi * 340.0 / sr)
        self.hearthLpCoeff = 1.0 - expf(-2.0 * Float.pi * 160.0 / sr)
        self.dropDecay = expf(-1.0 / (sr * 0.018))
        self.popDecay = expf(-1.0 / (sr * 0.0028))
        self.lfoInc = (2.0 * Float.pi * 0.25) / sr

        self.rainDropProb = 3.2 / sr
        self.crackleProb = 1.6 / sr
    }

    @inline(__always)
    private func nextUniform(_ state: inout UInt64) -> Float {
        var x = state
        x ^= x >> 12
        x ^= x << 25
        x ^= x >> 27
        state = x
        let v = x &* 0x2545F4914F6CDD1D
        // Upper 24 bits mapped to [0, 1)
        return Float(v >> 40) * (1.0 / 16777216.0)
    }

    @inline(__always)
    private func nextWhite(_ state: inout UInt64) -> Float {
        nextUniform(&state) * 2.0 - 1.0
    }

    func render(frameCount: Int, bufferList: UnsafeMutableAudioBufferListPointer) {
        let bufferCount = bufferList.count
        guard bufferCount > 0 else { return }

        let target = targetGain * masterVolume
        let mode = modeRaw
        let smoothCoeff = target > currentGain ? fadeInCoeff : fadeOutCoeff

        let isNonInterleaved = (bufferCount > 1)
        let leftPtr = bufferList[0].mData?.assumingMemoryBound(to: Float.self)
        let rightPtr = isNonInterleaved ? bufferList[1].mData?.assumingMemoryBound(to: Float.self) : nil
        let interleavedChannels = isNonInterleaved ? 1 : max(1, Int(bufferList[0].mNumberChannels))

        guard let left = leftPtr else { return }

        for frame in 0..<frameCount {
            currentGain += (target - currentGain) * smoothCoeff
            let g = currentGain

            let outL: Float
            let outR: Float

            if g < 0.00001 && target < 0.00001 {
                outL = 0.0
                outR = 0.0
            } else {
                let wL = nextWhite(&rngL)
                let wR = nextWhite(&rngR)

                switch mode {
                case 0: // Brown noise
                    brownL = (brownL + 0.02 * wL) / 1.02
                    brownR = (brownR + 0.02 * wR) / 1.02
                    brownLpL += brownLpCoeff * (brownL - brownLpL)
                    brownLpR += brownLpCoeff * (brownR - brownLpR)
                    outL = tanhf(brownLpL * 4.2) * 0.62 * g
                    outR = tanhf(brownLpR * 4.2) * 0.62 * g

                case 1: // Soft Rain (Paul Kellet pink noise + warm bandpass + droplet impulses)
                    pL0 = 0.99886 * pL0 + wL * 0.0555179
                    pL1 = 0.99332 * pL1 + wL * 0.0750759
                    pL2 = 0.96900 * pL2 + wL * 0.1538520
                    pL3 = 0.86650 * pL3 + wL * 0.3104856
                    pL4 = 0.55000 * pL4 + wL * 0.5329522
                    pL5 = -0.7616 * pL5 - wL * 0.0168980
                    let pinkL = (pL0 + pL1 + pL2 + pL3 + pL4 + pL5 + pL6 + wL * 0.5362) * 0.055
                    pL6 = wL * 0.115926

                    pR0 = 0.99886 * pR0 + wR * 0.0555179
                    pR1 = 0.99332 * pR1 + wR * 0.0750759
                    pR2 = 0.96900 * pR2 + wR * 0.1538520
                    pR3 = 0.86650 * pR3 + wR * 0.3104856
                    pR4 = 0.55000 * pR4 + wR * 0.5329522
                    pR5 = -0.7616 * pR5 - wR * 0.0168980
                    let pinkR = (pR0 + pR1 + pR2 + pR3 + pR4 + pR5 + pR6 + wR * 0.5362) * 0.055
                    pR6 = wR * 0.115926

                    rainLpL += rainLpCoeff * (pinkL - rainLpL)
                    rainHpL += rainHpCoeff * (rainLpL - rainHpL)
                    let bandL = rainLpL - rainHpL

                    rainLpR += rainLpCoeff * (pinkR - rainLpR)
                    rainHpR += rainHpCoeff * (rainLpR - rainHpR)
                    let bandR = rainLpR - rainHpR

                    // Sparse randomized droplet impulses
                    if nextUniform(&eventRng) < rainDropProb {
                        let pan = nextUniform(&eventRng)
                        let freq = 900.0 + nextUniform(&eventRng) * 2100.0
                        let amp = 0.04 + nextUniform(&eventRng) * 0.07
                        let inc = (2.0 * Float.pi * freq) / sampleRate
                        if pan < 0.5 {
                            dropEnvL = amp * (1.0 - pan * 0.7)
                            dropFreqIncL = inc
                            dropPhaseL = 0.0
                        } else {
                            dropEnvR = amp * (0.65 + (pan - 0.5) * 0.7)
                            dropFreqIncR = inc
                            dropPhaseR = 0.0
                        }
                    }

                    let dropletL = sinf(dropPhaseL) * dropEnvL
                    let dropletR = sinf(dropPhaseR) * dropEnvR
                    dropPhaseL += dropFreqIncL
                    dropPhaseR += dropFreqIncR
                    dropEnvL *= dropDecay
                    dropEnvR *= dropDecay

                    outL = tanhf((bandL * 1.45 + dropletL)) * 0.60 * g
                    outR = tanhf((bandR * 1.45 + dropletR)) * 0.60 * g

                default: // Hearth Crackle (warm breathing rumble + sparse crackle micro-bursts)
                    hearthBrownL = (hearthBrownL + 0.018 * wL) / 1.018
                    hearthBrownR = (hearthBrownR + 0.018 * wR) / 1.018
                    hearthLpL += hearthLpCoeff * (hearthBrownL - hearthLpL)
                    hearthLpR += hearthLpCoeff * (hearthBrownR - hearthLpR)

                    lfoPhase += lfoInc
                    if lfoPhase > 2.0 * Float.pi {
                        lfoPhase -= 2.0 * Float.pi
                    }
                    let breath = 0.78 + 0.22 * sinf(lfoPhase)

                    if burstCooldown > 0 {
                        burstCooldown -= 1
                    } else if burstRemaining > 0 {
                        burstRemaining -= 1
                        burstCooldown = Int32(sampleRate * (0.008 + nextUniform(&eventRng) * 0.032))
                        let amp = 0.14 + nextUniform(&eventRng) * 0.24
                        if nextUniform(&eventRng) < 0.5 {
                            popEnvL = amp
                        } else {
                            popEnvR = amp
                        }
                    } else if nextUniform(&eventRng) < crackleProb {
                        let pan = nextUniform(&eventRng)
                        let amp = 0.18 + nextUniform(&eventRng) * 0.30
                        if pan < 0.5 {
                            popEnvL = amp
                        } else {
                            popEnvR = amp
                        }
                        if nextUniform(&eventRng) < 0.35 {
                            burstRemaining = 1 + Int32(nextUniform(&eventRng) * 2.0)
                            burstCooldown = Int32(sampleRate * 0.012)
                        }
                    }

                    // High-passed crackle snap
                    let rawPopL = wL * popEnvL
                    let rawPopR = wR * popEnvR
                    popHpL += 0.35 * (rawPopL - popHpL)
                    popHpR += 0.35 * (rawPopR - popHpR)
                    let crackleL = rawPopL - popHpL
                    let crackleR = rawPopR - popHpR
                    popEnvL *= popDecay
                    popEnvR *= popDecay

                    outL = tanhf(hearthLpL * 4.4 * breath + crackleL) * 0.60 * g
                    outR = tanhf(hearthLpR * 4.4 * breath + crackleR) * 0.60 * g
                }
            }

            if isNonInterleaved {
                left[frame] = outL
                rightPtr?[frame] = outR
                for ch in 2..<bufferCount {
                    if let extra = bufferList[ch].mData?.assumingMemoryBound(to: Float.self) {
                        extra[frame] = (outL + outR) * 0.5
                    }
                }
            } else {
                let base = frame * interleavedChannels
                left[base] = outL
                if interleavedChannels >= 2 {
                    left[base + 1] = outR
                }
                for ch in 2..<interleavedChannels {
                    left[base + ch] = (outL + outR) * 0.5
                }
            }
        }
    }
}

/// Zero-asset procedural ambient audio engine powered by `AVAudioEngine` + `AVAudioSourceNode`.
@MainActor
public final class SoundscapeEngine: ObservableObject {
    @Published public private(set) var isPlaying: Bool = false

    @Published public var mode: SoundscapeMode {
        didSet {
            settings.soundscapeMode = mode
            dsp?.modeRaw = Self.modeIndex(mode)
        }
    }

    @Published public var volume: Double {
        didSet {
            let clamped = ColorMath.clamp(volume, min: 0.0, max: 1.0)
            if clamped != volume {
                volume = clamped
                return
            }
            settings.soundscapeVolume = clamped
            dsp?.masterVolume = Float(clamped)
        }
    }

    private let settings: EmberSettingsStore
    private var engine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private var dsp: SoundscapeDSP?
    private var stopWorkItem: DispatchWorkItem?
    private var configObserver: NSObjectProtocol?

    public init(settings: EmberSettingsStore) {
        self.settings = settings
        self.mode = settings.soundscapeMode
        self.volume = settings.soundscapeVolume
    }

    deinit {
        stopWorkItem?.cancel()
        if let configObserver {
            NotificationCenter.default.removeObserver(configObserver)
        }
        engine?.stop()
    }

    public func toggle() {
        if isPlaying {
            stop(immediate: false)
        } else {
            start()
        }
    }

    public func start() {
        stopWorkItem?.cancel()
        stopWorkItem = nil

        if engine == nil {
            configureEngine()
        }

        guard let engine, let dsp else {
            isPlaying = false
            return
        }

        dsp.modeRaw = Self.modeIndex(mode)
        dsp.masterVolume = Float(volume)
        dsp.targetGain = 1.0

        if !engine.isRunning {
            do {
                try engine.start()
            } catch {
                dsp.targetGain = 0.0
                isPlaying = false
                return
            }
        }

        isPlaying = true
    }

    public func stop(immediate: Bool = false) {
        stopWorkItem?.cancel()
        stopWorkItem = nil
        isPlaying = false

        guard let dsp else {
            engine?.stop()
            return
        }

        dsp.targetGain = 0.0

        if immediate {
            engine?.stop()
            return
        }

        // Allow smooth fade-out to complete before idling the audio hardware
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.isPlaying else { return }
                self.engine?.stop()
            }
        }
        stopWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: work)
    }

    public func syncFromSettings() {
        mode = settings.soundscapeMode
        volume = settings.soundscapeVolume
    }

    private func configureEngine() {
        let engine = AVAudioEngine()
        let outputFormat = engine.outputNode.outputFormat(forBus: 0)
        guard outputFormat.sampleRate > 0, outputFormat.channelCount > 0 else {
            return
        }

        let channels = min(UInt32(2), outputFormat.channelCount)
        guard let renderFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: outputFormat.sampleRate,
            channels: channels,
            interleaved: false
        ) else {
            return
        }

        let dsp = SoundscapeDSP(sampleRate: renderFormat.sampleRate)
        dsp.modeRaw = Self.modeIndex(mode)
        dsp.masterVolume = Float(volume)
        dsp.targetGain = 0.0

        let sourceNode = AVAudioSourceNode(format: renderFormat) { _, _, frameCount, audioBufferList -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            dsp.render(frameCount: Int(frameCount), bufferList: buffers)
            return noErr
        }

        engine.attach(sourceNode)
        engine.connect(sourceNode, to: engine.mainMixerNode, format: renderFormat)

        self.engine = engine
        self.sourceNode = sourceNode
        self.dsp = dsp

        if let configObserver {
            NotificationCenter.default.removeObserver(configObserver)
        }
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleConfigurationChange()
            }
        }
    }

    private func handleConfigurationChange() {
        let shouldResume = isPlaying
        stopWorkItem?.cancel()
        stopWorkItem = nil
        engine?.stop()
        engine = nil
        sourceNode = nil
        dsp = nil

        if shouldResume {
            start()
        }
    }

    private static func modeIndex(_ mode: SoundscapeMode) -> Int32 {
        switch mode {
        case .brownNoise: return 0
        case .softRain: return 1
        case .hearthCrackle: return 2
        }
    }
}
