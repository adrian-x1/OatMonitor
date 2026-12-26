import FanCore
import Foundation

let link = NSXPCConnection(machServiceName: FanService.id)
link.remoteObjectInterface = NSXPCInterface(with: FanControlIPC.self)
link.setCodeSigningRequirement(FanService.requirement(hash: CommandLine.arguments[1])!)
link.resume()
let proxy =
  link.remoteObjectProxyWithErrorHandler { err in
    print("refused", err)
    exit(7)
  } as! FanControlIPC
if CommandLine.arguments.last == "mode" {
  proxy.setPowerMode(1) { error in exit(error == nil ? 0 : 2) }
  dispatchMain()
}
proxy.setFans(3300, right: 3700) { err in
  if let err {
    print("failed", err)
    exit(3)
  }
  print("ack")
  fflush(stdout)
  if CommandLine.arguments.last == "normal" {
    // Let the worker check the hot probes before switching to maximum.
    DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) {
      proxy.setFans(7826, right: 7826) { error in
        if let error { print("maximum failed", error); exit(3) }
        proxy.releaseFans { e in
          print("release", e as Any)
          exit(e == nil ? 0 : 2)
        }
      }
    }
  }
}
dispatchMain()
