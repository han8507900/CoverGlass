#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "CoverGlassConfig.h"
#import "CoverGlassManager.h"
#import "CoverGlassPrivate.h"

// CoverGlass turns the background platter of every control-center module and
// every notification card into a layered frosted-glass surface. All hook
// groups are gated by runtime symbol checks so a member rename on another iOS
// version cannot crash SpringBoard.

static BOOL coverglass_responds(const char *className, NSArray<NSString *> *selectors) {
    Class cls = objc_getClass(className);
    if (!cls) return NO;
    for (NSString *sel in selectors) {
        if (![cls instancesRespondToSelector:NSSelectorFromString(sel)]) return NO;
    }
    return YES;
}

#pragma mark - Control center: each module's platter

%group CoverGlassCCModules
%hook CCUIContentModuleContentContainerView

- (void)_configureModuleMaterialViewIfNecessary {
    %orig;
    [[CoverGlassManager coverglass_shared] coverglass_applyGlassToView:self
                                                                   role:CoverGlassRoleControlCenter];
}

- (void)layoutSubviews {
    %orig;
    // Keep the glass pinned at index 0 in case the system reordered subviews.
    [[CoverGlassManager coverglass_shared] coverglass_applyGlassToView:self
                                                                   role:CoverGlassRoleControlCenter];
}

%end
%end

#pragma mark - Notification center: each notification card

%group CoverGlassNotifications
%hook NCNotificationSeamlessContentView

- (void)layoutSubviews {
    %orig;
    [[CoverGlassManager coverglass_shared] coverglass_applyGlassToView:self
                                                                   role:CoverGlassRoleNotificationCenter];
}

%end
%end

%ctor {
    @autoreleasepool {
        [CoverGlassConfig coverglass_shared];
        [CoverGlassManager coverglass_shared];

        BOOL modulesOK = coverglass_responds("CCUIContentModuleContentContainerView",
            @[@"_configureModuleMaterialViewIfNecessary", @"layoutSubviews"]);
        if (modulesOK) {
            %init(CoverGlassCCModules);
        }

        BOOL noticeOK = coverglass_responds("NCNotificationSeamlessContentView", @[@"layoutSubviews"]);
        if (noticeOK) {
            %init(CoverGlassNotifications);
        }
    }
}
