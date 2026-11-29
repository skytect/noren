// The engine's side of the Dock payload (engine.m): with noren's engine on, the payload applies
// each display frame noren sends in one window server transaction, and tells noren what the window
// server says about windows. Everything here runs on the payload's queue unless it says otherwise.
#ifndef NOREN_DOCK_ENGINE_H
#define NOREN_DOCK_ENGINE_H

#import <Foundation/Foundation.h>

#import "DockProtocol.h"

// Starts the engine's side, off until noren turns it on. `connection` is the Dock's, `queue` the
// payload's; `covers` says whether the Dock can draw covers (NORPartDrawn), without which a resize
// shows as the app draws it. Run once, with NORPartEngine's calls there (skylight.h).
void NOREngineStart(int connection, dispatch_queue_t queue, BOOL covers);

// Whether noren's engine places windows now
BOOL NOREngineOn(void);

// NORMessageEngine: noren's engine, in process `pid`, places windows until that process ends, or
// until a pid of 0 says it stops. Then every window it hid, moved through a transform or covered
// is shown as it is.
void NOREngineFollow(pid_t pid);

// NORMessageCommit: applies `commit`, a NORCommit with its NOROps and NORDecorations, in one
// transaction. Returns the windows it gave a system alpha, so a hold on them (payload.m) ends.
NSArray<NSNumber *> *NOREngineCommit(NSData *commit);

// Hides `window`, just made, until the engine shows it: alpha 0, and clicks go through it. Runs on
// any thread.
void NOREngineHide(uint32_t window);

// Shows `window` as it is, hidden or not: alpha 1, and it takes clicks. Runs on any thread.
void NOREngineShow(uint32_t window);

// Tells noren `fact`, with what else is heard meanwhile; a window gone loses its cover. Runs on any
// thread.
void NOREngineTell(NORFact fact);

#endif
