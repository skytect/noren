// The private SkyLight calls noren uses on windows, looked up at run time: the window server's
// corner radii of a window (the border's corners); its sublevel, its place among the windows of its
// level (Layers' Dock payload puts tiled windows at the backstop sublevel; noren may set its own
// windows'); leave to set the cursor over other apps' windows (GapResize); the window server's
// notifications about windows and the frontmost process (WindowEvents); the window a click at a
// point goes to (Drag's tap, off the main thread).
import AppKit

/// The SkyLight calls that read windows.
struct SkyLight {
  private typealias MainConnectionID = @convention(c) () -> Int32
  private typealias QueryWindows =
    @convention(c) (Int32, CFArray, UInt32) -> Unmanaged<
      AnyObject
    >?
  private typealias QueryResultCopyWindows = @convention(c) (AnyObject) -> Unmanaged<AnyObject>?
  private typealias IteratorAdvance = @convention(c) (AnyObject) -> Bool
  private typealias IteratorGetCornerRadii = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
  private typealias GetWindowSubLevel = @convention(c) (Int32, UInt32) -> Int32
  private typealias SetWindowSubLevel = @convention(c) (Int32, UInt32, Int32) -> Int32
  private typealias SetConnectionProperty =
    @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
  /// A notification's handler: its number, its data and the data's length, and the context it
  /// was registered with
  typealias NotifyProc =
    @convention(c) (UInt32, UnsafeMutableRawPointer?, Int, UnsafeMutableRawPointer?) -> Void
  private typealias RegisterNotifyProc =
    @convention(c) (NotifyProc, UInt32, UnsafeMutableRawPointer?) -> Int32
  private typealias RequestNotificationsForWindows =
    @convention(c) (Int32, UnsafePointer<UInt32>?, Int32) -> Int32
  private typealias GetFrontProcess =
    @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>) -> Int32
  private typealias GetConnectionIDForPSN =
    @convention(c) (Int32, UnsafePointer<ProcessSerialNumber>, UnsafeMutablePointer<Int32>) -> Int32
  private typealias ConnectionGetPID = @convention(c) (Int32, UnsafeMutablePointer<pid_t>) -> Int32
  private typealias FindWindowAndOwner =
    @convention(c) (
      Int32, Int32, Int32, Int32, UnsafePointer<CGPoint>, UnsafeMutablePointer<CGPoint>,
      UnsafeMutablePointer<UInt32>, UnsafeMutablePointer<Int32>
    ) -> Int32

  nonisolated private let mainConnection: MainConnectionID
  private let queryWindows: QueryWindows
  private let copyWindows: QueryResultCopyWindows
  private let advance: IteratorAdvance
  private let cornerRadii: IteratorGetCornerRadii
  private let getSubLevel: GetWindowSubLevel
  private let setSubLevel: SetWindowSubLevel
  private let setConnectionProperty: SetConnectionProperty
  private let registerNotifyProc: RegisterNotifyProc
  private let requestNotifications: RequestNotificationsForWindows
  private let getFrontProcess: GetFrontProcess
  private let connectionForProcess: GetConnectionIDForPSN
  private let connectionPID: ConnectionGetPID
  nonisolated private let findWindowAndOwner: FindWindowAndOwner

  /// The calls, or nil when SkyLight or one of them is missing, which is reported.
  static let shared = load()

  private static func load() -> SkyLight? {
    let path = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"
    guard let skyLight = dlopen(path, RTLD_LAZY) else {
      Problems.report("noren cannot load SkyLight: \(String(cString: dlerror()))")
      return nil
    }
    func symbol<T>(_ name: String, as type: T.Type) -> T? {
      guard let address = dlsym(skyLight, name) else {
        Problems.report("SkyLight has no \(name); the border's corners and level may not fit")
        return nil
      }
      return unsafeBitCast(address, to: type)
    }
    guard let mainConnection = symbol("SLSMainConnectionID", as: MainConnectionID.self),
      let queryWindows = symbol("SLSWindowQueryWindows", as: QueryWindows.self),
      let copyWindows = symbol("SLSWindowQueryResultCopyWindows", as: QueryResultCopyWindows.self),
      let advance = symbol("SLSWindowIteratorAdvance", as: IteratorAdvance.self),
      let cornerRadii = symbol("SLSWindowIteratorGetCornerRadii", as: IteratorGetCornerRadii.self),
      let getSubLevel = symbol("SLSGetWindowSubLevel", as: GetWindowSubLevel.self),
      let setSubLevel = symbol("SLSSetWindowSubLevel", as: SetWindowSubLevel.self),
      let setConnectionProperty = symbol(
        "SLSSetConnectionProperty", as: SetConnectionProperty.self),
      let registerNotifyProc = symbol("SLSRegisterNotifyProc", as: RegisterNotifyProc.self),
      let requestNotifications = symbol(
        "SLSRequestNotificationsForWindows", as: RequestNotificationsForWindows.self),
      let getFrontProcess = symbol("_SLPSGetFrontProcess", as: GetFrontProcess.self),
      let connectionForProcess = symbol(
        "SLSGetConnectionIDForPSN", as: GetConnectionIDForPSN.self),
      let connectionPID = symbol("SLSConnectionGetPID", as: ConnectionGetPID.self),
      let findWindowAndOwner = symbol("SLSFindWindowAndOwner", as: FindWindowAndOwner.self)
    else { return nil }
    return SkyLight(
      mainConnection: mainConnection, queryWindows: queryWindows, copyWindows: copyWindows,
      advance: advance, cornerRadii: cornerRadii, getSubLevel: getSubLevel,
      setSubLevel: setSubLevel, setConnectionProperty: setConnectionProperty,
      registerNotifyProc: registerNotifyProc, requestNotifications: requestNotifications,
      getFrontProcess: getFrontProcess, connectionForProcess: connectionForProcess,
      connectionPID: connectionPID, findWindowAndOwner: findWindowAndOwner)
  }

  /// The window server's radius for `window` when it rounds all four corners alike, else 0.
  func radius(of window: CGWindowID) -> CGFloat {
    let windows = [NSNumber(value: window)] as CFArray
    guard let query = queryWindows(mainConnection(), windows, 0)?.takeRetainedValue(),
      let iterator = copyWindows(query)?.takeRetainedValue(), advance(iterator),
      let radii = cornerRadii(iterator)?.takeUnretainedValue() as? [NSNumber]
    else { return 0 }
    // Which corner each of the four is, is not known; only four alike are taken
    guard radii.count == 4, Set(radii).count == 1 else { return 0 }
    return CGFloat(radii[0].doubleValue)
  }

  /// The sublevel the Dock payload puts tiled windows at, under the others of the normal level
  static let below = CGWindowLevelForKey(.backstopMenu)

  /// Whether `window` sits under the other windows of its level, where the Dock payload puts
  /// tiled windows
  func isBelow(_ window: CGWindowID) -> Bool {
    getSubLevel(mainConnection(), window) < 0
  }

  /// Puts `window`, one of noren's own, at `subLevel` among the windows of its level
  func setSubLevel(_ subLevel: Int32, of window: CGWindowID) {
    _ = setSubLevel(mainConnection(), window, subLevel)
  }

  /// Lets noren set the cursor while another app is under the pointer
  func setCursorInBackground() {
    let connection = mainConnection()
    _ = setConnectionProperty(
      connection, connection, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
  }

  /// Calls `proc` for each of the window server's notifications numbered `event`
  func register(_ proc: NotifyProc, for event: UInt32) {
    _ = registerNotifyProc(proc, event, nil)
  }

  /// Asks for the notifications about `windows` (moved, resized, reordered, shown, hidden,
  /// closed), and no longer about any other window
  func requestNotifications(for windows: [CGWindowID]) {
    _ = windows.withUnsafeBufferPointer {
      requestNotifications(mainConnection(), $0.baseAddress, Int32($0.count))
    }
  }

  /// The process the window server has frontmost, the one whose window has the keyboard; nil if
  /// it cannot tell
  func frontProcess() -> pid_t? {
    var process = ProcessSerialNumber()
    var connection: Int32 = 0
    var pid: pid_t = 0
    guard getFrontProcess(&process) == 0,
      connectionForProcess(mainConnection(), &process, &connection) == 0,
      connectionPID(connection, &pid) == 0, pid > 0
    else { return nil }
    return pid
  }

  /// The window a click at `point` (the window server's global coordinates) goes to: the window
  /// server's own hit test, which passes windows that let clicks through. Safe off the main thread.
  nonisolated func window(at point: CGPoint) -> CGWindowID? {
    var location = point
    var inWindow = CGPoint.zero
    var window: UInt32 = 0
    var connection: Int32 = 0
    guard
      findWindowAndOwner(mainConnection(), 0, 1, 0, &location, &inWindow, &window, &connection)
        == 0, window != 0
    else { return nil }
    return window
  }
}
