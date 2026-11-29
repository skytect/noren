// The `noren` command's requests (Request) as the World's commands, where the World does what a
// part used to: special, pin, overview and stepping workspaces. Hints stay a part's own.

extension Command {
  /// The command `request` asks of `model`; nil for a request a part answers itself.
  public init?(_ request: Request, in model: Model) {
    switch request {
    case .toggleSpecial: self = .toggleSpecial
    case .sendToSpecial: self = .moveToSpecial(nil)
    case .togglePin: self = .toggleSticky(nil)
    case .toggleOverview: self = .toggleOverview
    case .toggleHints: return nil
    case .close: self = .closeWindow(nil)
    case .expectWindow(let app): self = .expectWindow(app: app)
    case .stepWorkspace(let forward, let carrying):
      // Workspaces stack top to bottom: forward is the one below; the empty one at the bottom is
      // as far as a step goes, and the top as far back
      guard model.layout.displays.indices.contains(model.layout.focusedDisplay) else { return nil }
      let display = model.layout.displays[model.layout.focusedDisplay]
      let index = display.activeWorkspace + (forward ? 1 : -1)
      guard display.workspaces.indices.contains(index) else { return nil }
      self = .layout(carrying ? .moveToWorkspace(index) : .focusWorkspace(index))
    }
  }
}
