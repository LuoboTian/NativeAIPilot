#import "PilotAI.h"
#import "ShipmentService.h"

/// Local simulated provider. No request leaves this process.
NAPAssistant * _Nullable ShipmentAssistant(ShipmentService * _Nonnull service, NAPAuthorizer _Nonnull authorize);

/// Inject a test provider while keeping the demo's business policy.
NAPAssistant * _Nullable ShipmentAssistantWithProvider(ShipmentService * _Nonnull service,
    NAPAuthorizer _Nonnull authorize, id<NAPModelProvider> _Nonnull provider);
