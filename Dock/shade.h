// Dimming the windows under the focused one, in the Dock payload (shade.m). Everything here runs
// on the payload's queue.
#ifndef NOREN_DOCK_SHADE_H
#define NOREN_DOCK_SHADE_H

#import <Foundation/Foundation.h>

#import "DockProtocol.h"

// Starts, on `queue`, the payload's: after NORGlideStart, whose drawn windows the shades are.
void NORShadeStart(dispatch_queue_t queue);

// NORMessageShade: dims every window under `shade.window`, or none.
void NORShadeUnder(NORShade shade);

// NORMessageLayout's frames: the shades go when the window they are under leaves the screen.
void NORShadeLayout(NSData *frames);

#endif
