import os

// Which input a press opens, split from `MicCapture.swift` for the lint
// file-length budget: hardware-adjacent glue like the actor itself (it reads the
// device list), with the decision in the pure, covered `MicDeviceSelection`.
extension MicCapture {
  /// What a press needs to know about its input, and nothing more: the UID the
  /// session must pin to (nil for the system default — no pin, or the
  /// missing-device fallback), and the transport the two transport-keyed
  /// policies read (`MicLiveness.timeout`, `AudioTransport.tailLinger`).
  ///
  /// It used to carry the resolved device's `AudioDeviceID` as well, purely so a
  /// warm recorder could be checked for still being bound to it. With no warm
  /// recorder to validate, nothing asks which device this is — only how to open
  /// it and how its link behaves.
  struct ResolvedInput {
    let pinnedUID: String?
    let transportType: UInt32?
  }

  /// One trip through the selection policy: check whether the pinned UID still
  /// names a connected device, let `MicDeviceSelection.effective` — the pure,
  /// unit-tested rule — pick the fallback, and read the transport of whichever
  /// input won. Hardware-adjacent glue in a coverage-excluded file; the decision
  /// itself stays testable.
  static func resolveInput(selection: MicDeviceSelection) -> ResolvedInput {
    // One device lookup, answering both questions: the transport is nil exactly
    // when no connected device carries the pin (see
    // `AudioInputDevices.transportType(forUID:)`), so presence is `!= nil` and
    // the value is reused below instead of read a second time.
    let pinnedTransport = selection.pinnedUID.flatMap(AudioInputDevices.transportType(forUID:))
    switch selection.effective(pinnedDevicePresent: pinnedTransport != nil) {
    case .pinned(let uid):
      return ResolvedInput(pinnedUID: uid, transportType: pinnedTransport)

    case .systemDefault:
      if case .pinned = selection {
        // Graceful degradation, not an error: the pin stays stored, and this
        // capture records what an un-pinned one would.
        logger.info("pinned microphone not connected — recording the system default input")
      }
      return ResolvedInput(
        pinnedUID: nil, transportType: AudioInputDevices.systemDefaultTransportType()
      )
    }
  }
}
