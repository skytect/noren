import NorenCore
import Testing

@MainActor @Suite struct SerialQueueTests {
  @Test func `an item that waits holds the items after it`() async {
    let queue = SerialQueue()
    var done: [String] = []

    queue.enqueue {
      await Task.yield()
      try? await Task.sleep(for: .milliseconds(20))
      done.append("slow")
    }
    queue.enqueue { done.append("quick") }
    await queue.enqueue { done.append("last") }.value

    #expect(done == ["slow", "quick", "last"])
  }
}
