// Window motion in the Dock payload (glide.m): windows glide to the frames AeroSpace gives them,
// and grow in as they appear. Everything here runs on the payload's queue.
#ifndef NOREN_DOCK_GLIDE_H
#define NOREN_DOCK_GLIDE_H

#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

// Looks up the window server calls and starts following noren's motion setting; NO when a call is
// missing, and then nothing moves with motion. `connection` is the Dock's, `queue` the payload's.
BOOL NORGlideStart(void *skyLight, int connection, dispatch_queue_t queue);

// NORMessageLayout's data: the windows about to get new frames, as an array of NORFrame. Each one
// that moves is covered by a still image of itself, which glides there while the real window,
// hidden, takes the frame at once; returns once every cover is up, so AeroSpace may then move
// the windows. Windows in `skip`, by window id, are left be.
void NORGlideLayout(NSData *frames, NSSet<NSNumber *> *skip);

// Scales `window` about its centre for a step of growing in: from a little smaller at `progress`
// 0 to its own size at 1, eased out. Without motion it stays its own size.
void NORGlideGrow(uint32_t window, double progress);

#endif
