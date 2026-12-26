#import <Foundation/Foundation.h>

@interface MCKCache : NSObject
@property (nonatomic, readonly) NSInteger generation;
@property (nonatomic, readonly) NSInteger hits;
- (void)storeGeneration:(NSInteger)generation;
- (NSInteger)reuse;
- (void)reset;
@end
