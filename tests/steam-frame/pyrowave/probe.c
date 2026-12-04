#include "pyrowave-frame.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <vulkan/vulkan.h>

int mlxr_pyrowave_benchmark(const char* width, const char* height, const char* frames);

int main(int argc, char** argv)
{
    setvbuf(stdout, NULL, _IONBF, 0);
    if (argc > 1 && (!strcmp(argv[argc - 1], "--compute") || !strcmp(argv[argc - 1], "--fragment"))) {
        if (setenv("MLXR_PYROWAVE_PATH", argv[--argc] + 2, 1) != 0) {
            perror("MLXR_PYROWAVE_PATH");
            return 2;
        }
    }
    if (argc != 1 && (argc != 5 || strcmp(argv[1], "--benchmark"))) {
        fprintf(stderr, "Usage: %s [--benchmark WIDTH HEIGHT FRAMES] [--compute|--fragment]\n", argv[0]);
        return 2;
    }
    // Exercise the player's Vulkan calling convention alongside the codec's
    // private volk tables. A symbol collision here would call a data pointer.
    uint32_t version = 0;
    if (vkEnumerateInstanceVersion(&version) != VK_SUCCESS) {
        fprintf(stderr, "FAIL Vulkan loader initialization\n");
        return 1;
    }
    if (argc == 5)
        return mlxr_pyrowave_benchmark(argv[2], argv[3], argv[4]);
    return mlxr_pyrowave_probe() == 0 ? 0 : 1;
}
