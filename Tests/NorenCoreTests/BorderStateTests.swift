import NorenCore
import Testing

@Suite struct BorderStateTests {
  @Test func `empty workspace hides and clears any pending glide`() {
    var state = BorderState()
    _ = state.focusedWorkspaceChanged(workspace: "2", glides: true, settle: 0.3, now: 1.0)

    let action = state.evaluate(
      hasTarget: false, onScreen: false, moved: false, byPointer: false, glides: true, settle: 0.3,
      now: 1.05)

    #expect(action == .hide)
    #expect(!state.isAway)
  }

  @Test func `cross-monitor switch cancels leave regardless of event order`() {
    // Order A: workspace then monitor
    var a = BorderState()
    let aLeft = a.focusedWorkspaceChanged(workspace: "8", glides: true, settle: 0.3, now: 1.0)
    let aCancelled = a.focusedMonitorChanged(workspace: "8", now: 1.01)
    let aAction = a.evaluate(
      hasTarget: true, onScreen: true, moved: false, byPointer: false, glides: true, settle: 0.3,
      now: 1.02)
    #expect(aLeft)
    #expect(aCancelled)
    #expect(aAction == .show(cancelLeave: true))

    // Order B: monitor then workspace, even if a prior same-monitor glide was still away
    var b = BorderState()
    _ = b.focusedWorkspaceChanged(workspace: "2", glides: true, settle: 0.3, now: 1.0)
    let bMon = b.focusedMonitorChanged(workspace: "8", now: 1.05)
    let bWs = b.focusedWorkspaceChanged(workspace: "8", glides: true, settle: 0.3, now: 1.06)
    let bAction = b.evaluate(
      hasTarget: true, onScreen: true, moved: false, byPointer: false, glides: true, settle: 0.3,
      now: 1.07)
    #expect(!bMon)
    #expect(!bWs)
    #expect(bAction == .show(cancelLeave: true))
  }

  @Test func `stale workspace switch does not spoof a later cross-monitor switch`() {
    var state = BorderState()
    _ = state.focusedWorkspaceChanged(workspace: "2", glides: true, settle: 0.3, now: 1.0)
    // 2 seconds later, switching back to monitor with workspace 2
    let mon = state.focusedMonitorChanged(workspace: "2", now: 3.0)
    let ws = state.focusedWorkspaceChanged(workspace: "2", glides: true, settle: 0.3, now: 3.01)
    let action = state.evaluate(
      hasTarget: true, onScreen: true, moved: false, byPointer: false, glides: true, settle: 0.3,
      now: 3.02)
    #expect(!mon)
    #expect(!ws)
    #expect(action == .show(cancelLeave: true))
  }

  @Test func `corner-parked window retries up to cap then stops`() {
    var state = BorderState()
    for _ in 0..<BorderState.maxCornerRetries {
      let action = state.evaluate(
        hasTarget: true, onScreen: false, moved: false, byPointer: false, glides: true, settle: 0.3,
        now: 1.0)
      #expect(action == .waitForWindow(retryAfter: BorderState.cornerRetryDelay))
    }
    let capped = state.evaluate(
      hasTarget: true, onScreen: false, moved: false, byPointer: false, glides: true, settle: 0.3,
      now: 2.5)
    #expect(capped == .waitForWindow(retryAfter: nil))
  }

  @Test func `same-monitor workspace pan waits until settle then shows`() {
    var state = BorderState()
    let left = state.focusedWorkspaceChanged(workspace: "2", glides: true, settle: 0.3, now: 1.0)
    #expect(left)

    let waiting = state.evaluate(
      hasTarget: true, onScreen: true, moved: false, byPointer: false, glides: true, settle: 0.3,
      now: 1.1)
    if case .waitForGlide(let delay) = waiting {
      #expect(abs(delay - 0.2) < 1e-9)
    } else {
      Issue.record("expected waitForGlide, got \(waiting)")
    }

    let ready = state.evaluate(
      hasTarget: true, onScreen: true, moved: false, byPointer: false, glides: true, settle: 0.3,
      now: 1.31)
    #expect(ready == .show(cancelLeave: false))
  }

  @Test func `mid-pan frame adjustment does not extend workspace glide wait`() {
    var state = BorderState()
    _ = state.focusedWorkspaceChanged(workspace: "2", glides: true, settle: 0.12, now: 1.0)

    // Window finishes its size step right after position while already away for the workspace pan
    let waiting = state.evaluate(
      hasTarget: true, onScreen: true, moved: true, byPointer: false, glides: true, settle: 0.12,
      now: 1.08)
    if case .waitForGlide(let delay) = waiting {
      #expect(abs(delay - 0.04) < 1e-9)
    } else {
      Issue.record("expected waitForGlide(0.04), got \(waiting)")
    }
  }
}
