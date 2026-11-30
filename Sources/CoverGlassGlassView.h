#pragma once

#import <UIKit/UIKit.h>

// A multi-layer frosted-glass backdrop installed behind a host control/card.
// It combines a system material blur with a bright edge highlight, a top
// specular band and a soft white veil to approximate the liquid-glass look on
// iOS 17 (which lacks the native iOS 26 refraction APIs). It never handles
// touch and is always inserted behind the host's real content.
typedef NS_ENUM(NSInteger, CoverGlassRecipe) {
    CoverGlassRecipeControlCenter = 0,  // MTMaterialView recipe 8 (CC modules, sheer)
    CoverGlassRecipeNotification  = 1,  // MTMaterialView recipe 1 (notifications)
};

@interface CoverGlassGlassView : UIView

// Blur strength in the 0.0 ... 1.0 range. Maps to material weighting.
@property (nonatomic, assign) CGFloat coverglass_intensity;

// Corner radius in points, set by the caller.
@property (nonatomic, assign) CGFloat coverglass_cornerRadius;

// White veil opacity, 0.0 ... 1.0.
@property (nonatomic, assign) CGFloat coverglass_veilAlpha;

// Edge highlight opacity, 0.0 ... 1.0.
@property (nonatomic, assign) CGFloat coverglass_edgeAlpha;

+ (instancetype)coverglass_viewWithFrame:(CGRect)frame recipe:(CoverGlassRecipe)recipe;
- (void)coverglass_refresh;
@end
