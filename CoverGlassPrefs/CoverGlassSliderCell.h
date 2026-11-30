#pragma once

#import <Preferences/PSTableCell.h>
#import <Preferences/PSSpecifier.h>
#include <math.h>

@protocol CoverGlassSliderCellHandler <NSObject>
- (double)coverglass_sliderValueForSpecifier:(PSSpecifier *)specifier;
- (void)coverglass_setSliderValue:(double)value specifier:(PSSpecifier *)specifier;
@end

@interface CoverGlassSliderCell : PSTableCell
@property (nonatomic, weak) id<CoverGlassSliderCellHandler> handler;
- (void)coverglass_reloadState;
@end
