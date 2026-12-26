#import "PowerUIBridge.h"
#import <dlfcn.h>
#import <objc/runtime.h>

// The compiler generates both the call ABI and its expected type encodings
// from this declaration. No link dependency on PowerUI or its classes.
@protocol OatPowerClient <NSObject>
- (instancetype)initWithClientName:(NSString *)name;
- (BOOL)isMCLSupported;
- (NSUInteger)isMCLCurrentlyEnabled:(NSError **)error;
- (uint8_t)getMCLLimitWithError:(NSError **)error;
- (BOOL)smartChargingUIState:(NSUInteger *)state chargeLimit:(NSUInteger *)limit
    chargingOverrideAllowed:(BOOL *)allowed withError:(NSError **)error;
- (BOOL)temporarilyDisableMCL:(NSError **)error;
- (BOOL)temporarilyEnableCharging:(NSError **)error;
- (BOOL)enableMCL:(NSError **)error;
- (BOOL)setMCLLimit:(uint8_t)limit error:(NSError **)error;
@optional
- (NSArray<NSNumber *> *)availableChargeLimitsWithError:(NSError **)error;
@end

static BOOL matches(NSObject *client, SEL selector) {
    if (![client respondsToSelector:selector]) return NO;
    NSMethodSignature *actual = [client methodSignatureForSelector:selector];
    BOOL required = selector != @selector(availableChargeLimitsWithError:);
    struct objc_method_description desc = protocol_getMethodDescription(
        @protocol(OatPowerClient), selector, required, YES);
    if (!desc.types || !actual) return NO;
    NSMethodSignature *expected = [NSMethodSignature signatureWithObjCTypes:desc.types];
    if (actual.numberOfArguments != expected.numberOfArguments ||
        strcmp(actual.methodReturnType, expected.methodReturnType) != 0) return NO;
    for (NSUInteger i = 0; i < expected.numberOfArguments; i++) {
        if (strcmp([actual getArgumentTypeAtIndex:i], [expected getArgumentTypeAtIndex:i]) != 0) return NO;
    }
    return YES;
}

static NSObject<OatPowerClient> *newClient(void) {
#if defined(__arm64__)
    if (@available(macOS 26.4, *)) {
        static void *handle;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            handle = dlopen("/System/Library/PrivateFrameworks/PowerUI.framework/PowerUI",
                            RTLD_NOW | RTLD_LOCAL);
        });
        if (!handle) return nil;
        Class type = NSClassFromString(@"PowerUISmartChargeClient");
        NSObject<OatPowerClient> *object = [type alloc];
        if (!matches(object, @selector(initWithClientName:))) return nil;
        NSObject<OatPowerClient> *client = [object initWithClientName:@"OatMonitor"];
        if (!matches(client, @selector(isMCLSupported)) || ![client isMCLSupported]) return nil;
        return client;
    }
#endif
    return nil;
}

OatChargeStatus OatReadCharge(void) {
    @try {
        NSObject<OatPowerClient> *client = newClient();
        if (!matches(client, @selector(isMCLCurrentlyEnabled:)) ||
            !matches(client, @selector(getMCLLimitWithError:))) return (OatChargeStatus){0};
        NSError *error = nil;
        NSUInteger enabled = [client isMCLCurrentlyEnabled:&error];
        if (error || (enabled != 0 && enabled != 1 && enabled != 3)) return (OatChargeStatus){0};
        uint8_t limit = [client getMCLLimitWithError:&error];
        // A disabled manual limit must not prevent a separate OBC override.
        if (error || (enabled == 1 && !limit) || limit > 100) return (OatChargeStatus){0};

        BOOL allowed = NO;
        if (enabled == 0 && matches(client, @selector(smartChargingUIState:chargeLimit:chargingOverrideAllowed:withError:))) {
            NSUInteger state = 0, ignoredLimit = 0;
            BOOL success = [client smartChargingUIState:&state chargeLimit:&ignoredLimit
                                chargingOverrideAllowed:&allowed withError:&error];
            if (!success || error) allowed = NO;
        }
        return (OatChargeStatus){YES, (NSInteger)enabled, limit, allowed};
    } @catch (NSException *exception) {
        return (OatChargeStatus){0};
    }
}

BOOL OatDisableMCL(void) {
    @try {
        NSObject<OatPowerClient> *client = newClient();
        // Don't start an override if the restore API has changed.
        if (!matches(client, @selector(temporarilyDisableMCL:)) ||
            !matches(client, @selector(enableMCL:)) ||
            !matches(client, @selector(setMCLLimit:error:))) return NO;
        NSError *error = nil;
        return [client temporarilyDisableMCL:&error] && !error;
    } @catch (NSException *exception) {
        return NO;
    }
}

BOOL OatEnableCharging(void) {
    @try {
        NSObject<OatPowerClient> *client = newClient();
        NSError *error = nil;
        return matches(client, @selector(temporarilyEnableCharging:)) &&
            [client temporarilyEnableCharging:&error] && !error;
    } @catch (NSException *exception) {
        return NO;
    }
}

BOOL OatEnableMCL(void) {
    @try {
        NSObject<OatPowerClient> *client = newClient();
        NSError *error = nil;
        return matches(client, @selector(enableMCL:)) && [client enableMCL:&error] && !error;
    } @catch (NSException *exception) {
        return NO;
    }
}

BOOL OatSetLimit(uint8_t limit) {
    if (limit < 80 || limit > 95) return NO;
    @try {
        NSObject<OatPowerClient> *client = newClient();
        if (!matches(client, @selector(setMCLLimit:error:))) return NO;
        NSError *error = nil;
        if (matches(client, @selector(availableChargeLimitsWithError:))) {
            NSArray *limits = [client availableChargeLimitsWithError:&error];
            if (error || ![limits isKindOfClass:NSArray.class] || ![limits containsObject:@(limit)]) return NO;
        }
        return [client setMCLLimit:limit error:&error] && !error;
    } @catch (NSException *exception) {
        return NO;
    }
}
