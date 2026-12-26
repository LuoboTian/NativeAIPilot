#import "../examples/SDKAuthor/IndexMetrics.h"

// Swift's Clang importer cannot resolve the Swift forward declaration in this header.
static inline NSObject *NAPIndexDeclaration(NAPIndexMetrics *index) {
    return (NSObject *)[index module];
}
