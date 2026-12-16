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
proxy.setFans(3300, right: 3700) { err in
  if let err {
    print("failed", err)
    exit(3)
  }
  print("ack")
  fflush(stdout)
  if CommandLine.arguments.last == "normal" {
    proxy.releaseFans { e in
      print("release", e as Any)
      exit(e == nil ? 0 : 2)
    }
  }
}
dispatchMain()
