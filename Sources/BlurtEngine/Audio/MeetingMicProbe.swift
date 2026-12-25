#if os(macOS)
  import CoreAudio
  import Foundation

  /// Which apps are using a microphone (and which are playing audio) right
  /// now, read from Core Audio's process objects
  /// (`kAudioHardwarePropertyProcessObjectList`, then each one's
  /// `kAudioProcessPropertyIsRunningInput`/`…Output` and bundle id). HAL reads
  /// only — the policy that turns the answer into
  /// start and stop is `MeetingAutoRecord`, which is tested; this needs real
  /// hardware, and is excluded from the coverage gate with the other HAL files.
  public enum MeetingMicProbe: Sendable {
    private enum ProcessList {
      case loaded([AudioObjectID])
      case failed
    }

    /// The bundle ids of every process with live microphone input, and those
    /// of them that some process is also playing audio under, or `nil` when
    /// Core Audio refuses the process list so callers don't mistake a transient
    /// HAL error for every app releasing the microphone. Only that much of the
    /// output side is read because only that much is asked:
    /// `MeetingAutoRecord.meeting(in:playing:)` reads `playing` solely where it
    /// meets `mic`. So the probe asks every process about input first, and with
    /// nobody on the mic — nearly every probe — reads no output state and no
    /// bundle id at all. Matched by bundle id, not process: a browser can hold
    /// the mic in one process and play in another.
    public static func probeAudio() -> (mic: Set<String>, playing: Set<String>)? {
      guard case .loaded(let processes) = systemProcessObjects() else {
        return nil
      }
      let inputs = processes.filter { isRunning(kAudioProcessPropertyIsRunningInput, $0) }
      let mic = Set(inputs.compactMap(bundleID(of:)))
      guard !mic.isEmpty else {
        return (mic, [])
      }
      let outputs = processes.filter { isRunning(kAudioProcessPropertyIsRunningOutput, $0) }
      let playing = Set(outputs.compactMap(bundleID(of:))).intersection(mic)
      return (mic, playing)
    }

    /// Include the microphone state even when a browser isn't playing audio.
    public static func observation() -> MeetingAutoRecord.Observation {
      guard let audio = probeAudio() else {
        return .failed
      }
      return .init(mic: audio.mic, playing: audio.playing)
    }

    /// Every process object, retrying when the process list resizes between
    /// size and data reads (`kAudioHardwareBadPropertySizeError`), or `.failed`
    /// on persistent error.
    private static func systemProcessObjects() -> ProcessList {
      var address = AudioRoute.globalAddress(kAudioHardwarePropertyProcessObjectList)
      let system = AudioRoute.systemObject
      for _ in 0..<3 {
        var dataSize: UInt32 = 0
        guard unsafe AudioObjectGetPropertyDataSize(system, &address, 0, nil, &dataSize) == noErr else {
          return .failed
        }
        guard dataSize > 0 else {
          return .loaded([])
        }
        var objects = [AudioObjectID](repeating: 0, count: Int(dataSize) / MemoryLayout<AudioObjectID>.size)
        let status = unsafe AudioObjectGetPropertyData(system, &address, 0, nil, &dataSize, &objects)
        if status == noErr {
          let count = Int(dataSize) / MemoryLayout<AudioObjectID>.size
          return .loaded(Array(objects.prefix(count)))
        }
        if status != OSStatus(kAudioHardwareBadPropertySizeError) {
          return .failed
        }
      }
      return .failed
    }

    private static func isRunning(_ selector: AudioObjectPropertySelector, _ process: AudioObjectID) -> Bool {
      var running: UInt32 = 0
      return AudioRoute.read(selector, of: process, into: &running) == noErr && running != 0
    }

    private static func bundleID(of process: AudioObjectID) -> String? {
      var bundleID: Unmanaged<CFString>?
      let status = unsafe AudioRoute.read(kAudioProcessPropertyBundleID, of: process, into: &bundleID)
      guard status == noErr, let string = unsafe bundleID?.takeRetainedValue() as String?, !string.isEmpty else {
        return nil
      }
      return string
    }
  }
#endif
