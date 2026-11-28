import NorenCore
import Testing

@Suite struct DuplicateAppsTests {
  let store = RunningCopy(bundleId: "com.example.shot", path: "/nix/store/x-shot/Shot.app")
  let updated = RunningCopy(bundleId: "com.example.shot", path: "/Applications/Shot.app")

  @Test func `an app launched from a second place has the first as another copy`() {
    #expect(DuplicateApps.others(of: updated, among: [store, updated]) == [store.path])
  }

  @Test func `two windows of one copy are no duplicate`() {
    #expect(DuplicateApps.others(of: store, among: [store, store]).isEmpty)
  }

  @Test func `other apps are no copies`() {
    let other = RunningCopy(bundleId: "com.example.other", path: "/Applications/Other.app")

    #expect(DuplicateApps.others(of: store, among: [store, other]).isEmpty)
  }
}
