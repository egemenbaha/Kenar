// Device discovery and callbacks are exercised entirely in memory. No real
// Apple framework is loaded, and no display, trackpad or mouse is controlled.
#include "../Sources/KenarDevice/KenarDevice.c"
#include <assert.h>
#include <stdio.h>
#include <string.h>

typedef struct {
    Pad ref;
    bool internal;
    int width, height, family, vendor, product;
    bool available, running, fail;
    Frame callback;
    void *token;
    ForceFrame force;
} Mock;

enum { unknown, mouse, external, laptop, duplicate, touchBar, mockCount };
static Mock pads[mockCount];
static int indexOf(Pad pad) {
    for (int i = 0; i < mockCount; ++i) if (pads[i].ref == pad) return i;
    assert(false);
    return -1;
}

static CFArrayRef mockList(void) {
    CFMutableArrayRef result = CFArrayCreateMutable(NULL, mockCount, &kCFTypeArrayCallBacks);
    for (int i = 0; i < mockCount; ++i) {
        if (pads[i].available) CFArrayAppendValue(result, pads[i].ref);
    }
    return result;
}
static bool builtIn(Pad pad) { return pads[indexOf(pad)].internal; }
static bool hasForce;
static bool supportsForce(Pad pad) {
    assert(indexOf(pad) == laptop);
    return hasForce;
}
static int dimensions(Pad pad, int *width, int *height) {
    Mock m = pads[indexOf(pad)];
    *width = m.width;
    *height = m.height;
    return m.width ? 0 : -1;
}
static int family(Pad pad, int *id) {
    *id = pads[indexOf(pad)].family;
    return *id ? 0 : -1;
}
static uint32_t service(Pad pad) { return indexOf(pad) + 1; }
static CFTypeRef property(uint32_t s, CFStringRef key, CFAllocatorRef allocator, uint32_t options) {
    const Mock *m = &pads[s - 1];
    const int *value = CFEqual(key, CFSTR("VendorID")) ? &m->vendor : &m->product;
    return *value ? CFNumberCreate(NULL, kCFNumberIntType, value) : NULL;
}
static void observe(Pad pad, Frame callback, void *token) {
    Mock *m = &pads[indexOf(pad)];
    assert(!m->callback && token);
    m->callback = callback;
    m->token = token;
}
static void unobserve(Pad pad, Frame callback) {
    Mock *m = &pads[indexOf(pad)];
    assert(m->callback == callback);
    m->callback = NULL;
}
static bool rejectForce;
static bool observeForce(Pad pad, ForceFrame callback, void *token) {
    Mock *m = &pads[indexOf(pad)];
    assert(m == &pads[laptop] && m->callback && !m->running && !m->force);
    assert(callback && token && token == m->token);
    if (rejectForce) return false;
    m->force = callback;
    return true;
}
static bool removeForce(Pad pad, ForceFrame callback) {
    Mock *m = &pads[indexOf(pad)];
    assert(m == &pads[laptop] && m->force == callback);
    m->force = NULL;
    // A final packet may arrive synchronously while removing the callback.
    callback(pad, NULL, m->token);
    return true;
}
static bool running(Pad pad) { return pads[indexOf(pad)].running; }
static int start(Pad pad, int mode) {
    Mock *m = &pads[indexOf(pad)];
    assert(m->callback && mode == 0);
    if (m->fail) return -1;
    m->running = true;
    return 0;
}
static int stop(Pad pad) {
    Mock *m = &pads[indexOf(pad)];
    assert(!m->callback && !m->force);
    m->running = false;
    return 0;
}

static void installMocks(void) {
    mt.loaded = true;
    mt.list = mockList;
    mt.builtIn = builtIn;
    mt.dimensions = dimensions;
    mt.family = family;
    mt.service = service;
    mt.property = property;
    mt.running = running;
    mt.start = start;
    mt.stop = stop;
    mt.observe = observe;
    mt.remove = unobserve;
    pads[unknown] = (Mock){CFSTR("unknown"), false, 15000, 10000, 999, 0, 0, true};
    pads[mouse] = (Mock){CFSTR("mouse"), false, 5500, 9100, 113, 0x05ac, 0x0269, true};
    pads[external] = (Mock){CFSTR("trackpad"), false, 16000, 11000, 129, 0x05ac, 0x0265, true};
    pads[laptop] = (Mock){CFSTR("internal"), true, 15600, 9600, 111, 0, 0, true};
    pads[duplicate] = (Mock){CFSTR("second"), false, 14000, 9900, 128, 0, 0, true};
    pads[touchBar] = (Mock){CFSTR("bar"), true, 21800, 900, 0, 0, 0, true};
}

static int seen, contacts, tag;
static int history[128];
static float lastX, lastY;
static void capture(uint64_t generation, int32_t count, int32_t path,
                    float x, float y, double uptime) {
    assert(generation == 42 && uptime > 0);
    assert(seen < 128);
    history[seen++] = count;
    contacts = count;
    tag = path;
    lastX = x;
    lastY = y;
}
static void emit(int index, const void *payload, size_t count) {
    Mock *m = &pads[index];
    assert(m->running && m->callback);
    m->callback(m->ref, payload, count, 0, 0, m->token);
}

static void checkIdentification(void) {
    assert(fitsTrackpad(true, 15600, 9600));
    assert(fitsTrackpad(true, 12900, 8100));
    assert(!fitsTrackpad(false, 15600, 9600));
    assert(!fitsTrackpad(true, 21800, 900));
    assert(!fitsTrackpad(true, 0, 0));
    assert(!classify(NULL, 3));
    assert(!classify(pads[unknown].ref, 3));
    assert(!classify(pads[touchBar].ref, 3));
    const Mock saved = pads[unknown];
    Mock *m = &pads[unknown];
    for (int i = 0; i < 3; ++i) {
        m->family = (int[]){128, 129, 130}[i];
        m->width = 15000;
        assert(classify(m->ref, 3) == KNExternalTrackpad);
        assert(!classify(m->ref, 2));
        m->family = (int[]){112, 113, 218}[i];
        assert(!classify(m->ref, 3)); // Wrong surface shape for a mouse.
        m->width = 5500;
        assert(classify(m->ref, 3) == KNMagicMouse);
        assert(!classify(m->ref, 1));
    }
    m->vendor = 0x05ac;
    m->product = 0x0324;
    assert(!classify(m->ref, 3)); // Product and family disagree.
    m->family = 0;
    for (int i = 0; i < 3; ++i) {
        m->product = (int[]){0x030d, 0x0269, 0x0323}[i];
        m->width = 5100;
        assert(classify(m->ref, 2) == KNMagicMouse);
        m->product = (int[]){0x030e, 0x0265, 0x0324}[i];
        m->width = 15000;
        assert(classify(m->ref, 1) == KNExternalTrackpad);
    }
    m->vendor = 0x004c;
    assert(classify(m->ref, 1) == KNExternalTrackpad);
    m->vendor = 42;
    m->family = 129;
    assert(!classify(m->ref, 3));
    m->width = 0;
    assert(!classify(m->ref, 3));
    *m = saved;
    mt.family = NULL;
    mt.service = NULL;
    assert(!classify(pads[external].ref, 3));
    assert(classify(pads[laptop].ref, 3) == KNBuiltInTrackpad);
    mt.family = family;
    mt.service = service;
}

static void checkSelection(void) {
    assert(KNStart(42, capture) == KNReady && KNActiveDevices() == 4);
    assert(KNAvailableDevices(3) == 7 && KNAvailableDevices(0) == 4);
    pads[mouse].available = false;
    assert(KNAvailableDevices(2) == 4 && KNActiveDevices() == 4);
    pads[mouse].available = true;
    assert(KNAvailableDevices(2) == 6 && KNActiveDevices() == 4);
    assert(KNStartForDevice(42, capture, 1) == KNReady && KNActiveDevices() == 5);
    assert(KNStartForDevice(42, capture, 2) == KNReady && KNActiveDevices() == 6);
    assert(KNStartForDevice(42, capture, 3) == KNReady && KNActiveDevices() == 7);
    assert(!pads[duplicate].running && !pads[unknown].running && !pads[touchBar].running);
    pads[laptop].available = false;
    assert(KNStart(42, capture) == KNNoPad && !KNRunning());
    assert(KNStartForDevice(42, capture, 3) == KNReady && KNActiveDevices() == 3);
    pads[external].fail = true;
    assert(KNStartForDevice(42, capture, 1) == KNReady && pads[duplicate].running);
    pads[duplicate].available = false;
    assert(KNStartForDevice(42, capture, 1) == KNStartFailed && !KNRunning());
    assert(KNStartForDevice(42, capture, 3) == KNReady && KNActiveDevices() == 2);
    pads[mouse].running = false;
    assert(!KNRunning() && KNActiveDevices() == 0);
    assert(KNStartForDevice(42, capture, -1) == KNStartFailed);
    assert(KNStartForDevice(42, capture, 4) == KNStartFailed);
    assert(KNStartForDevice(42, NULL, 0) == KNStartFailed);
    pads[laptop].available = true;
    pads[external].fail = false;
    assert(KNStartForDevice(42, capture, 3) == KNReady && KNActiveDevices() == 7);
}

static void checkFrames(void) {
    // Exercise the raw 64-bit contact prefix independently of the C struct.
    _Alignas(8) unsigned char raw[96] = {0};
    int32_t path = 31;
    float x = 0.022f, y = 0.6f;
    memcpy(raw + 16, &path, 4);
    memcpy(raw + 32, &x, 4);
    memcpy(raw + 36, &y, 4);
    for (int32_t phase = 0; phase <= 7; phase++) {
        memcpy(raw + 20, &phase, 4);
        emit(laptop, raw, 1);
        if (phase == 3 || phase == 4) {
            assert(contacts == 1 && tag == 31 && lastX == x && lastY == y);
        } else {
            assert(contacts == 0 && tag == 0 && lastX == 0 && lastY == 0);
        }
    }
    emit(laptop, raw, 2);
    assert(contacts == 2);
    emit(laptop, NULL, 1);
    assert(contacts == 2);
    emit(laptop, NULL, 0);
    assert(contacts == 0);
    int32_t phase = 9;
    memcpy(raw + 20, &phase, 4);
    emit(laptop, raw, 1);
    assert(contacts == 2);
    emit(laptop, NULL, 0);
}

static int pairs, mouseFrames;
static void captureMouse(uint64_t generation, int32_t count, int32_t path,
                         float x, float y, double uptime) {
    ++mouseFrames;
    capture(generation, count, path, x, y, uptime);
}
static void capturePair(uint64_t token, int32_t a, float x, float y,
                        int32_t b, float x2, float y2, double time) {
    assert(token == 42 && time > 0 && a == 7 && b == 9);
    assert(x == .01f && y == .30f && x2 == .02f && y2 == .54f);
    ++pairs;
}

static void checkPairs(void) {
    _Alignas(8) unsigned char raw[192] = {0};
    ContactPrefix a = {.frame=22, .phase=3, .path=7, .x=.01f, .y=.30f};
    ContactPrefix b = {.frame=22, .phase=4, .path=9, .x=.02f, .y=.54f};
    memcpy(raw, &a, sizeof(a));
    memcpy(raw + 96, &b, sizeof(b));
    assert(KNStartWithPairs(42, capture, 3, capturePair, captureMouse) == KNReady);
    int prior = seen;
    b.phase = 2; memcpy(raw + 96, &b, sizeof(b));
    emit(laptop, raw, 2);
    assert(pairs == 0 && seen == prior);
    b.phase = 4; memcpy(raw + 96, &b, sizeof(b));
    emit(laptop, raw, 2);
    assert(pairs == 1);
    emit(laptop, raw, 3);
    assert(pairs == 1 && contacts == 2);
    emit(laptop, NULL, 0);
    assert(mouseFrames == 0);
    emit(mouse, raw, 2);
    assert(mouseFrames == 1);
    assert(pairs == 1 && contacts == 2);
    emit(mouse, NULL, 0);
    emit(external, raw, 2);
    assert(pairs == 2);
    b.phase = 5; memcpy(raw + 96, &b, sizeof(b));
    emit(external, raw, 2);
    assert(pairs == 2 && contacts == 2);
    b.phase = 4; b.x = NAN; memcpy(raw + 96, &b, sizeof(b));
    emit(external, raw, 2);
    assert(pairs == 2 && contacts == 2);
    emit(external, NULL, 0);
    assert(KNStartForDevice(42, capture, 3) == KNReady);
    emit(laptop, &a, 2); // Opt-out must not read any second record.
    assert(pairs == 2 && contacts == 2);
    emit(laptop, NULL, 0);
}

static void checkArbitration(void) {
    ContactPrefix a = {.phase = 4, .path = 1}, b = {.phase = 4, .path = 2};
    emit(laptop, &a, 1);
    int previous = seen;
    emit(mouse, NULL, 0);
    emit(mouse, &b, 1);
    emit(external, NULL, 0);
    assert(seen == previous && tag == 1);
    emit(laptop, NULL, 0);
    emit(mouse, &b, 1);
    assert(seen == previous + 1 && contacts == 0); // Secondary contact must lift.
    emit(mouse, NULL, 0);
    previous = seen;
    emit(mouse, &b, 1);
    assert(seen == previous + 3 && history[previous] == 2 && history[previous + 1] == 0);
    assert(contacts == 1 && tag == 2);
    emit(mouse, &b, 1);
    assert(seen == previous + 4); // No second reset on same surface.
    routing.ownerTime -= 0.4; // Simulate disconnection during the stroke.
    emit(external, &a, 1);
    assert(contacts == 1 && tag == 1);
    previous = seen;
    emit(mouse, NULL, 0);
    assert(seen == previous);
    emit(external, NULL, 0);
    void *stale = pads[laptop].token;
    previous = seen;
    assert(KNStart(42, capture) == KNReady);
    onFrame(NULL, &b, 1, 0, 0, stale);
    assert(seen == previous);
    void *last = pads[laptop].token;
    KNStop();
    KNStop();
    onFrame(NULL, &b, 1, 0, 0, last);
    assert(seen == previous);
    for (int i = 0; i < mockCount; ++i) assert(!pads[i].callback && !pads[i].running);
}

static int samples;
static uint64_t scaleToken;
static int32_t scaleCount, scalePath;
static float scalePressure;
static void measure(uint64_t token, int32_t count, int32_t path, float pressure, double uptime) {
    assert(uptime > 0 && (count == 0 || count == 1 || count == 2));
    if (count != 1) assert(path == 0 && isnan(pressure));
    ++samples;
    scaleToken = token;
    scaleCount = count;
    scalePath = path;
    scalePressure = pressure;
}

static void checkScale(void) {
    const uint64_t session = UINT64_C(0x100000007);
    ContactPrefix shortContact = {.phase = 4, .path = 17, .x = 0.3f, .y = 0.4f};
    assert(!KNScaleAvailable() && !KNSetScaleHandler(session, measure));
    assert(KNSetScaleHandler(0, NULL));
    assert(KNStartForDevice(42, capture, 3) == KNReady);
    // Missing symbol, no force sensor, or offline device. Gestures still work.
    assert(!KNScaleAvailable() && !KNSetScaleHandler(session, measure));
    mt.supportsForce = supportsForce;
    assert(!KNScaleAvailable() && !KNSetScaleHandler(session, measure));
    hasForce = true;
    pads[laptop].running = false;
    assert(!KNScaleAvailable() && !KNSetScaleHandler(session, measure));
    pads[laptop].running = true;
    assert(KNScaleAvailable());
    emit(laptop, &shortContact, 1);
    assert(!samples && contacts == 1 && tag == 17);
    emit(laptop, NULL, 0);

    // Use independent byte offsets and exactly enough bytes for one reading.
    _Alignas(8) unsigned char raw[56] = {0};
    int32_t phase = 3, path = 83;
    float x = 0.2f, y = 0.6f, other = 1.15f, pressure = 127.625f;
    memcpy(raw + 16, &path, 4);
    memcpy(raw + 20, &phase, 4);
    memcpy(raw + 32, &x, 4);
    memcpy(raw + 36, &y, 4);
    memcpy(raw + 48, &other, 4);
    memcpy(raw + 52, &pressure, 4);
    void *first = pads[laptop].token;
    assert(KNSetScaleHandler(session, measure));
    assert(pads[laptop].token == first && KNActiveDevices() == 7);
    emit(laptop, raw, 1);
    assert(samples == 1 && scaleToken == session && scaleCount == 1);
    assert(scalePath == path && scalePressure == pressure);
    assert(contacts == 1 && tag == path && lastX == x && lastY == y);
    phase = 4;
    memcpy(raw + 20, &phase, 4);
    assert(KNSetScaleHandler(session + 1, measure));
    emit(laptop, raw, 1);
    assert(samples == 2 && scaleToken == session + 1 && scalePressure == pressure);
    emit(laptop, NULL, 0);
    assert(samples == 3 && scaleCount == 0 && contacts == 0);

    // The mouse owns normal routing. The scale receives only real built-in
    // samples, including its release, without synthetic device-change events.
    emit(mouse, &shortContact, 1);
    emit(external, &shortContact, 1);
    emit(external, NULL, 0);
    assert(samples == 3 && tag == 17);
    int previous = seen;
    emit(laptop, raw, 1);
    emit(laptop, NULL, 0);
    assert(samples == 5 && scaleCount == 0 && seen == previous);
    emit(mouse, NULL, 0);
    assert(samples == 5);

    // Never use a contact stride or read past the prefix on invalid frames.
    emit(laptop, &shortContact, 2);
    assert(samples == 6 && scaleCount == 2 && contacts == 2);
    emit(laptop, NULL, 1);
    assert(samples == 7 && scaleCount == 2);
    shortContact.phase = 8;
    emit(laptop, &shortContact, 1);
    assert(samples == 8 && scaleCount == 2);
    shortContact.phase = 5;
    emit(laptop, &shortContact, 1);
    assert(samples == 9 && scaleCount == 0);
    shortContact.phase = 4;
    shortContact.x = NAN;
    emit(laptop, &shortContact, 1);
    assert(samples == 10 && scaleCount == 2 && contacts == 1);
    shortContact.x = x;
    const float malformed[] = {-0.01f, NAN, INFINITY, -INFINITY};
    for (int i = 0; i < 4; ++i) {
        memcpy(raw + 52, &malformed[i], 4);
        emit(laptop, raw, 1);
        assert(samples == 11 + i && scaleCount == 1 && isnan(scalePressure));
        assert(contacts == 1 && tag == path);
    }

    assert(KNSetScaleHandler(0, NULL));
    emit(laptop, &shortContact, 1);
    assert(samples == 14 && contacts == 1 && tag == 17);
    assert(KNSetScaleHandler(session + 2, measure));
    KNStop();
    assert(!KNScaleAvailable() && !routing.scale.handler);
    onFrame(pads[laptop].ref, &shortContact, 1, 0, 0, first);
    assert(samples == 14);
    assert(KNStart(42, capture) == KNReady);
    emit(laptop, &shortContact, 1);
    assert(samples == 14);
    assert(KNSetScaleHandler(session + 3, measure));
    previous = seen;
    onFrame(pads[laptop].ref, &shortContact, 1, 0, 0, first);
    assert(samples == 14 && seen == previous);
    // Replacing a registration on a now-unsupported pad retires the old one.
    hasForce = false;
    assert(!KNSetScaleHandler(session + 4, measure));
    emit(laptop, &shortContact, 1);
    assert(samples == 14);
    pads[laptop].available = false;
    hasForce = true;
    assert(KNStartForDevice(42, capture, 3) == KNReady);
    assert(!KNScaleAvailable() && !KNSetScaleHandler(session + 5, measure));
    KNStop();
    assert(KNSetScaleHandler(0, NULL));
}

static int packets;
static uint64_t forceToken;
static float forceValue;
static double forceTime;
static void captureForce(uint64_t token, float force, double uptime) {
    assert(uptime > 0 && uptime >= forceTime);
    ++packets;
    forceToken = token;
    forceValue = force;
    forceTime = uptime;
}

static void checkCentroids(void) {
    const uint64_t session = UINT64_C(0x200000009);
    Mock *m = &pads[laptop];
    assert(!KNForceAvailable() && KNSetForceHandler(0, NULL));
    assert(!KNSetForceHandler(session, captureForce));
    m->available = true;
    // Inject the ABI gate, independent of the test host's architecture or OS.
    for (int missing = 0; missing < 6; ++missing) {
        mt.forceABI = missing != 0;
        mt.observeForce = missing == 1 ? NULL : observeForce;
        mt.removeForce = missing == 2 ? NULL : removeForce;
        mt.supportsForce = missing == 3 ? NULL : supportsForce;
        hasForce = missing != 4;
        rejectForce = missing == 5;
        assert(KNStart(42, capture) == KNReady && KNRunning());
        assert(!m->force && !KNForceAvailable() && !KNSetForceHandler(session, captureForce));
        assert(KNScaleAvailable() == (missing != 3 && missing != 4));
        KNStop();
    }
    rejectForce = false;
    m->fail = true;
    assert(KNStart(42, capture) == KNStartFailed && !m->force && !KNForceAvailable());
    m->fail = false;
    m->available = false;
    assert(KNStartForDevice(42, capture, 3) == KNReady && !KNForceAvailable());
    m->available = true;
    assert(KNStartForDevice(42, capture, 3) == KNReady && KNForceAvailable());
    assert(m->force && !pads[external].force && !pads[mouse].force);
    ForceFrame callback = m->force;
    void *first = m->token;
    int before = seen, scaleBefore = samples;
    // Only read the force bytes after opt-in and device validation.
    _Alignas(8) unsigned char tiny[8] = {0};
    const void *unreadable = tiny;
    callback(m->ref, unreadable, first);
    assert(!packets);
    assert(KNSetForceHandler(session, captureForce));
    callback(pads[external].ref, unreadable, first);
    callback(m->ref, unreadable, pads[mouse].token);
    callback(m->ref, unreadable, NULL);
    assert(!packets);

    // Byte 32 in an independent raw centroid buffer, no active touches.
    _Alignas(8) unsigned char raw[36] = {0};
    float other = 173.0f;
    memcpy(raw + 28, &other, sizeof(other));
    const float valid[] = {0, 0, 14, -3, INT16_MIN, INT16_MAX};
    for (int i = 0; i < 6; ++i) {
        memcpy(raw + 32, &valid[i], sizeof(float));
        callback(m->ref, (const void *)raw, first);
        assert(packets == i + 1 && forceToken == session && forceValue == valid[i]);
    }
    assert(seen == before && samples == scaleBefore);
    assert(KNSetForceHandler(session + 1, captureForce));
    const float malformed[] = {NAN, INFINITY, -INFINITY, 32768, -32769};
    for (int i = 0; i < 5; ++i) {
        memcpy(raw + 32, &malformed[i], sizeof(float));
        callback(m->ref, (const void *)raw, first);
        assert(packets == i + 7 && forceToken == session + 1 && isnan(forceValue));
    }
    callback(m->ref, NULL, first);
    assert(packets == 12 && isnan(forceValue));

    // The device can emit force before a matching touch. Neither stream
    // consumes, suppresses or retags the other one's samples.
    ForcePrefix finger = {.contact = {.phase = 4, .path = 13, .x = 0.1f, .y = 0.8f},
                          .pressure = 92.5f};
    ForceCentroid point = {.force = 45};
    assert(KNSetScaleHandler(55, measure));
    callback(m->ref, &point, first);
    assert(packets == 13 && samples == scaleBefore && seen == before);
    emit(laptop, &finger, 1);
    assert(samples == scaleBefore + 1 && scaleToken == 55 && scalePressure == 92.5f);
    assert(contacts == 1 && tag == 13 && seen == before + 1);
    callback(m->ref, &point, first);
    assert(packets == 14 && forceValue == 45 && forceToken == session + 1);
    assert(KNSetForceHandler(0, NULL) && KNForceAvailable());
    callback(m->ref, unreadable, first);
    emit(laptop, NULL, 0);
    assert(packets == 14 && samples == scaleBefore + 2 && scaleCount == 0);
    assert(KNSetForceHandler(session + 2, captureForce));
    assert(KNSetScaleHandler(0, NULL));
    callback(m->ref, &point, first);
    assert(packets == 15 && scaleToken == 55 && forceToken == session + 2);

    assert(KNSetScaleHandler(56, measure));
    KNStop();
    assert(!routing.force.handler && !routing.scale.handler && !m->force);
    callback(m->ref, unreadable, first);
    assert(!KNForceAvailable() && packets == 15);
    assert(KNStart(42, capture) == KNReady && KNSetForceHandler(session + 3, captureForce));
    callback(m->ref, unreadable, first);
    assert(packets == 15);
    m->force(m->ref, &point, m->token);
    assert(packets == 16 && forceToken == session + 3);
    m->running = false;
    assert(!KNForceAvailable() && !KNSetForceHandler(session + 4, captureForce));
    m->force(m->ref, unreadable, m->token);
    assert(packets == 16);
    KNStop();
    assert(KNSetForceHandler(0, NULL));
}

int main(void) {
    installMocks();
    checkIdentification();
    checkSelection();
    checkFrames();
    checkPairs();
    checkArbitration();
    checkScale();
    checkCentroids();
    assert(!KNSetLight(0, 0.4f) && !KNSetLight(1, NAN));
    puts("PASS · native callback, device selection, concurrent surfaces, scale, force centroids and output guards");
}
