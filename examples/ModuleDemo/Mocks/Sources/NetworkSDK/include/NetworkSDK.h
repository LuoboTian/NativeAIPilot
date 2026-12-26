#import <Foundation/Foundation.h>

@interface MCKNetwork : NSObject
@property (nonatomic, readonly) NSInteger generation;
@property (nonatomic, readonly) NSInteger requests;
- (void)selectGeneration:(NSInteger)generation;
- (NSInteger)fetch;
- (void)reset;
@end
