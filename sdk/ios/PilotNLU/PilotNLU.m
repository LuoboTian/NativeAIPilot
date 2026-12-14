#import "PilotNLU.h"

@interface NAPCommand ()
- (instancetype)initWithID:(NSString *)identifier input:(NSDictionary *)input;
@end

@implementation NAPCommand
- (instancetype)initWithID:(NSString *)identifier input:(NSDictionary *)input {
    if ((self = [super init])) {
        _identifier = [identifier copy];
        _input = [input copy];
    }
    return self;
}
@end

@implementation NAPRule {
    NSString *_identifier;
    NSRegularExpression *_expression;
    NSDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *_aliases;
}

- (instancetype)initWithID:(NSString *)identifier pattern:(NSString *)pattern
                   aliases:(NSDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *)aliases
                     error:(NSError **)error {
    if ((self = [super init])) {
        _identifier = [identifier copy];
        NSString *anchored = [NSString stringWithFormat:@"\\A(?:%@)\\z", pattern];
        _expression = [NSRegularExpression regularExpressionWithPattern:anchored options:0 error:error];
        if (!_expression) return nil;
        _aliases = [[NSDictionary alloc] initWithDictionary:aliases copyItems:YES];
    }
    return self;
}

- (NAPCommand *)match:(NSString *)text {
    NSTextCheckingResult *match = [_expression firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
    if (!match) return nil;
    NSMutableDictionary *input = [NSMutableDictionary dictionary];
    for (NSString *field in _aliases) {
        NSRange range = [match rangeWithName:field];
        if (range.location == NSNotFound || !range.length) return nil;
        NSString *value = _aliases[field][[text substringWithRange:range]];
        if (!value.length) return nil;
        input[field] = value;
    }
    return [[NAPCommand alloc] initWithID:_identifier input:input];
}
@end

@implementation PilotNLU {
    NSArray<NAPRule *> *_rules;
}

- (instancetype)initWithRules:(NSArray<NAPRule *> *)rules {
    if ((self = [super init])) _rules = [rules copy];
    return self;
}

- (NAPCommand *)parse:(NSString *)text {
    if (!text.length || text.length > 256) return nil;
    text = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!text.length) return nil;
    NAPCommand *candidate = nil;
    for (NAPRule *rule in _rules) {
        NAPCommand *command = [rule match:text];
        if (!command) continue;
        if (candidate && (![candidate.identifier isEqual:command.identifier] ||
                          ![candidate.input isEqual:command.input])) return nil;
        candidate = command;
    }
    return candidate;
}
@end
