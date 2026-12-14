# NativeAIPilot

Register native app actions and call them through a small Objective-C SDK.
This first iOS demo runs locally with sample orders. It needs no account,
model service, or network connection at runtime.

## Run the demo

Use macOS with Xcode, an installed iPhone simulator, Python 3 and Cargo.
The first build may download Rust dependencies.

```sh
./scripts/demo-ios.sh
```

The script prefers a booted iPhone. Pass a simulator UDID as its first
argument to choose one. You can also open `examples/ios/PilotDemo.xcodeproj`
and run the PilotDemo scheme.

1. Tap **查询物流** to retrieve the sample shipment.
2. Select **已签收** and query again. The status changes to match the local order.
3. Turn off **模拟登录** and retry. The app asks you to sign in and the service
   call count stays at two.

## Use NAPCore

Add this repository as a Swift package and link the **NAPCore** library.
The library uses Foundation and Objective-C blocks. Manual registration
does not require Cargo.

```objc
@import NAPCore;

NAPPilot *pilot = [[NAPPilot alloc] initWithAuthorizer:^BOOL(NSString *identifier) {
    return [identifier isEqualToString:@"demo.echo"];
}];
NAPCapability *echo = [[NAPCapability alloc]
    initWithID:@"demo.echo" title:@"Echo"
    inputKeys:@[@"text"] outputKeys:@[@"text"]
    handler:^(NAPFields *input, NAPCompletion finish) {
        finish(input, nil);
    }];

NSError *error = nil;
if ([pilot registerCapabilities:@[echo] error:&error]) {
    [pilot execute:@"demo.echo" input:@{@"text": @"Hello"}
        completion:^(NAPFields *output, NSError *failure) {
            NSLog(@"%@", failure.localizedDescription ?: output[@"text"]);
        }];
}
```

Registration is atomic per batch. The SDK checks the exact set of string
fields and calls the host authorizer before dispatching a valid request.
The host is responsible for authentication, resource access checks, and
dispatching UI updates to the main thread. Handlers must finish their work
by calling the completion block. Only the first response is forwarded.

## Generate Objective-C bindings

```sh
./scripts/generate.sh .build/generated
```

The demo build runs this step automatically. The Rust tool reads
[shipment.json](fixtures/shipment.json) and emits `NAPGenerated.h` with a
service protocol and a registration function. Implement the protocol as in
[ShipmentService.m](examples/ios/ShipmentService.m), then call
`NAPInstallGenerated(pilot, service, &error)` once. The registry retains
the service through its handlers. Avoid retaining the pilot from that service.

Version 1 accepts app-local read actions with required string fields.
Binding names select methods at compile time. The demo links no Rust library.
Speech input, model integrations, annotation extraction, and remote control
are outside this release.

## Tests

Run `./scripts/test.sh` for the generator, native behavior tests and package
build. For the full UI flow, select an iPhone simulator and use Product →
Test in the PilotDemo scheme.
