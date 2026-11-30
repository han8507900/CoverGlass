#pragma once

#import <UIKit/UIKit.h>

// A reusable frosted-glass backdrop view owned by the tweak. It never handles
// touch and is always inserted behind the real content of the host view.
@interface CoverGlassGlassView : UIView

// Radius of the view corner, in points. Clamped by the caller.
@property (nonatomic, assign) CGFloat coverglass_cornerRadius;

// Blur strength in the 0.0 ... 1.0 range. Rebuilds the effect when changed.
@property (nonatomic, assign) CGFloat coverglass_intensity;

// White veil opacity layered on top of the blur, 0.0 ... 1.0.
@property (nonatomic, assign) CGFloat coverglass_veilAlpha;

+ (instancetype)coverglass_viewWithFrame:(CGRect)frame;
- (void)coverglass_refresh;

@end
