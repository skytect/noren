// Sends one command to the spike payload (dock) or the spike app (app) and prints the reply.
// Usage: spikectl dock|app COMMAND...
import Foundation

let args = CommandLine.arguments
let name = args[1] == "dock" ? "local.noren.spike" : "local.noren.spikeapp"
guard let port = CFMessagePortCreateRemote(nil, name as CFString) else {
  print("no port \(name)")
  exit(1)
}
let line = args.dropFirst(2).joined(separator: " ")
var reply: Unmanaged<CFData>?
let status = CFMessagePortSendRequest(
  port, 0, line.data(using: .utf8)! as CFData, 5, 10, CFRunLoopMode.defaultMode.rawValue, &reply)
guard status == kCFMessagePortSuccess, let data = reply?.takeRetainedValue() else {
  print("send failed \(status)")
  exit(1)
}
print(String(data: data as Data, encoding: .utf8)!)
