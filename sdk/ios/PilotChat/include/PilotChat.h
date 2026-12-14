#import <Foundation/Foundation.h>
#if __has_include(<PilotAI/PilotAI.h>)
#import <PilotAI/PilotAI.h>
#else
#import "PilotAI.h"
#endif

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, NAPChatFormat) {
    NAPChatCompletions,
    NAPClaudeMessages
};

/// Obtain a short-lived credential on main for the configured destination.
/// Return nil when access is unavailable. Never embed a provider secret in an app.
typedef NSString * _Nullable (^NAPChatCredential)(void);

/// Non-streaming function calls over HTTPS. Use the complete request URL.
/// Chat Completions uses Bearer authentication. Messages uses x-api-key.
@interface NAPChatProvider : NSObject <NAPModelProvider>
- (nullable instancetype)initWithEndpoint:(NSURL *)endpoint
                                   model:(NSString *)model
                                  format:(NAPChatFormat)format
                              credential:(NAPChatCredential)credential;
- (instancetype)init NS_UNAVAILABLE;
@end
NS_ASSUME_NONNULL_END
