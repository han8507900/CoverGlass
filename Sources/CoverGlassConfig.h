#pragma once

#import <Foundation/Foundation.h>

@interface CoverGlassConfig : NSObject
+ (instancetype)coverglass_shared;
- (BOOL)coverglass_isEnabled;
- (BOOL)coverglass_boolForKey:(NSString *)key defaultValue:(BOOL)defaultValue;
- (double)coverglass_doubleForKey:(NSString *)key defaultValue:(double)defaultValue;
- (id)coverglass_valueForKey:(NSString *)key defaultValue:(id)defaultValue;
- (void)coverglass_reload;
@end
