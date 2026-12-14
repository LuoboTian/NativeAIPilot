#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// A candidate for host dispatch. Parsing never authorizes or invokes a capability.
@interface NAPCommand : NSObject
@property (nonatomic, copy, readonly) NSString *identifier;
@property (nonatomic, copy, readonly) NSDictionary<NSString *, NSString *> *input;
- (instancetype)init NS_UNAVAILABLE;
@end

/// Supply trusted, whole-utterance patterns. Each required field has a named
/// capture and a dictionary of accepted phrases mapped to canonical values.
@interface NAPRule : NSObject
- (nullable instancetype)initWithID:(NSString *)identifier
                            pattern:(NSString *)pattern
                            aliases:(NSDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *)aliases
                              error:(NSError * _Nullable * _Nullable)error;
- (instancetype)init NS_UNAVAILABLE;
@end

@interface PilotNLU : NSObject
- (instancetype)initWithRules:(NSArray<NAPRule *> *)rules;
- (instancetype)init NS_UNAVAILABLE;
/// Returns nil for empty, oversized (>256 UTF-16 units), unknown or ambiguous input.
- (nullable NAPCommand *)parse:(NSString *)text;
@end

NS_ASSUME_NONNULL_END
