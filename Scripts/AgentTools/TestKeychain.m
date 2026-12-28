// A Keychain in memory. An unsigned test program cannot use the real one, and tests must not change it.
#import <Foundation/Foundation.h>
#import <Security/Security.h>

static NSMutableArray<NSMutableDictionary *> *items(void) {
    static NSMutableArray *items;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ items = [NSMutableArray new]; });
    return items;
}

static NSArray<NSMutableDictionary *> *matches(NSDictionary *query) {
    NSArray *keys = @[(id)kSecClass, (id)kSecAttrService, (id)kSecAttrServer, (id)kSecAttrAccount, (id)kSecAttrGeneric, (id)kSecAttrApplicationTag, (id)kSecAttrLabel];
    return [items() filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *item, id _) {
        for (id key in keys) {
            if (query[key] && ![query[key] isEqual:item[key]]) { return NO; }
        }
        return YES;
    }]];
}

static id answer(NSDictionary *query, NSDictionary *item) {
    if (![query[(id)kSecReturnAttributes] boolValue]) { return item[(id)kSecValueData]; }
    NSMutableDictionary *result = [item mutableCopy];
    if (![query[(id)kSecReturnData] boolValue]) { [result removeObjectForKey:(id)kSecValueData]; }
    return result;
}

OSStatus SecItemCopyMatching(CFDictionaryRef query, CFTypeRef *result) {
    @synchronized (items()) {
        NSDictionary *wanted = (__bridge NSDictionary *)query;
        NSArray *found = matches(wanted);
        if (found.count == 0) { return errSecItemNotFound; }
        if (result && ([wanted[(id)kSecReturnData] boolValue] || [wanted[(id)kSecReturnAttributes] boolValue])) {
            if ([wanted[(id)kSecMatchLimit] isEqual:(id)kSecMatchLimitAll]) {
                NSMutableArray *all = [NSMutableArray new];
                for (NSDictionary *item in found) { [all addObject:answer(wanted, item) ?: [NSData data]]; }
                *result = CFBridgingRetain(all);
            } else {
                *result = CFBridgingRetain(answer(wanted, found.firstObject));
            }
        }
        return errSecSuccess;
    }
}

OSStatus SecItemAdd(CFDictionaryRef attributes, CFTypeRef *result) {
    @synchronized (items()) {
        NSMutableDictionary *item = [(__bridge NSDictionary *)attributes mutableCopy];
        NSMutableDictionary *identity = [item mutableCopy];
        [identity removeObjectsForKeys:@[(id)kSecAttrLabel, (id)kSecAttrGeneric]];
        if (matches(identity).count > 0) { return errSecDuplicateItem; }
        [items() addObject:item];
        if (result) { *result = CFBridgingRetain(answer(item, item)); }
        return errSecSuccess;
    }
}

OSStatus SecItemUpdate(CFDictionaryRef query, CFDictionaryRef changes) {
    @synchronized (items()) {
        NSArray<NSMutableDictionary *> *found = matches((__bridge NSDictionary *)query);
        for (NSMutableDictionary *item in found) { [item addEntriesFromDictionary:(__bridge NSDictionary *)changes]; }
        return found.count > 0 ? errSecSuccess : errSecItemNotFound;
    }
}

OSStatus SecItemDelete(CFDictionaryRef query) {
    @synchronized (items()) {
        NSArray *found = matches((__bridge NSDictionary *)query);
        [items() removeObjectsInArray:found];
        return found.count > 0 ? errSecSuccess : errSecItemNotFound;
    }
}
