// Where the player puts the library's tabs into their own order. It holds for the rows too.
#pragma once

#import <UIKit/UIKit.h>

#include <string>
#include <utility>
#include <vector>

#import "page.h"

namespace xenith {

std::vector<std::string> TabOrder();  // empty until the player chose one
void SetTabOrder(const std::vector<std::string>& order);

}  // namespace xenith

// Tabs as {id, name}, in the order they have now; `natural` is the one without the player's.
@interface TabOrderPage : UIViewController <ControllerPage>
- (instancetype)initWithTabs:(std::vector<std::pair<std::string, NSString*>>)tabs natural:(std::vector<std::string>)natural
                     changed:(void (^)(void))changed;
@end
