// A fake libnvidia-ml.so.1 for nix/test-nvml.sh: the functions of NVML that
// kwm uses (src/wm/widgets/nvml.zig), with one GPU "Fake GPU" at 145°C.
//
//   - FAKE_NVML_MODE is a file with the mode, which nvmlInit reads each
//     time: "ok", "init" (nvmlInit fails: NVML_ERROR_DRIVER_NOT_LOADED) or
//     "count" (nvmlDeviceGetCount fails: NVML_ERROR_UNKNOWN).
//   - FAKE_NVML_COUNTS is a directory. Each call adds one byte to a file
//     there: "init" (each nvmlInit), "open" (each nvmlInit that succeeds)
//     and "shutdown" (each nvmlShutdown). The size of a file is the number
//     of calls.

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define NVML_SUCCESS 0
#define NVML_ERROR_DRIVER_NOT_LOADED 9
#define NVML_ERROR_UNKNOWN 999

static char mode[16];

static void read_mode(void) {
    mode[0] = 0;
    const char *path = getenv("FAKE_NVML_MODE");
    FILE *f = path ? fopen(path, "r") : NULL;
    if (f) {
        if (!fgets(mode, sizeof mode, f)) mode[0] = 0;
        fclose(f);
    }
    mode[strcspn(mode, "\n")] = 0;
}

static void count(const char *name) {
    const char *dir = getenv("FAKE_NVML_COUNTS");
    if (!dir) return;
    char path[4096];
    snprintf(path, sizeof path, "%s/%s", dir, name);
    FILE *f = fopen(path, "a");
    if (f) {
        fputc('x', f);
        fclose(f);
    }
}

int nvmlInit_v2(void) {
    read_mode();
    count("init");
    if (strcmp(mode, "init") == 0) return NVML_ERROR_DRIVER_NOT_LOADED;
    count("open");
    return NVML_SUCCESS;
}

int nvmlShutdown(void) {
    count("shutdown");
    return NVML_SUCCESS;
}

int nvmlDeviceGetCount_v2(unsigned int *n) {
    if (strcmp(mode, "count") == 0) return NVML_ERROR_UNKNOWN;
    *n = 1;
    return NVML_SUCCESS;
}

int nvmlDeviceGetHandleByIndex_v2(unsigned int index, void **device) {
    (void)index;
    *device = (void *)1;
    return NVML_SUCCESS;
}

int nvmlDeviceGetTemperature(void *device, int sensor, unsigned int *celsius) {
    (void)device;
    (void)sensor;
    *celsius = 145;
    return NVML_SUCCESS;
}

int nvmlDeviceGetName(void *device, char *name, unsigned int length) {
    (void)device;
    snprintf(name, length, "Fake GPU");
    return NVML_SUCCESS;
}

const char *nvmlErrorString(int result) {
    return result == NVML_ERROR_DRIVER_NOT_LOADED ? "Driver Not Loaded" : "Unknown Error";
}
