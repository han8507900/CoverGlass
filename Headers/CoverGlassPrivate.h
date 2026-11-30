#pragma once

#import <UIKit/UIKit.h>

// Interfaces confirmed present on the target iOS versions by inspecting the
// shipped control-center / cover-sheet tweaks. Only the members used here are
// declared; no invented classes are added.

@interface CCUIModularControlCenterOverlayViewController : UIViewController
@end

@interface CSCoverSheetViewController : UIViewController
@end
