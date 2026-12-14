#import <Foundation/Foundation.h>
#if __has_include(<NAPCore/NAPCore.h>)
#import <NAPCore/NAPCore.h>
#else
#import "NAPCore.h"
#endif

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSErrorDomain const NAPAIErrorDomain;
typedef NS_ERROR_ENUM(NAPAIErrorDomain, NAPAIError) {
    NAPAIUnavailable = 1, NAPAIDenied, NAPAIInvalidReply, NAPAIUnsupported,
    NAPAINeedsInput, NAPAICancelled, NAPAITimedOut, NAPAIExecutionFailed
};

/// A provider must reject malformed or multiple responses before normalization.
/// Return one immutable JSON object (call, clarify or unsupported), or nil on failure.
typedef void (^NAPModelReply)(NSDictionary * _Nullable response);
@protocol NAPModelProvider <NSObject>
/// Called on main. Reply from any queue. Return an optional cancellation block.
- (nullable dispatch_block_t)proposeForText:(NSString *)text
                                     tools:(NSArray<NSDictionary *> *)tools
                                     reply:(NAPModelReply)reply;
@end

/// Return nil to hide the capability, or allowed values keyed by input field.
/// An empty dictionary keeps the generated schema unchanged.
typedef NSDictionary<NSString *, NSArray<NSString *> *> * _Nullable (^NAPToolPolicy)(NSString *identifier);
/// Host checks business meaning against the submitted text before execution.
typedef BOOL (^NAPInputCheck)(NSString *text, NSString *identifier, NAPFields *arguments);

@interface NAPAssistant : NSObject
/// Use a dedicated ai registry and the trusted NAPGeneratedAITools() catalog.
- (instancetype)initWithPilot:(NAPPilot *)pilot
                        tools:(NSArray<NSDictionary *> *)tools
                       policy:(NAPToolPolicy)policy
                     validate:(NAPInputCheck)validate
                     provider:(id<NAPModelProvider>)provider;
- (instancetype)init NS_UNAVAILABLE;
/// Main thread only. Completion runs on main. Superseding a request cancels it.
/// Cancel on identity changes. Cancellation cannot roll back a dispatched action.
- (void)submit:(NSString *)text completion:(NAPCompletion)completion;
- (void)cancel;
@end
NS_ASSUME_NONNULL_END
