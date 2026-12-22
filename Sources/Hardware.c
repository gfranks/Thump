#include "Hardware.h"
#include <IOKit/IOKitLib.h>
#include <math.h>
#include <string.h>

typedef struct {
    uint32_t key;
    struct { uint8_t major, minor, build, reserved; uint16_t release; } version;
    struct { uint16_t version, length; uint32_t cpu, gpu, mem; } limits;
    struct { uint32_t size, type; uint8_t attributes; } info;
    uint8_t result, status, command;
    uint32_t index;
    uint8_t bytes[32];
} SMCParam;

enum { kReadBytes = 5, kReadIndex = 8, kReadInfo = 9 };

static io_connect_t connection(void) {
    static io_connect_t conn = 0;
    if (conn) return conn;
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!service) return 0;
    if (IOServiceOpen(service, mach_task_self(), 0, &conn) != KERN_SUCCESS) conn = 0;
    IOObjectRelease(service);
    return conn;
}

static bool call(SMCParam *in, SMCParam *out) {
    size_t size = sizeof *out;
    io_connect_t conn = connection();
    return conn && IOConnectCallStructMethod(conn, 2, in, sizeof *in, out, &size) == KERN_SUCCESS && out->result == 0;
}

static uint32_t code(const char *s) {
    return (uint32_t)(uint8_t)s[0] << 24 | (uint32_t)(uint8_t)s[1] << 16 | (uint32_t)(uint8_t)s[2] << 8 | (uint8_t)s[3];
}

bool smcRead(const char *key, double *value) {
    // A key's size and type never change, so remember them and halve the calls. Not thread-safe.
    static SMCParam cache[1024];
    SMCParam in = {0}, out = {0};
    if (strlen(key) != 4) return false;
    in.key = code(key);
    SMCParam *slot = &cache[(in.key * 2654435761u) >> 22], info = *slot;
    if (info.key != in.key) {
        in.command = kReadInfo;
        if (!call(&in, &info) || info.info.size == 0 || info.info.size > 32) return false;
        info.key = in.key;
        *slot = info;
    }
    in.info.size = info.info.size;
    in.command = kReadBytes;
    if (!call(&in, &out)) return false;

    uint32_t type = info.info.type, size = info.info.size;
    const uint8_t *b = out.bytes;
    if (type == code("flt ") && size == 4) {
        float f;
        memcpy(&f, b, 4);
        *value = f;
    } else if (type == code("ui8 ") || type == code("ui16") || type == code("ui32")) {
        uint32_t v = 0;
        for (uint32_t i = 0; i < size; i++) v = v << 8 | b[i];
        *value = v;
    } else if (type == code("fpe2") && size == 2) {
        *value = (b[0] << 8 | b[1]) / 4.0;
    } else if (type == code("sp78") && size == 2) {
        *value = (int16_t)(b[0] << 8 | b[1]) / 256.0;
    } else {
        return false;
    }
    return isfinite(*value);
}

uint32_t smcKeyCount(void) {
    double n;
    return smcRead("#KEY", &n) ? (uint32_t)n : 0;
}

bool smcKeyAtIndex(uint32_t index, char *out) {
    SMCParam in = {0}, result = {0};
    in.command = kReadIndex;
    in.index = index;
    if (!call(&in, &result)) return false;
    for (int i = 0; i < 4; i++) out[i] = (char)(result.key >> (24 - 8 * i));
    out[4] = 0;
    return true;
}
