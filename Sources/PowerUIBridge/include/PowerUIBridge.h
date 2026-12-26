#import <Foundation/Foundation.h>

typedef struct {
    BOOL supported;
    NSInteger enabled;
    NSInteger limit;
    BOOL allowed;
} OatChargeStatus;

FOUNDATION_EXPORT OatChargeStatus OatReadCharge(void);
FOUNDATION_EXPORT BOOL OatDisableMCL(void);
FOUNDATION_EXPORT BOOL OatEnableCharging(void);
FOUNDATION_EXPORT BOOL OatEnableMCL(void);
FOUNDATION_EXPORT BOOL OatSetLimit(uint8_t limit);
