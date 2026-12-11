// Average the read-only AppleSMC PSTR sensor (whole Mac, watts) over a replay sample.
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

enum { SMCUserClientCall = 2, SMCReadKey = 5, SMCReadKeyInfo = 9 };

// Layout of an AppleSMC user-client request and response.
typedef struct {
    uint32_t key;
    struct { uint8_t major, minor, build, reserved; uint16_t release; } version;
    struct { uint16_t version, length; uint32_t cpu, gpu, mem; } limits;
    struct { uint32_t size, type; uint8_t attributes; } info;
    uint8_t result, status, command;
    uint32_t value;
    uint8_t bytes[32];
} SMCMessage;
_Static_assert(sizeof(SMCMessage) == 80, "AppleSMC request layout");

static int read_command(io_connect_t connection, SMCMessage *request, SMCMessage *reply) {
    size_t size = sizeof(*reply);
    memset(reply, 0, size);
    return IOConnectCallStructMethod(connection, SMCUserClientCall, request, sizeof(*request), reply, &size) == KERN_SUCCESS &&
           size == sizeof(*reply) && reply->result == 0;
}

int main(int argc, char **argv) {
    int samples = argc == 2 ? atoi(argv[1]) : 0;
    if (samples < 1) return 2;
    io_service_t smc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!smc) return 1;
    io_connect_t connection;
    kern_return_t status = IOServiceOpen(smc, mach_task_self(), 0, &connection);
    IOObjectRelease(smc);
    if (status != KERN_SUCCESS) return 1;
    SMCMessage request = {.key = 'PSTR', .command = SMCReadKeyInfo}, reply;
    int ok = read_command(connection, &request, &reply) && reply.info.size == sizeof(float) && reply.info.type == 'flt ';
    request.info.size = sizeof(float);
    request.command = SMCReadKey;
    double sum = 0;
    // Sample the middle of each second, including the last half-second of the test window.
    if (ok) usleep(500000);
    for (int i = 0; ok && i < samples; ++i) {
        ok = read_command(connection, &request, &reply);
        float watts;
        memcpy(&watts, reply.bytes, sizeof(watts));
        ok = ok && isfinite(watts) && watts > 0;
        sum += watts;
        if (ok && i + 1 < samples) sleep(1);
    }
    IOServiceClose(connection);
    if (!ok) return 1;
    printf("whole Mac %.2f W (PSTR, %d samples)\n", sum / samples, samples);
    return 0;
}
