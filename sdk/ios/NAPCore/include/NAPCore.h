#import <Foundation/Foundation.h>
#import "NAPDeclaration.h"

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSErrorDomain const NAPErrorDomain;
typedef NS_ERROR_ENUM(NAPErrorDomain, NAPError) {
    NAPErrorInvalidDeclaration = 1,
    NAPErrorDuplicate,
    NAPErrorUnknownCapability,
    NAPErrorDenied,
    NAPErrorInvalidInput,
    NAPErrorInvalidOutput
};

typedef NSDictionary<NSString *, NSString *> NAPFields;
typedef void (^NAPCompletion)(NAPFields * _Nullable output, NSError * _Nullable error);
typedef void (^NAPHandler)(NAPFields *input, NAPCompletion finish);
typedef BOOL (^NAPAuthorizer)(NSString *capabilityID);

/// A read-only, app-local action. All declared fields are required.
@interface NAPCapability : NSObject
@property (nonatomic, copy, readonly) NSString *identifier;
@property (nonatomic, copy, readonly) NSString *title;
- (instancetype)initWithID:(NSString *)identifier
                     title:(NSString *)title
                 inputKeys:(NSArray<NSString *> *)inputKeys
                outputKeys:(NSArray<NSString *> *)outputKeys
                   handler:(NAPHandler)handler;
- (instancetype)init NS_UNAVAILABLE;
@end

@interface NAPPilot : NSObject
/// Evaluated on every valid invocation. The host owns the current identity.
- (instancetype)initWithAuthorizer:(NAPAuthorizer)authorizer;
- (instancetype)init NS_UNAVAILABLE;
/// Registers the entire batch or leaves the registry unchanged.
- (BOOL)registerCapabilities:(NSArray<NAPCapability *> *)capabilities
                       error:(NSError * _Nullable * _Nullable)error;
/// Authorization and handler run on the calling thread. Completion runs on
/// the finishing thread. A handler must finish, and only its first result wins.
- (void)execute:(NSString *)identifier input:(NAPFields *)input completion:(NAPCompletion)completion;
@end

NS_ASSUME_NONNULL_END
