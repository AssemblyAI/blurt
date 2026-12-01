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
  public enum MeetingMicProbe {
    /// The bundle ids of every process with live microphone input, and those
    /// of them that some process is also playing audio under. Only that much
    /// of the output side is read because only that much is asked:
    /// `MeetingAutoRecord.meeting(in:playing:)` reads `playing` solely where it
    /// meets `mic`. So the probe asks every process about input first, and with
    /// nobody on the mic — nearly every probe — reads no output state and no
    /// bundle id at all. Matched by bundle id, not process: a browser can hold
    /// the mic in one process and play in another.
    public static func bundleIDsUsingAudio() -> (mic: Set<String>, playing: Set<String>) {
      let processes = systemProcessObjects()
      let inputs = processes.filter { isRunning(kAudioProcessPropertyIsRunningInput, $0) }
      let mic = Set(inputs.compactMap(bundleID(of:)))
      guard !mic.isEmpty else {
        return (mic, [])
      }
      let outputs = processes.filter { isRunning(kAudioProcessPropertyIsRunningOutput, $0) }
      let playing = Set(outputs.compactMap(bundleID(of:))).intersection(mic)
      return (mic, playing)
    }

    /// The meeting on, if any: a conferencing app holds the mic, or a browser
    /// holds it while playing audio.
    public static func meetingInProgress() -> MeetingAutoRecord.Meeting? {
      let audio = bundleIDsUsingAudio()
      return MeetingAutoRecord.meeting(in: audio.mic, playing: audio.playing)
    }

    /// Every process object, or none if the list can't be read.
    private static func systemProcessObjects() -> [AudioObjectID] {
      var address = AudioRoute.globalAddress(kAudioHardwarePropertyProcessObjectList)
      let system = AudioRoute.systemObject
      var dataSize: UInt32 = 0
      guard unsafe AudioObjectGetPropertyDataSize(system, &address, 0, nil, &dataSize) == noErr, dataSize > 0 else {
        return []
      }
      var objects = [AudioObjectID](repeating: 0, count: Int(dataSize) / MemoryLayout<AudioObjectID>.size)
      guard unsafe AudioObjectGetPropertyData(system, &address, 0, nil, &dataSize, &objects) == noErr else {
        return []
      }
      return objects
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
