// Window motion in the Dock payload (glide.m): windows glide to the frames AeroSpace gives them,
// grow in as they appear, and fade out as they close. Everything here runs on the payload's queue.
#ifndef NOREN_DOCK_GLIDE_H
#define NOREN_DOCK_GLIDE_H

#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

// Starts following noren's motion setting. `connection` is the Dock's, `queue` the payload's. Run
// only with NORPartDrawn's calls there (skylight.h).
void NORGlideStart(int connection, dispatch_queue_t queue);

// NORMessageLayout's data: the windows about to get new frames, as an array of NORFrame. Each one
// that moves is covered by a still image of itself, which glides there while the real window,
// hidden, takes the frame at once; returns once every cover is up, so AeroSpace may then move
// the windows. Windows in `skip`, by window id, are left be.
void NORGlideLayout(NSData *frames, NSSet<NSNumber *> *skip);

// Scales `window` about its centre for a step of growing in: from a little smaller at `progress`
// 0 to its own size at 1, eased out. Without motion it stays its own size.
void NORGlideGrow(uint32_t window, double progress);

// Keeps a capture of `window` as it is now, shown where AeroSpace put it, for when it closes. Run
// once a window has shown.
void NORGlideKeep(uint32_t window);

// `window` is gone: its latest capture, if of it where it was, shrinks a little and fades out
// there. Without motion, or with no such capture, it just goes.
void NORGlideClose(uint32_t window);

// Puts each window on screen, but those gliding, back where it is: its transform the one its
// frame gives it. A transform the Dock set stays only while the Dock runs; when the Dock restarts,
// the window server resets it to none, which shows the window at the screen's corner, and the app
// moving it later shifts that wrong place along. Run as the payload starts, and on its sweep.
void NORGlideRepair(void);

// Whether windows move with motion: noren's setting (NOR_MOTION_KEY) is on and Reduce Motion off
BOOL NORGlideMoves(void);

// Whether at least half of `window` is on a screen: not hidden in a corner.
BOOL NORWindowShown(uint32_t window);

// Whether `window` is where AeroSpace's latest layout put it, its top-left within a point: an app
// may round its size
BOOL NORGlidePlaced(uint32_t window);

// How long a cover stays after its window shows again: the window server may take a frame or two to
// draw a window back in, and the cover keeps the place meanwhile
extern const NSTimeInterval NORCoverLinger;

// The transform that shows a window whose frame is `frame` at `shown`, both in global coordinates:
// the window server's transforms map the screen to the window. `frame` at `frame` is none.
CGAffineTransform NORShowing(CGRect frame, CGRect shown);

// A still image of a window, drawn by the Dock over where the window is, so the real window can
// move or change size under it unseen. It shows the image unstretched, clipped to the size it is
// presented at (NORCoverCropping), and the colour at the image's edge where it is larger.
@interface NORCover : NSObject
@property(nonatomic, readonly) uint32_t window;  // the window it covers
@property(nonatomic, readonly) uint32_t drawn;   // the Dock's window showing it; 0 once released
@property(nonatomic, readonly) CGRect home;      // its own frame, in global coordinates
@end

// A still capture of `window`, NULL when the window server gives none; it may take tens of
// milliseconds for a large window
CGImageRef NORCapture(uint32_t window) CF_RETURNS_RETAINED;

// A cover for `window`, at `frame`, showing `image`, at the window's level, large enough to show
// it at `reach` too without stretching it; nil when the window server makes none. It is not
// ordered in: order it above its window (SLSTransactionOrderWindowGroup).
NORCover *NORCoverCreate(uint32_t window, CGRect frame, CGImageRef image, CGSize reach);

// The transform that shows `cover` as its window is at `size`, unstretched and clipped to it
// (stretched only where `size` is larger than the cover), then scaled to fill `shown`. Sets the
// clip at once; the transform goes in a transaction.
CGAffineTransform NORCoverCropping(NORCover *cover, CGSize size, CGRect shown);

// Takes `cover` off the screen and lets its drawn window go; nothing for one already released.
void NORCoverRelease(NORCover *cover);

// A window of the Dock's at `frame`, in the window server's global coordinates, at `level` and
// `subLevel`, drawn through *context at `resolution` pixels a point; clicks go through it to what
// is under it, and it has no shadow. 0 when the window server makes none.
uint32_t NORDrawnWindowCreate(CGRect frame, double resolution, int level, int subLevel,
                              CGContextRef *context);

// Puts `drawn` just under `window`, at its level and sublevel; with `window` 0, off the screen.
void NORDrawnWindowOrderUnder(uint32_t drawn, uint32_t window);

// Takes `drawn` off the screen and lets it and its context go.
void NORDrawnWindowRelease(uint32_t drawn, CGContextRef context);

#endif
