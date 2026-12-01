/// How one step of a command ran, for the command log: the step as planned,
/// how the performer carried it out ("AXPress, then click"), how long it took,
/// and the error it ended the command with, if any.
struct StepRecord: Sendable, Equatable, Encodable {
  let step: String
  let how: String?
  let milliseconds: Int
  let error: String?
}
