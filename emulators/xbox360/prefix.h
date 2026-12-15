// Included before every Objective-C source of X360iOS when it is built as Xenith's Xbox 360 part.
// X360iOS was written as an app of its own: it keeps settings in the app's defaults, files in the app's
// Documents, Library and caches, and pictures and texts in the app's bundle. Inside Xenith it gets its own of
// each, so it shares nothing with Xenith or other games, without changes to its sources. XenithXbox360.mm
// implements these.
#pragma once

#ifdef __OBJC__
#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif
// Documents and caches of the part; the application support folder and the home folder too. The app's own
// here, so that X360iOS still builds as an app of its own from the same sources; XenithXbox360.mm's replace them.
__attribute__((weak)) NSArray<NSString*>* XenithX360SearchPaths(NSSearchPathDirectory directory,
                                                                NSSearchPathDomainMask domain, BOOL expand) {
  return NSSearchPathForDirectoriesInDomains(directory, domain, expand);
}
__attribute__((weak)) NSString* XenithX360Home(void) {
  return NSHomeDirectory();
}
#ifdef __cplusplus
}
#endif

// Defined only in XenithXbox360.mm: the app X360iOS builds on its own is a by-product, never installed.
@interface NSUserDefaults (XenithX360)
@property(class, readonly) NSUserDefaults* xenithX360Defaults;
@end
@interface NSBundle (XenithX360)
// The part's framework, which holds X360iOS's pictures, texts and data.
@property(class, readonly) NSBundle* xenithX360Bundle;
@end

#define standardUserDefaults xenithX360Defaults
#define mainBundle xenithX360Bundle
#define NSSearchPathForDirectoriesInDomains XenithX360SearchPaths
#define NSHomeDirectory XenithX360Home
#endif
