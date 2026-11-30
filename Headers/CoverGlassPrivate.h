#pragma once

#import <UIKit/UIKit.h>

// Private interfaces used by CoverGlass. Every class/member below has been
// cross-checked against iOS 17.3.1 symbols (ControlCenterUI / NotificationUI)
// and is guarded at runtime with objc_getClass + instancesRespondToSelector
// before any hook is installed, so a renamed member cannot crash SpringBoard.

@interface MTMaterialView : UIView
+ (instancetype)materialViewWithRecipe:(NSInteger)recipe configuration:(NSInteger)configuration;
@property (nonatomic, assign) CGFloat weighting;
@end

// Control center: the modular overlay hosts the expanded CC. Its background is
// exposed through -overlayBackgroundView on iOS 17.
@interface CCUIModularControlCenterOverlayViewController : UIViewController
- (UIView *)overlayBackgroundView;
@end

// Each control (toggle / slider / module) sits in a content container. Its
// platter (material) view is the rounded background we turn into glass.
@interface CCUIContentModuleContentContainerView : UIView
- (void)_configureModuleMaterialViewIfNecessary;
- (void)_setContinuousCornerRadius:(double)radius ignoreSubviewClipping:(BOOL)ignore;
@end

// Notification cards in the notification center / lock screen.
@interface NCNotificationSeamlessContentView : UIView
@end

@interface CSCoverSheetViewController : UIViewController
@end
