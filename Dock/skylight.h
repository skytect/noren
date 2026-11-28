// The window server calls the Dock payload makes, looked up once as the payload starts. SkyLight is
// private, so a macOS update may drop or rename any of them: each one missing is logged once, by
// name, with the parts of the payload it turns off, and only those parts stay off.
#ifndef NOREN_DOCK_SKYLIGHT_H
#define NOREN_DOCK_SKYLIGHT_H

#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

// The parts of the payload, each on only when every call it makes is there
typedef NS_OPTIONS(uint32_t, NORPart) {
  // Shadows off, new windows held until placed, the drag's moves, tiled windows sunk (payload.m)
  NORPartWindows = 1 << 0,
  // Windows the Dock draws: motion (glide.m), dimming (shade.m) and the engine's covers
  NORPartDrawn = 1 << 1,
  // The engine's frames, one transaction each, and its window server facts (engine.m)
  NORPartEngine = 1 << 2,
};

typedef void (*NORNotifyProc)(uint32_t event, void *data, size_t length, void *context);
typedef void (*NORConnectionNotifyProc)(uint32_t event, void *data, size_t length, void *context,
                                        int connection);

// Each call: its name, return type, parameters, and the parts that need it
#define NOR_SKYLIGHT_CALLS(X)                                                                      \
  X(SLSMainConnectionID, int, (void), NORPartWindows)                                              \
  X(SLSNewConnection, CGError, (int, int *), NORPartEngine)                                        \
  X(SLSRegisterNotifyProc, CGError, (NORNotifyProc, uint32_t, void *), NORPartWindows)             \
  X(SLSRegisterConnectionNotifyProc, CGError, (int, NORConnectionNotifyProc, uint32_t, void *),    \
    NORPartEngine)                                                                                 \
  X(SLSRequestNotificationsForWindows, CGError, (int, uint32_t *, int), NORPartEngine)             \
  X(SLSGetWindowOwner, CGError, (int, uint32_t, int *), NORPartWindows)                            \
  X(SLSSetWindowTags, CGError, (int, uint32_t, uint64_t *, int),                                   \
    NORPartWindows | NORPartDrawn | NORPartEngine)                                                 \
  X(SLSClearWindowTags, CGError, (int, uint32_t, uint64_t *, int), NORPartEngine)                  \
  X(SLSWindowQueryWindows, CFTypeRef, (int, CFArrayRef, uint32_t), NORPartWindows)                 \
  X(SLSWindowQueryResultCopyWindows, CFTypeRef, (CFTypeRef), NORPartWindows)                       \
  X(SLSWindowIteratorAdvance, bool, (CFTypeRef), NORPartWindows)                                   \
  X(SLSWindowIteratorGetLevel, int, (CFTypeRef), NORPartWindows)                                   \
  X(SLSWindowIteratorGetTags, uint64_t, (CFTypeRef), NORPartWindows)                               \
  X(SLSWindowIteratorGetParentID, uint32_t, (CFTypeRef), NORPartWindows)                           \
  X(SLSWindowIteratorGetWindowID, uint32_t, (CFTypeRef), NORPartWindows)                           \
  X(SLSTransactionCreate, CFTypeRef, (int), NORPartWindows | NORPartDrawn | NORPartEngine)         \
  X(SLSTransactionCommit, CGError, (CFTypeRef, int),                                               \
    NORPartWindows | NORPartDrawn | NORPartEngine)                                                 \
  X(SLSTransactionSetWindowSystemAlpha, CGError, (CFTypeRef, uint32_t, float),                     \
    NORPartWindows | NORPartDrawn | NORPartEngine)                                                 \
  X(SLSTransactionMoveWindowWithGroup, CGError, (CFTypeRef, uint32_t, CGPoint), NORPartEngine)     \
  X(SLSTransactionSetWindowTransform, CGError, (CFTypeRef, uint32_t, int, int, CGAffineTransform), \
    NORPartDrawn | NORPartEngine)                                                                  \
  X(SLSTransactionOrderWindowGroup, CGError, (CFTypeRef, uint32_t, int, uint32_t),                 \
    NORPartDrawn | NORPartEngine)                                                                  \
  X(SLSMoveWindowWithGroup, CGError, (int, uint32_t, CGPoint *), NORPartWindows)                   \
  X(SLSReassociateWindowsSpacesByGeometry, void, (int, CFArrayRef),                                \
    NORPartWindows | NORPartEngine)                                                                \
  X(SLSSetWindowSubLevel, CGError, (int, uint32_t, int), NORPartWindows | NORPartDrawn)            \
  X(SLSCopyAssociatedWindows, CFArrayRef, (int, uint32_t), NORPartWindows)                         \
  X(SLSGetWindowBounds, CGError, (int, uint32_t, CGRect *), NORPartDrawn | NORPartEngine)          \
  X(SLSGetWindowLevel, CGError, (int, uint32_t, int *), NORPartDrawn)                              \
  X(SLSGetWindowSubLevel, int, (int, uint32_t), NORPartDrawn)                                      \
  X(SLSHWCaptureWindowList, CFArrayRef, (int, uint32_t *, int, uint32_t), NORPartDrawn)            \
  X(CGSNewRegionWithRect, CGError, (const CGRect *, CFTypeRef *), NORPartDrawn)                    \
  X(CGRegionCreateEmptyRegion, CFTypeRef, (void), NORPartDrawn)                                    \
  X(SLSNewWindowWithOpaqueShapeAndContext, CGError,                                                \
    (int, int, CFTypeRef, CFTypeRef, int, uint64_t *, float, float, int, uint32_t *, void *),      \
    NORPartDrawn)                                                                                  \
  X(SLSReleaseWindow, CGError, (int, uint32_t), NORPartDrawn)                                      \
  X(SLSOrderWindow, CGError, (int, uint32_t, int, uint32_t), NORPartDrawn)                         \
  X(SLSSetWindowEventShape, CGError, (int, uint32_t, CFTypeRef), NORPartDrawn)                     \
  X(SLSSetWindowOpacity, CGError, (int, uint32_t, bool), NORPartDrawn)                             \
  X(SLSSetWindowResolution, CGError, (int, uint32_t, double), NORPartDrawn)                        \
  X(SLSSetWindowLevel, CGError, (int, uint32_t, int), NORPartDrawn)                                \
  X(SLWindowContextCreate, CGContextRef, (int, uint32_t, CFDictionaryRef), NORPartDrawn)           \
  X(SLSGetWindowTransform, CGError, (int, uint32_t, CGAffineTransform *), NORPartDrawn)            \
  X(SLSSetWindowClipShape, CGError, (int, uint32_t, CFTypeRef), NORPartDrawn)

#define NOR_SKYLIGHT_DECLARE(name, result, parameters, parts) extern result(*name) parameters;
NOR_SKYLIGHT_CALLS(NOR_SKYLIGHT_DECLARE)
#undef NOR_SKYLIGHT_DECLARE

// Looks every call up, logs each missing one once with the parts it turns off, and returns the
// parts that have all of theirs. Run once, as the payload starts.
NORPart NORSkyLightLoad(void);

#endif
