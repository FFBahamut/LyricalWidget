import Foundation
import CoreAudio
import AudioToolbox

/// macOS CoreAudio Process Tap audio sampler that computes low-frequency bass energy,
/// kick beat impulses, and upper-band snare/clap impulses.
final class AudioBeatService: @unchecked Sendable {
    private let stateLock = NSLock()
    private let audioQueue = DispatchQueue(label: "com.9headache.LyricalWidget.AudioTap", qos: .userInteractive)

    private var isRunning = false
    private var isDisposed = false

    private var tapID: AudioObjectID = kAudioObjectUnknown
    private var aggregateDeviceID: AudioObjectID = kAudioObjectUnknown
    private var ioProcID: AudioDeviceIOProcID?

    private var filteredSample: Float = 0.0
    private var lowPassAlpha: Float = 0.018
    private var bassSumSquares: Double = 0.0

    private var snareLowPass: Float = 0.0
    private var snareAlpha: Float = 0.18
    private var snareSumSquares: Double = 0.0

    private var sampleCount: Int = 0
    private var samplesPerWindow: Int = 1470

    private var _bassEnergy: Double = 0.0
    private var _beatImpulse: Double = 0.0
    private var _baselineBass: Double = 0.0

    private var _baselineSnare: Double = 0.0
    private var _snareImpulse: Double = 0.0

    var bassEnergy: Double {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _bassEnergy
    }

    var beatImpulse: Double {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _beatImpulse
    }

    var snareImpulse: Double {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _snareImpulse
    }

    var onBassEnergyChanged: ((Double) -> Void)?
    var onBeatUpdated: ((Double, Double) -> Void)?

    deinit {
        dispose()
    }

    func updateState(isPlaying: Bool, isGamingMode: Bool, isAudioReactiveEnabled: Bool) {
        let shouldRun = isPlaying && !isGamingMode && isAudioReactiveEnabled
        if shouldRun {
            start()
        } else {
            stop()
        }
    }

    func start() {
        stateLock.lock()
        if isRunning || isDisposed {
            stateLock.unlock()
            return
        }
        isRunning = true
        stateLock.unlock()

        audioQueue.async { [weak self] in
            self?.setupTapOnAudioQueue()
        }
    }

    func stop() {
        stateLock.lock()
        let wasRunning = isRunning
        isRunning = false
        _bassEnergy = 0.0
        _beatImpulse = 0.0
        _baselineBass = 0.0
        _baselineSnare = 0.0
        _snareImpulse = 0.0
        stateLock.unlock()

        if wasRunning {
            audioQueue.async { [weak self] in
                self?.cleanupTapOnAudioQueue()
            }
        }
        onBassEnergyChanged?(0.0)
        onBeatUpdated?(0.0, 0.0)
    }

    func dispose() {
        stateLock.lock()
        if isDisposed {
            stateLock.unlock()
            return
        }
        isDisposed = true
        isRunning = false
        stateLock.unlock()

        audioQueue.sync {
            cleanupTapOnAudioQueue()
        }
    }

    private func setupTapOnAudioQueue() {
        stateLock.lock()
        let active = isRunning && !isDisposed
        stateLock.unlock()
        guard active else { return }

        if #available(macOS 14.2, *) {
            let desc = CATapDescription()
            desc.name = "LyricalWidgetBassTap"
            let tapUUID = UUID()
            desc.uuid = tapUUID
            desc.processes = []
            desc.isExclusive = true
            desc.isMixdown = true
            desc.isMono = true
            desc.isPrivate = true
            desc.muteBehavior = .unmuted

            var newTapID: AudioObjectID = kAudioObjectUnknown
            let tapStatus = AudioHardwareCreateProcessTap(desc, &newTapID)
            guard tapStatus == noErr, newTapID != kAudioObjectUnknown else {
                markStopped()
                return
            }

            var asbd = AudioStreamBasicDescription()
            var asbdSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            var fmtAddr = AudioObjectPropertyAddress(
                mSelector: kAudioTapPropertyFormat,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let fmtStatus = AudioObjectGetPropertyData(newTapID, &fmtAddr, 0, nil, &asbdSize, &asbd)
            let sampleRate = (fmtStatus == noErr && asbd.mSampleRate > 0) ? asbd.mSampleRate : 48000.0

            let rc = 1.0 / (2.0 * Double.pi * 140.0)
            let dt = 1.0 / sampleRate
            lowPassAlpha = Float(dt / (rc + dt))
            let snareRc = 1.0 / (2.0 * Double.pi * 1500.0)
            snareAlpha = Float(dt / (snareRc + dt))
            samplesPerWindow = max(500, Int(sampleRate / 30.0))

            let aggDesc: [String: Any] = [
                kAudioAggregateDeviceUIDKey: "com.9headache.LyricalWidget.TapAggregate.\(tapUUID.uuidString)",
                kAudioAggregateDeviceNameKey: "LyricalWidget Audio Tap",
                kAudioAggregateDeviceIsPrivateKey: 1,
                kAudioAggregateDeviceTapAutoStartKey: 1,
                kAudioAggregateDeviceTapListKey: [
                    [kAudioSubTapUIDKey: tapUUID.uuidString]
                ]
            ]

            var newAggID: AudioObjectID = kAudioObjectUnknown
            let aggStatus = AudioHardwareCreateAggregateDevice(aggDesc as CFDictionary, &newAggID)
            guard aggStatus == noErr, newAggID != kAudioObjectUnknown else {
                AudioHardwareDestroyProcessTap(newTapID)
                markStopped()
                return
            }

            var newProcID: AudioDeviceIOProcID?
            let ioStatus = AudioDeviceCreateIOProcIDWithBlock(&newProcID, newAggID, audioQueue) { [weak self] _, inInputData, _, _, _ in
                self?.processInputBufferList(inInputData)
            }

            guard ioStatus == noErr, let procID = newProcID else {
                AudioHardwareDestroyAggregateDevice(newAggID)
                AudioHardwareDestroyProcessTap(newTapID)
                markStopped()
                return
            }

            let startStatus = AudioDeviceStart(newAggID, procID)
            guard startStatus == noErr else {
                AudioDeviceDestroyIOProcID(newAggID, procID)
                AudioHardwareDestroyAggregateDevice(newAggID)
                AudioHardwareDestroyProcessTap(newTapID)
                markStopped()
                return
            }

            tapID = newTapID
            aggregateDeviceID = newAggID
            ioProcID = procID
        } else {
            markStopped()
        }
    }

    private func markStopped() {
        stateLock.lock()
        isRunning = false
        stateLock.unlock()
    }

    private func cleanupTapOnAudioQueue() {
        if aggregateDeviceID != kAudioObjectUnknown {
            if let procID = ioProcID {
                AudioDeviceStop(aggregateDeviceID, procID)
                AudioDeviceDestroyIOProcID(aggregateDeviceID, procID)
                ioProcID = nil
            }
            AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
            aggregateDeviceID = kAudioObjectUnknown
        }

        if tapID != kAudioObjectUnknown {
            if #available(macOS 14.2, *) {
                AudioHardwareDestroyProcessTap(tapID)
            }
            tapID = kAudioObjectUnknown
        }

        filteredSample = 0.0
        bassSumSquares = 0.0
        snareLowPass = 0.0
        snareSumSquares = 0.0
        sampleCount = 0
    }

    private func processInputBufferList(_ inputBufferList: UnsafePointer<AudioBufferList>) {
        let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputBufferList))
        guard let firstBuffer = abl.first, let dataPtr = firstBuffer.mData, firstBuffer.mDataByteSize > 0 else { return }

        let channels = max(1, Int(firstBuffer.mNumberChannels))
        let floatCount = Int(firstBuffer.mDataByteSize) / MemoryLayout<Float>.size
        let frameCount = floatCount / channels
        guard frameCount > 0 else { return }

        let samples = dataPtr.assumingMemoryBound(to: Float.self)
        let alpha = lowPassAlpha
        let sAlpha = snareAlpha
        var filtered = filteredSample
        var sum = bassSumSquares
        var snareLow = snareLowPass
        var snareSum = snareSumSquares
        var count = sampleCount
        let window = samplesPerWindow

        for i in 0..<frameCount {
            let monoSample = samples[i * channels]
            filtered += alpha * (monoSample - filtered)
            sum += Double(filtered * filtered)

            snareLow += sAlpha * (monoSample - snareLow)
            let upper = monoSample - snareLow
            snareSum += Double(upper * upper)
            count += 1

            if count >= window {
                let rms = sqrt(sum / Double(count))
                let rawTarget = min(1.0, max(0.0, rms * 7.5))
                let snareLevel = min(1.0, max(0.0, sqrt(snareSum / Double(count)) * 7.5))

                var currentBass = 0.0
                var currentImpulse = 0.0

                stateLock.lock()
                let prev = _bassEnergy
                if rawTarget > prev {
                    currentBass = prev + (rawTarget - prev) * 0.45
                } else {
                    currentBass = prev + (rawTarget - prev) * 0.12
                }
                _bassEnergy = currentBass

                if _baselineBass <= 0.0 {
                    _baselineBass = rawTarget
                } else {
                    _baselineBass = (_baselineBass * 0.88) + (rawTarget * 0.12)
                }

                let diff = rawTarget - (_baselineBass * 1.25)
                var instantHit = 0.0
                if diff > 0.05 {
                    instantHit = min(1.0, max(0.0, diff * 3.5))
                }

                if instantHit > _beatImpulse {
                    currentImpulse = instantHit
                } else {
                    currentImpulse = max(0.0, _beatImpulse * 0.78)
                }
                _beatImpulse = currentImpulse

                _baselineSnare = _baselineSnare <= 0.0 ? snareLevel : (_baselineSnare * 0.88) + (snareLevel * 0.12)
                let snareDiff = snareLevel - (_baselineSnare * 1.35)
                let snareHit = snareDiff > 0.04 ? min(1.0, max(0.0, snareDiff * 4.0)) : 0.0
                _snareImpulse = snareHit > _snareImpulse ? snareHit : _snareImpulse * 0.70
                stateLock.unlock()

                onBassEnergyChanged?(currentBass)
                onBeatUpdated?(currentBass, currentImpulse)

                sum = 0.0
                snareSum = 0.0
                count = 0
            }
        }

        filteredSample = filtered
        bassSumSquares = sum
        snareLowPass = snareLow
        snareSumSquares = snareSum
        sampleCount = count
    }
}
