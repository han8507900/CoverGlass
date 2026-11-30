#import <UIKit/UIKit.h>
#import "CoverGlassConfig.h"
#import "CoverGlassManager.h"
#import "CoverGlassPrivate.h"

// Control center: the modular overlay is the verified container for the
// expanded control center. Applying in viewDidLayoutSubviews keeps the glass
// behind all module content after the system lays out its own subviews.
%hook CCUIModularControlCenterOverlayViewController

- (void)viewDidLayoutSubviews {
    %orig;
    [[CoverGlassManager coverglass_shared]
        coverglass_applyGlassToView:self.view role:CoverGlassRoleControlCenter];
}

%end

// Cover sheet hosts the notification center (and the control center) panel.
// Attaching here gives the notification list a glass backdrop as well.
%hook CSCoverSheetViewController

- (void)viewDidLayoutSubviews {
    %orig;
    [[CoverGlassManager coverglass_shared]
        coverglass_applyGlassToView:self.view role:CoverGlassRoleNotificationCenter];
}

%end

%ctor {
    @autoreleasepool {
        // Readers load a snapshot; they never write default preferences.
        [CoverGlassConfig coverglass_shared];
        [CoverGlassManager coverglass_shared];
    }
}
