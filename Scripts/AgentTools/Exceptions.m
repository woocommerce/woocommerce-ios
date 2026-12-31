// Prints each Objective-C exception when it is thrown. After a crash the last one is the reason, and AppKit does not print it.
#import <Foundation/Foundation.h>
#import <objc/objc-exception.h>

static objc_exception_preprocessor next;

static id report(id thrown) {
    if ([thrown isKindOfClass:NSException.class]) {
        NSException *exception = thrown;
        NSString *reason = [exception.reason stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
        printf("\nThrown: %s: %s\n", exception.name.UTF8String, reason.UTF8String ?: "");
    }
    return next ? next(thrown) : thrown;
}

__attribute__((constructor)) static void start(void) {
    next = objc_setExceptionPreprocessor(report);
}
