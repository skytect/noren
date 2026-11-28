// Workspaces noren keeps windows on out of sight: no bar chip or swipe goes to them, and no app
// counts one as its home.

public enum HiddenWorkspaces {
  public static let names: Set<String> = [SpecialWorkspace.name, Swallowing.workspace]
}
