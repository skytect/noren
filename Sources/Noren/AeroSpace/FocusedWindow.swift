import NorenCore

extension AeroSpaceClient {
  /// AeroSpace's focused window, nil when no window is focused.
  nonisolated func focusedWindow() async throws -> ListedWindow? {
    do {
      return try await run(
        ["list-windows", "--focused", "--json", "--format", ListedWindow.format],
        as: [ListedWindow].self
      ).first
    } catch AeroSpaceError.noWindowFocused {
      return nil
    }
  }
}
