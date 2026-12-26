#include "KenarDevice.h"
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <math.h>
#include <os/lock.h>
#include <stddef.h>
#include <string.h>
#include <sys/sysctl.h>
#include <time.h>

// The normal path reads only the first contact prefix. The opt-in pair
// path below validates the second prefix before forwarding scalar values.
typedef struct {
    int32_t frame;
    double timestamp;
    int32_t path, phase, finger, hand;
    float x, y;
} ContactPrefix;
_Static_assert(offsetof(ContactPrefix, x) == 32, "unexpected contact layout");

// Private LP64 contact layout observed by OpenMultitouchSupport. The callback
// provides no byte length. Only an opted-in, force-capable built-in device
// may read the additional field. Ordinary gesture handling uses ContactPrefix.
typedef struct {
    ContactPrefix contact;
    float velocityX, velocityY, capacitance, pressure;
} ForcePrefix;
_Static_assert(sizeof(float) == 4 && offsetof(ForcePrefix, pressure) == 52,
               "unexpected pressure layout");

// Separate from the per-contact prefix. On macOS 26.5 arm64 the private
// centroid callback's transient record carries a signed sensor value as Float32.
typedef struct {
    uint64_t frame;
    double timestamp;
    float x, y, xMM, yMM, force;
} ForceCentroid;
_Static_assert(offsetof(ForceCentroid, force) == 32 && sizeof(ForceCentroid) == 40,
               "unexpected force centroid layout");

typedef const void *Pad;
typedef void (*Frame)(Pad, const ContactPrefix *, size_t, double, size_t, void *);
typedef void (*ForceFrame)(Pad, const ForceCentroid *, void *);
static struct {
    bool loaded;
    bool forceABI;
    CFArrayRef (*list)(void);
    bool (*builtIn)(Pad);
    bool (*supportsForce)(Pad);
    int (*dimensions)(Pad, int *, int *);
    int (*family)(Pad, int *);
    uint32_t (*service)(Pad);
    CFTypeRef (*property)(uint32_t, CFStringRef, CFAllocatorRef, uint32_t);
    bool (*running)(Pad);
    int (*start)(Pad, int);
    int (*stop)(Pad);
    void (*observe)(Pad, Frame, void *);
    void (*remove)(Pad, Frame);
    bool (*observeForce)(Pad, ForceFrame, void *);
    bool (*removeForce)(Pad, ForceFrame);
} mt;
enum { builtInSlot = 0 };
static const int32_t kinds[] = { [builtInSlot] = KNBuiltInTrackpad, KNExternalTrackpad, KNMagicMouse };
enum { slotCount = sizeof(kinds) / sizeof(*kinds) };
static Pad devices[slotCount];
static uintptr_t nextToken;

// Device callbacks can be concurrent. A token is unique per registration,
// so a delayed callback cannot masquerade as a newly connected device.
static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
typedef struct {
    KNScaleHandler handler;
    uint64_t token;
    Pad pad;
} ScaleRegistration;
typedef struct {
    Pad pad; // Borrowed from devices while the native callback is registered.
    KNForceHandler handler;
    uint64_t token;
} ForceRegistration;
typedef struct {
    KNHandler handler;
    KNPairHandler pair;
    KNHandler mouse;
    uint64_t generation;
    uintptr_t tokens[slotCount];
    bool down[slotCount];
    int owner, previous;
    double ownerTime;
    ScaleRegistration scale;
    ForceRegistration force;
} Routing;
static Routing routing;

static bool supportedForceABI(void) {
#if defined(__arm64__) && defined(__LP64__)
    char version[64] = {0};
    size_t length = sizeof(version);
    return sysctlbyname("kern.osproductversion", version, &length, NULL, 0) == 0 &&
           strncmp(version, "26.5", 4) == 0 && (!version[4] || version[4] == '.');
#else
    return false;
#endif
}

static bool loadPad(void) {
    if (mt.loaded) return true;
    static void *framework;
    if (!framework) framework = dlopen(
        "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport",
        RTLD_NOW | RTLD_LOCAL);
    if (!framework) return false;
#define BIND(field, name) if (!(mt.field = dlsym(framework, name))) return false
    BIND(list, "MTDeviceCreateList");
    BIND(builtIn, "MTDeviceIsBuiltIn");
    BIND(dimensions, "MTDeviceGetSensorSurfaceDimensions");
    BIND(running, "MTDeviceIsRunning");
    BIND(start, "MTDeviceStart");
    BIND(stop, "MTDeviceStop");
    BIND(observe, "MTRegisterContactFrameCallbackWithRefcon");
    BIND(remove, "MTUnregisterContactFrameCallback");
#undef BIND
    // Additional metadata is optional. Its absence cannot break built-in use.
    mt.supportsForce = dlsym(framework, "MTDeviceSupportsForce");
    mt.forceABI = supportedForceABI();
    if (mt.forceABI) {
        mt.observeForce = dlsym(framework, "MTRegisterForceCentroidCallbackWithRefcon");
        mt.removeForce = dlsym(framework, "MTUnregisterForceCentroidCallback");
    }
    mt.family = dlsym(framework, "MTDeviceGetFamilyID");
    mt.service = dlsym(framework, "MTDeviceGetService");
    void *io = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit",
                      RTLD_LAZY | RTLD_LOCAL);
    if (io) mt.property = dlsym(io, "IORegistryEntryCreateCFProperty");
    mt.loaded = true;
    return true;
}

// Serialized under lock. A surface that was already touching while another
// owned a stroke must lift before it can start a stroke of its own.
static void routeFrame(uintptr_t token, int32_t count, int32_t path, float x, float y, double now,
                       const ContactPrefix *pair) {
    if (!routing.handler || !token) return;
    int slot = 0;
    while (slot < slotCount && routing.tokens[slot] != token) ++slot;
    if (slot == slotCount) return;

    bool wasDown = routing.down[slot];
    routing.down[slot] = count > 0;
    if (slot != routing.owner) {
        if (!count || wasDown) return;
        // Allow a fresh stroke on another surface after a lost release.
        if (routing.owner >= 0 && now - routing.ownerTime <= 0.35) return;
        if (routing.previous >= 0 && routing.previous != slot) {
            // Cancel and reset the recognizers. Two taps on different
            // devices must never be treated as a corner double tap.
            routing.handler(routing.generation, 2, 0, 0, 0, now);
            routing.handler(routing.generation, 0, 0, 0, 0, now);
        }
        routing.owner = slot;
        routing.previous = slot;
    }
    routing.ownerTime = now;
    if (!count) routing.owner = -1;
    if (pair && routing.pair && kinds[slot] != KNMagicMouse && !routing.scale.handler &&
        (pair->phase >= 1 && pair->phase <= 4)) {
        // MultitouchSupport LP64 trackpad frame records are 96 bytes apart.
        // Never index a short prefix as an array or retain the native buffer.
        ContactPrefix other;
        memcpy(&other, (const unsigned char *)pair + 96, sizeof(other));
        // A second finger can appear as hovering before both are touching.
        // Wait for contact instead of permanently cancelling the fresh pair.
        if (other.phase >= 1 && other.phase <= 4 && (pair->phase <= 2 || other.phase <= 2)) return;
        if ((other.phase == 3 || other.phase == 4) && pair->path != other.path &&
            pair->frame == other.frame && pair->x >= 0 && pair->x <= 1 && pair->y >= 0 && pair->y <= 1 &&
            other.x >= 0 && other.x <= 1 && other.y >= 0 && other.y <= 1) {
            routing.pair(routing.generation, pair->path, pair->x, pair->y,
                         other.path, other.x, other.y, now);
            return;
        }
    }
    // Magic Mouse is single-touch here, independent of trackpad preferences.
    KNHandler send = kinds[slot] == KNMagicMouse && routing.mouse ? routing.mouse : routing.handler;
    send(routing.generation, count, path, x, y, now);
}

// Independent of normal gesture arbitration. No external, stale or synthetic
// device handoff can contribute a sample to the scale.
static void scaleFrame(Pad pad, uintptr_t token, const ContactPrefix *touch,
                       int32_t count, int32_t path, float x, float y, double now) {
    ScaleRegistration scale = routing.scale;
    if (!scale.handler || pad != scale.pad || !token || token != routing.tokens[builtInSlot]) return;
    float pressure = NAN;
    if (count == 1) {
        if (!(x >= 0 && x <= 1 && y >= 0 && y <= 1)) {
            count = 2;
            path = 0;
        } else {
            memcpy(&pressure, (const unsigned char *)touch + offsetof(ForcePrefix, pressure),
                   sizeof(pressure));
            if (!isfinite(pressure) || pressure < 0) pressure = NAN;
        }
    }
    scale.handler(scale.token, count, path, pressure, now);
}

static void onFrame(Pad pad, const ContactPrefix *touch, size_t n, double timestamp,
                    size_t number, void *token) {
    int32_t count = 0, path = 0;
    float x = 0, y = 0;
    if (n > 1 || (n && !touch)) {
        count = 2;
    } else if (n == 1) {
        if (touch->phase == 3 || touch->phase == 4) {
            count = 1;
            path = touch->path;
            x = touch->x;
            y = touch->y;
        } else if (touch->phase < 0 || touch->phase > 7) {
            count = 2;
        }
    }
    os_unfair_lock_lock(&lock);
    double now = (double)clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9;
    routeFrame((uintptr_t)token, count, path, x, y, now, n == 2 ? touch : NULL);
    if (routing.scale.handler) scaleFrame(pad, (uintptr_t)token, touch, count, path, x, y, now);
    os_unfair_lock_unlock(&lock);
}

static void onForce(Pad pad, const ForceCentroid *record, void *token) {
    os_unfair_lock_lock(&lock);
    ForceRegistration force = routing.force;
    if (force.handler && pad == force.pad && token && (uintptr_t)token == routing.tokens[builtInSlot]) {
        float value = NAN;
        if (record) {
            memcpy(&value, (const unsigned char *)record + offsetof(ForceCentroid, force), sizeof(value));
            if (!isfinite(value) || value < INT16_MIN || value > INT16_MAX) value = NAN;
        }
        double now = (double)clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9;
        force.handler(force.token, value, now);
    }
    os_unfair_lock_unlock(&lock);
}

int32_t KNActiveDevices(void) {
    int32_t active = 0;
    for (int i = 0; i < slotCount; ++i) {
        if (devices[i] && mt.running(devices[i])) active |= kinds[i];
    }
    return active;
}

bool KNRunning(void) { return KNActiveDevices() != 0; }

bool KNScaleAvailable(void) {
    Pad pad = devices[builtInSlot];
    return pad && mt.supportsForce && mt.running(pad) && mt.supportsForce(pad);
}

bool KNSetScaleHandler(uint64_t token, KNScaleHandler handler) {
    // Framework calls stay outside the callback lock. Device lifetime is
    // serialized by the main thread. KNStop clears routing before releasing it.
    Pad pad = handler && KNScaleAvailable() ? devices[builtInSlot] : NULL;
    os_unfair_lock_lock(&lock);
    bool enabled = pad && routing.handler && routing.tokens[builtInSlot];
    routing.scale = enabled ? (ScaleRegistration){handler, token, pad} : (ScaleRegistration){0};
    os_unfair_lock_unlock(&lock);
    return !handler || enabled;
}

bool KNForceAvailable(void) {
    os_unfair_lock_lock(&lock);
    bool registered = routing.force.pad && routing.force.pad == devices[builtInSlot] &&
                      routing.tokens[builtInSlot];
    os_unfair_lock_unlock(&lock);
    return registered && KNScaleAvailable();
}

bool KNSetForceHandler(uint64_t token, KNForceHandler handler) {
    bool enabled = handler && KNForceAvailable();
    os_unfair_lock_lock(&lock);
    routing.force.handler = enabled ? handler : NULL;
    routing.force.token = enabled ? token : 0;
    os_unfair_lock_unlock(&lock);
    return !handler || enabled;
}

void KNStop(void) {
    os_unfair_lock_lock(&lock);
    Pad forcePad = routing.force.pad;
    routing = (Routing){0};
    os_unfair_lock_unlock(&lock);
    if (forcePad) mt.removeForce(forcePad, onForce);
    for (int i = 0; i < slotCount; ++i) {
        if (!devices[i]) continue;
        mt.remove(devices[i], onFrame);
        mt.stop(devices[i]);
        CFRelease(devices[i]);
        devices[i] = NULL;
    }
}

// The opaque-surface flag can be false for a MacBook trackpad. Match
// internal pointing surfaces by shape instead, excluding narrow Touch Bars.
static bool fitsTrackpad(bool builtIn, int width, int height) {
    if (!builtIn || width <= 0 || height <= 0) return false;
    double ratio = (double)width / height;
    return ratio >= 1.1 && ratio <= 2.5;
}

static int readNumber(uint32_t service, CFStringRef key) {
    CFTypeRef property = mt.property(service, key, NULL, 0);
    if (!property) return 0;
    int result = 0;
    if (CFGetTypeID(property) == CFNumberGetTypeID()) {
        CFNumberGetValue(property, kCFNumberIntType, &result);
    }
    CFRelease(property);
    return result;
}

// Never infer external device type just from shape or a user-editable name.
// Known MultitouchSupport families and Apple hardware IDs are independent
// hints. A conflicting identity, missing evidence, or wrong shape is rejected.
static int32_t classify(Pad pad, int32_t extras) {
    int width = 0, height = 0;
    if (!pad || mt.dimensions(pad, &width, &height) != 0 || width <= 0 || height <= 0) return 0;
    if (mt.builtIn(pad)) return fitsTrackpad(true, width, height) ? KNBuiltInTrackpad : 0;
    if (!extras) return 0;

    int family = 0, byFamily = 0, byProduct = 0;
    if (mt.family && mt.family(pad, &family) == 0) {
        switch (family) {
            case 128: case 129: case 130: byFamily = KNExternalTrackpad; break;
            case 112: case 113: case 218: byFamily = KNMagicMouse; break;
        }
    }
    uint32_t service = mt.service && mt.property ? mt.service(pad) : 0;
    if (service) {
        int vendor = readNumber(service, CFSTR("VendorID"));
        if (vendor && vendor != 0x05ac && vendor != 0x004c) return 0;
        if (vendor) {
            switch (readNumber(service, CFSTR("ProductID"))) {
                case 0x030e: case 0x0265: case 0x0324: byProduct = KNExternalTrackpad; break;
                case 0x030d: case 0x0269: case 0x0323: byProduct = KNMagicMouse; break;
            }
        }
    }
    if (byFamily && byProduct && byFamily != byProduct) return 0;
    int32_t kind = byFamily ? byFamily : byProduct;
    if (!(kind & extras)) return 0;
    if (kind == KNExternalTrackpad && (width <= height || (double)width / height > 2.5)) return 0;
    if (kind == KNMagicMouse && width >= height) return 0;
    return kind;
}

// Inspect newly connected surfaces without stopping a working device.
int32_t KNAvailableDevices(int32_t extras) {
    if (!loadPad()) return 0;
    CFArrayRef list = mt.list();
    if (!list) return 0;
    int32_t available = 0;
    for (CFIndex i = 0; i < CFArrayGetCount(list); i++) {
        available |= classify(CFArrayGetValueAtIndex(list, i), extras);
    }
    CFRelease(list);
    return available;
}

enum KNResult KNStart(uint64_t generation, KNHandler handler) {
    return KNStartForDevice(generation, handler, 0);
}

enum KNResult KNStartForDevice(uint64_t generation, KNHandler handler, int32_t extras) {
    return KNStartWithPairs(generation, handler, extras, NULL, NULL);
}

enum KNResult KNStartWithPairs(uint64_t generation, KNHandler handler, int32_t extras, KNPairHandler pair, KNHandler mouse) {
    KNStop();
    if (!handler || (extras & ~(KNExternalTrackpad | KNMagicMouse))) return KNStartFailed;
    if (!loadPad()) return KNMissingAPI;
    CFArrayRef list = mt.list();
    if (!list) return KNNoPad;
    Routing next = { .handler = handler, .pair = pair, .mouse = mouse, .generation = generation, .owner = -1, .previous = -1 };
    enum KNResult status = KNNoPad;
    for (CFIndex index = 0; index < CFArrayGetCount(list); ++index) {
        Pad pad = CFArrayGetValueAtIndex(list, index);
        int32_t kind = classify(pad, extras);
        if (!kind) continue;
        int slot = 0;
        while (slot < slotCount && kinds[slot] != kind) ++slot;
        if (slot == slotCount || devices[slot]) continue;

        uintptr_t token = ++nextToken;
        mt.observe(pad, onFrame, (void *)token);
        // Register on this stream before start, like the standalone probe.
        // The callback ignores its payload until a consumer opts in.
        bool observingForce = slot == builtInSlot && mt.forceABI && mt.observeForce &&
                              mt.removeForce && mt.supportsForce && mt.supportsForce(pad) &&
                              mt.observeForce(pad, onForce, (void *)token);
        if (mt.start(pad, 0) != 0 && !mt.running(pad)) {
            if (observingForce) mt.removeForce(pad, onForce);
            mt.remove(pad, onFrame);
            mt.stop(pad);
            if (status != KNReady) status = KNStartFailed;
            continue;
        }
        devices[slot] = CFRetain(pad);
        next.tokens[slot] = token;
        if (observingForce) next.force.pad = pad;
        status = KNReady;
    }
    CFRelease(list);
    if (status == KNReady) {
        os_unfair_lock_lock(&lock);
        routing = next;
        os_unfair_lock_unlock(&lock);
    }
    return status;
}

// DisplayServices is optional. Only IDs selected as active and built-in by
// the Swift display adapter should be passed here.
static int (*getLight)(uint32_t, float *);
static int (*setLight)(uint32_t, float);
static bool loadLight(void) {
    static void *framework;
    if (!framework) {
        framework = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
                           RTLD_LAZY | RTLD_LOCAL);
        if (!framework) return false;
        getLight = dlsym(framework, "DisplayServicesGetBrightness");
        setLight = dlsym(framework, "DisplayServicesSetBrightness");
    }
    return getLight && setLight;
}
bool KNGetLight(uint32_t display, float *value) {
    return display && value && loadLight() && getLight(display, value) == 0 &&
           isfinite(*value) && *value >= 0 && *value <= 1;
}
bool KNSetLight(uint32_t display, float value) {
    return display && isfinite(value) && value >= 0.05f && value <= 1 &&
           loadLight() && setLight(display, value) == 0;
}
