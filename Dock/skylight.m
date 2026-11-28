#import "skylight.h"

#import <dlfcn.h>

#define NOR_SKYLIGHT_DEFINE(name, result, parameters, parts) result(*name) parameters;
NOR_SKYLIGHT_CALLS(NOR_SKYLIGHT_DEFINE)
#undef NOR_SKYLIGHT_DEFINE

// What each part does without its calls, for the log
static NSString *PartNames(NORPart parts) {
  NSMutableArray<NSString *> *names = [NSMutableArray array];
  if (parts & NORPartWindows) [names addObject:@"shadows, holding new windows, drag, layers"];
  if (parts & NORPartDrawn) [names addObject:@"motion, dimming"];
  if (parts & NORPartEngine) [names addObject:@"the engine's frames and facts"];
  return [names componentsJoinedByString:@"; "];
}

NORPart NORSkyLightLoad(void) {
  if (!dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)) {
    NSLog(@"noren: SkyLight not found; the Dock payload does nothing");
    return 0;
  }
  NORPart off = 0;
#define NOR_SKYLIGHT_LOOK_UP(name, result, parameters, parts)              \
  name = (result(*) parameters)dlsym(RTLD_DEFAULT, #name);                 \
  if (!name) {                                                             \
    off |= (parts);                                                        \
    NSLog(@"noren: SkyLight has no %s; off: %@", #name, PartNames(parts)); \
  }
  NOR_SKYLIGHT_CALLS(NOR_SKYLIGHT_LOOK_UP)
#undef NOR_SKYLIGHT_LOOK_UP
  return (NORPartWindows | NORPartDrawn | NORPartEngine) & ~off;
}
