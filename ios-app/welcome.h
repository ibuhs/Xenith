// The welcome: four short pages for someone who opens Xenith for the first time. The last one shows every console it plays.
#pragma once

#import <UIKit/UIKit.h>

#import "controller_input.h"
#import "page.h"

namespace xenith {
bool WelcomeSeen();
}

@interface WelcomePage : UIViewController <ControllerPage>
- (instancetype)initWithImport:(void (^)(void))import;  // "Add Your First Game", once the page has gone
@end
