#pragma once
#include <stdbool.h>
#include <stdint.h>

// Main-thread lifecycle. A callback runs off-main and must only enqueue work.
// The generation identifies frames from an old session.
typedef void (*KNHandler)(uint64_t generation, int32_t count, int32_t path,
                          float x, float y, double uptime);
// An optional trackpad-only callback for a validated two-contact frame.
// Invalid or extra contacts still use the ordinary cancellation path.
typedef void (*KNPairHandler)(uint64_t generation, int32_t first, float x, float y,
                              int32_t second, float x2, float y2, double uptime);
enum KNResult { KNReady, KNMissingAPI, KNNoPad, KNStartFailed };
enum KNDeviceMask { KNExternalTrackpad = 1, KNMagicMouse = 2, KNBuiltInTrackpad = 4 };

// Always try the built-in pad. extras is the bitwise OR of optional external
// device flags. KNReady means at least one device started, not necessarily all.
enum KNResult KNStart(uint64_t generation, KNHandler handler);
enum KNResult KNStartForDevice(uint64_t generation, KNHandler handler, int32_t extras);
enum KNResult KNStartWithPairs(uint64_t generation, KNHandler handler, int32_t extras, KNPairHandler pair, KNHandler mouse);
int32_t KNActiveDevices(void);
int32_t KNAvailableDevices(int32_t extras);
void KNStop(void);
bool KNRunning(void);

// Optional second consumer of the running built-in Force Touch trackpad.
// Call on the main thread. A NULL handler always clears the subscription.
// Callbacks only enqueue work. Reject queued samples from an old scale token.
// Count is 0 for lift, 1 for a contact, 2 for multiple/invalid contacts.
// Pressure is a raw device reading, or NAN when unavailable.
typedef void (*KNScaleHandler)(uint64_t token, int32_t count, int32_t path,
                               float pressure, double uptime);
bool KNScaleAvailable(void);
bool KNSetScaleHandler(uint64_t token, KNScaleHandler handler);

// Optional force-centroid stream from the built-in pad on verified systems.
// Includes zero and signed values, even during touches. NAN marks invalid data.
// The device may send a centroid before the same frame's contact callback.
// Main-thread lifecycle as above, with an independent subscription token.
// NULL always unsubscribes. KNStop clears both subscriptions.
typedef void (*KNForceHandler)(uint64_t token, float force, double uptime);
bool KNForceAvailable(void);
bool KNSetForceHandler(uint64_t token, KNForceHandler handler);

bool KNGetLight(uint32_t display, float *value);
bool KNSetLight(uint32_t display, float value);
