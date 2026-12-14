#import "PilotAI.h"
#import "ShipmentService.h"

/// Local simulated provider. No request leaves this process.
NAPAssistant * _Nullable ShipmentAssistant(ShipmentService * _Nonnull service, NAPAuthorizer _Nonnull authorize);
