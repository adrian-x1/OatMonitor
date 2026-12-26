import FanCore
import Foundation

func trace(_ s: String) {
  print(s)
  fflush(stdout)
}

final class FanHardware: FanDevice {
  var ownsFans = false
  let arm: (() throws -> Void)?
  init(willTakeControl: (() throws -> Void)? = nil) throws { arm = willTakeControl }
  func read() throws -> [FanReading] {
    [3300, 3700].map { FanReading(rpm: $0, minimum: 2317, maximum: 7826, mode: ownsFans ? 1 : 0) }
  }
  func apply(left: Int, right: Int) throws {
    if !ownsFans { try arm?() }
    ownsFans = true
    trace("apply \(left) \(right)")
  }
  func restore() throws {
    if ownsFans { trace("returned") }
    ownsFans = false
  }
  func recoverAfterCrash() throws { trace("recovered") }
}

// Shadow the imported reader so the real worker must accept and maintain
// a manual session above the old 95°C cutoff, without heating the Mac.
final class TemperatureReader {
  let hasAllProbes = true
  let hottest: Double? = 102
  func read() -> Temperatures { Temperatures(cpu: 98, gpu: 85) }
}

// Never run pmset in this harness.
enum PowerModeCommand {
  static func set(_ mode: Int32) -> String? {
    guard mode == 1 else { return "unexpected mode" }
    trace("mode")
    return nil
  }
}
