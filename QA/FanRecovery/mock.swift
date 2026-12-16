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
