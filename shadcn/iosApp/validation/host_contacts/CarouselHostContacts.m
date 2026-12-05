// SPDX-License-Identifier: Apache-2.0
// SimulatorKit transport adapted from tddworks/baguette at
// 16fb747c72e835d131774b282feabb3820bad31a (see LICENSE). Modified to send
// independent contact phases on one clock. Not linked into the audit app.

#import <Foundation/Foundation.h>
#import <dispatch/dispatch.h>
#import <dlfcn.h>
#import <mach/mach_time.h>
#import <malloc/malloc.h>
#import <pthread.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>

@interface NSObject (CarouselSimulatorMessages)
+ (instancetype)sharedServiceContextForDeveloperDir:(NSString *)developer error:(NSError **)error;
- (id)defaultDeviceSetWithError:(NSError **)error;
- (id)initWithDevice:(id)device error:(NSError **)error;
- (void)sendWithMessage:(void *)message freeWhenDone:(BOOL)freeWhenDone
        completionQueue:(dispatch_queue_t)queue completion:(void (^)(NSError *))completion;
@end

typedef CFTypeRef (*MakeHand)(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t,
    uint32_t, uint32_t, double, double, double, double, double, bool, bool, uint32_t);
typedef CFTypeRef (*MakeFinger)(CFAllocatorRef, uint64_t, uint32_t, uint32_t,
    uint32_t, double, double, double, double, double, bool, bool, uint32_t);
typedef void (*AppendFinger)(CFTypeRef, CFTypeRef, uint32_t);
typedef void *(*WrapHID)(CFTypeRef);

static int fail(NSString *reason) {
    fprintf(stderr, "INCONCLUSIVE: %s\n", reason.UTF8String);
    return 2;
}

static id simulatorClient(NSString *developer, NSUUID *udid) {
    Class service = NSClassFromString(@"SimServiceContext");
    if (![service respondsToSelector:@selector(sharedServiceContextForDeveloperDir:error:)]) return nil;
    NSError *error = nil;
    id context = [service sharedServiceContextForDeveloperDir:developer error:&error];
    if (![context respondsToSelector:@selector(defaultDeviceSetWithError:)]) return nil;
    id set = [context defaultDeviceSetWithError:&error];
    if (![set respondsToSelector:NSSelectorFromString(@"availableDevices")]) return nil;
    for (id device in [set valueForKey:@"availableDevices"]) {
        if (![[device valueForKey:@"UDID"] isEqual:udid] || [[device valueForKey:@"state"] integerValue] != 3) continue;
        Class client = NSClassFromString(@"SimulatorKit.SimDeviceLegacyHIDClient") ?:
            NSClassFromString(@"_TtC12SimulatorKit24SimDeviceLegacyHIDClient");
        if (![client instancesRespondToSelector:@selector(initWithDevice:error:)] ||
            ![client instancesRespondToSelector:@selector(sendWithMessage:freeWhenDone:completionQueue:completion:)]) return nil;
        return [[client alloc] initWithDevice:device error:&error];
    }
    return nil;
}

static uint32_t mask(BOOL touching) { return touching ? 0x07 : 0x06; }

static void *messageForFrame(NSArray<NSDictionary *> *contacts, MakeHand hand, MakeFinger finger,
                             AppendFinger append, WrapHID wrap) {
    const uint64_t now = mach_absolute_time();
    BOOL inContact = NO;
    double centerX = 0, centerY = 0;
    for (NSDictionary *contact in contacts) {
        inContact |= ![contact[@"phase"] isEqual:@"up"];
        centerX += [contact[@"x"] doubleValue];
        centerY += [contact[@"y"] doubleValue];
    }
    // Keep the same hand parent when the second finger joins and leaves.
    const uint32_t parentID = [contacts.firstObject[@"id"] unsignedIntValue];
    CFTypeRef parent = hand(NULL, now, 3, 0, parentID, mask(inContact), 0,
                           centerX / contacts.count, centerY / contacts.count, 0, 0, 0, inContact, inContact, 0);
    if (!parent) return NULL;
    for (NSDictionary *contact in contacts) {
        BOOL touching = ![contact[@"phase"] isEqual:@"up"];
        CFTypeRef child = finger(NULL, now, [contact[@"index"] unsignedIntValue], [contact[@"id"] unsignedIntValue],
                                mask(touching), [contact[@"x"] doubleValue], [contact[@"y"] doubleValue],
                                0, 0, 0, touching, touching, 0);
        if (!child) { CFRelease(parent); return NULL; }
        append(parent, child, 0);
        CFRelease(child);
    }
    void *message = wrap(parent);
    CFRelease(parent);
    if (!message) return NULL;
    // Baguette's version-scoped Indigo touchscreen target and interior-edge fields.
    const size_t records = contacts.count + 1;
    if (malloc_size(message) < (records - 1) * 0xa0 + 0x70) { free(message); return NULL; }
    for (size_t record = 0; record < records; record++) {
        uint8_t *bytes = (uint8_t *)message + record * 0xa0;
        bytes[0x6c] = 0x32;
        bytes[0x6d] = bytes[0x6e] = bytes[0x6f] = 0;
        bytes[0x3a] = bytes[0x3b] = 0;
    }
    return message;
}

static BOOL sendFrame(id client, dispatch_queue_t queue, void *message) {
    if (!message) return NO;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block BOOL accepted = NO;
    [client sendWithMessage:message freeWhenDone:YES completionQueue:queue completion:^(NSError *error) {
        accepted = error == nil;
        dispatch_semaphore_signal(done);
    }];
    return dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_MSEC)) == 0 && accepted;
}

static void releaseContacts(id client, dispatch_queue_t queue, NSArray<NSDictionary *> *contacts,
                            MakeHand hand, MakeFinger finger, AppendFinger append, WrapHID wrap) {
    if (!contacts.count) return;
    NSMutableArray *releases = [NSMutableArray arrayWithCapacity:contacts.count];
    for (NSDictionary *contact in contacts) {
        NSMutableDictionary *release = [contact mutableCopy];
        release[@"phase"] = @"up";
        [releases addObject:release];
    }
    sendFrame(client, queue, messageForFrame(releases, hand, finger, append, wrap));
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 4) return fail(@"Expected developer directory, simulator UDID and timeline JSON");
        NSString *developer = @(argv[1]);
        NSUUID *udid = [[NSUUID alloc] initWithUUIDString:@(argv[2])];
        if (!udid) return fail(@"Invalid simulator UDID");
        NSString *timelinePath = @(argv[3]);
        fprintf(stderr, "TRACE: loading CoreSimulator and the selected SimulatorKit\n");
        if (!dlopen("/Library/Developer/PrivateFrameworks/CoreSimulator.framework/CoreSimulator", RTLD_NOW | RTLD_GLOBAL)) {
            return fail(@"CoreSimulator unavailable");
        }
        NSString *kitPath = [developer stringByAppendingPathComponent:@"Library/PrivateFrameworks/SimulatorKit.framework/SimulatorKit"];
        void *kit = dlopen(kitPath.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL);
        if (!kit) return fail(@"Xcode 26 SimulatorKit unavailable at the selected developer directory");
        void *iokit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW);
        if (!iokit) return fail(@"IOKit unavailable");
        MakeHand hand = (MakeHand)dlsym(iokit, "IOHIDEventCreateDigitizerEvent");
        MakeFinger finger = (MakeFinger)dlsym(iokit, "IOHIDEventCreateDigitizerFingerEvent");
        AppendFinger append = (AppendFinger)dlsym(iokit, "IOHIDEventAppendEvent");
        WrapHID wrap = (WrapHID)dlsym(kit, "IndigoHIDMessageForTrackpadEventFromHIDEventRef");
        if (!hand || !finger || !append || !wrap) return fail(@"The pinned Indigo digitizer ABI is unavailable");

        @try {
            fprintf(stderr, "TRACE: resolving the selected simulator's Indigo client\n");
            id client = simulatorClient(developer, udid);
            if (!client) return fail(@"The requested booted simulator did not expose its Indigo HID client");
            fprintf(stderr, "TRACE: Indigo client ready for timeline\n");
            NSData *data = [timelinePath isEqualToString:@"-"] ?
                [NSFileHandle.fileHandleWithStandardInput readDataToEndOfFile] :
                [NSData dataWithContentsOfFile:timelinePath];
            id frames = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
            if (![frames isKindOfClass:NSArray.class] || [frames count] < 6 || [frames count] > 100) {
                return fail(@"Invalid bounded contact timeline");
            }
            const int priorityResult = pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
            fprintf(stderr, "TRACE: digitizer sender QoS setup=%d\n", priorityResult);
            dispatch_queue_t queue = dispatch_queue_create("composefoundation.carousel.contacts.ack", DISPATCH_QUEUE_SERIAL);
            dispatch_group_t acknowledgements = dispatch_group_create();
            __block NSUInteger rejected = 0;
            mach_timebase_info_data_t clock;
            mach_timebase_info(&clock);
            const double ticksPerMs = 1000000.0 * clock.denom / clock.numer;

            NSArray *initialContacts = [frames firstObject][@"contacts"];
            NSDictionary *first = initialContacts.firstObject;
            double x = [first[@"x"] doubleValue], y = [first[@"y"] doubleValue];
            if (initialContacts.count != 1 || ![first[@"phase"] isEqual:@"down"] ||
                !(x > 0 && x < 1 && y > 0 && y < 1)) {
                return fail(@"The digitizer schedule must start with one on-screen touch");
            }
            // Establish the initial message path before starting the clock. A release
            // with no active contact must not add a touch to the UIKit journal.
            NSMutableDictionary *idleContact = [first mutableCopy];
            idleContact[@"phase"] = @"up";
            const uint64_t primingStart = mach_absolute_time();
            if (!sendFrame(client, queue, messageForFrame(@[idleContact], hand, finger, append, wrap))) {
                return fail(@"Indigo did not acknowledge the idle digitizer preflight");
            }
            fprintf(stderr, "TRACE: idle digitizer preflight %.2fms\n", (mach_absolute_time() - primingStart) / ticksPerMs);
            fprintf(stderr, "TRACE: dispatching %lu scheduled frames\n", (unsigned long)[frames count]);

            const uint64_t start = mach_absolute_time();
            double previous = -1;
            NSArray<NSDictionary *> *lastContacts = nil;
            for (NSDictionary *frame in frames) {
                double at = [frame[@"ms"] doubleValue];
                NSArray<NSDictionary *> *contacts = frame[@"contacts"];
                if (!(at > previous && at <= 1200) || contacts.count == 0 || contacts.count > 2) {
                    return fail(@"Invalid contact frame ordering or count");
                }
                for (NSDictionary *contact in contacts) {
                    double x = [contact[@"x"] doubleValue], y = [contact[@"y"] doubleValue];
                    if (!(x > 0 && x < 1 && y > 0 && y < 1)) return fail(@"Contact outside the simulated display");
                }
                previous = at;
                const uint64_t deadline = start + (uint64_t)(at * ticksPerMs);
                const uint64_t enteredWait = mach_absolute_time();
                const int waitResult = mach_wait_until(deadline);
                double actual = (mach_absolute_time() - start) / ticksPerMs;
                printf("scheduled=%.2fms sent=%.2fms children=%lu\n", at, actual, (unsigned long)contacts.count);
                if (actual - at > 30) {
                    fprintf(stderr, "TRACE: frame deadline %.2fms entered wait at %.2fms woke at %.2fms (result=%d)\n",
                            at, (enteredWait - start) / ticksPerMs, actual, waitResult);
                    releaseContacts(client, queue, lastContacts, hand, finger, append, wrap);
                    return fail(@"The simulator sender missed a digitizer frame deadline");
                }
                void *message = messageForFrame(contacts, hand, finger, append, wrap);
                if (!message) {
                    releaseContacts(client, queue, lastContacts, hand, finger, append, wrap);
                    return fail(@"The simulator sender could not construct a digitizer frame");
                }
                lastContacts = contacts;
                dispatch_group_enter(acknowledgements);
                // A late completion must not shift the timestamps of later input frames.
                [client sendWithMessage:message freeWhenDone:YES completionQueue:queue completion:^(NSError *error) {
                    if (error) rejected += 1;
                    if (at == 0 && !error) fprintf(stderr, "TRACE: Indigo acknowledged the first frame\n");
                    dispatch_group_leave(acknowledgements);
                }];
                const double dispatchMs = (mach_absolute_time() - start) / ticksPerMs - actual;
                if (dispatchMs > 12) fprintf(stderr, "TRACE: sending %.2fms frame took %.2fms\n", at, dispatchMs);
            }
            if (dispatch_group_wait(acknowledgements, dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_MSEC)) != 0) {
                releaseContacts(client, queue, lastContacts, hand, finger, append, wrap);
                return fail(@"Indigo did not acknowledge the complete digitizer schedule");
            }
            if (rejected != 0) {
                releaseContacts(client, queue, lastContacts, hand, finger, append, wrap);
                return fail(@"Indigo rejected one or more digitizer frames");
            }
        } @catch (NSException *error) {
            return fail([NSString stringWithFormat:@"The private simulator ABI rejected input (%@)", error.name]);
        }
        fprintf(stderr, "TRACE: Indigo acknowledged the entire schedule\n");
        return 0;
    }
}
