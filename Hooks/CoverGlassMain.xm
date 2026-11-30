#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "CoverGlassConfig.h"
#import "CoverGlassManager.h"
#import "CoverGlassPrivate.h"

// CoverGlass turns the background platter of every control-center module and
// every notification card into a layered frosted-glass surface. All hook
// groups are gated by runtime symbol checks so a member rename on another iOS
// version cannot crash SpringBoard.
//
// iOS 17.3.1 specifics (verified against ControlCenterUI symbols + xrkit):
//  - A CC module's real rounded backdrop is container's _moduleMaterialView.
//    Modules that draw their own platter have NO such ivar and are skipped,
//    which avoids the square-backdrop artifact on standalone round buttons.
//  - The continuous corner radius comes from _setContinuousCornerRadius:
//    ignoreSubviewClipping:, captured and passed to the glass view.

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

// Capture the system-assigned continuous radius and apply glass to the platter.
- (void)_setContinuousCornerRadius:(double)radius ignoreSubviewClipping:(BOOL)ignore {
    %orig;
    [[CoverGlassManager coverglass_shared] coverglass_applyGlassToView:self
                                                                   role:CoverGlassRoleControlCenter
                                                           cornerRadius:(CGFloat)radius];
}

- (void)_configureModuleMaterialViewIfNecessary {
    %orig;
    [[CoverGlassManager coverglass_shared] coverglass_applyGlassToView:self
                                                                   role:CoverGlassRoleControlCenter
                                                           cornerRadius:0];
}

- (void)layoutSubviews {
    %orig;
    [[CoverGlassManager coverglass_shared] coverglass_applyGlassToView:self
                                                                   role:CoverGlassRoleControlCenter
                                                           cornerRadius:0];
}

%end
%end

#pragma mark - Notification center: each notification card

%group CoverGlassNotifications
%hook NCNotificationSeamlessContentView

- (void)layoutSubviews {
    %orig;
    [[CoverGlassManager coverglass_shared] coverglass_applyGlassToView:self
                                                                   role:CoverGlassRoleNotificationCenter
                                                           cornerRadius:0];
}

%end
%end

%ctor {
    @autoreleasepool {
        [CoverGlassConfig coverglass_shared];
        [CoverGlassManager coverglass_shared];

        BOOL modulesOK = coverglass_responds("CCUIContentModuleContentContainerView",
            @[@"_configureModuleMaterialViewIfNecessary", @"layoutSubviews",
              @"_setContinuousCornerRadius:ignoreSubviewClipping:"]);
        if (modulesOK) {
            %init(CoverGlassCCModules);
        }

        BOOL noticeOK = coverglass_responds("NCNotificationSeamlessContentView", @[@"layoutSubviews"]);
        if (noticeOK) {
            %init(CoverGlassNotifications);
        }
    }
}
