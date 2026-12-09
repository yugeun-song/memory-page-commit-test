#if defined(__linux__)
#define _DEFAULT_SOURCE
#endif

#if defined(_WIN64)
#include <windows.h>
#include <psapi.h>
#pragma comment(lib, "psapi.lib")
#elif defined(__linux__)
#include <fcntl.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/types.h>
#include <unistd.h>
#else
#error "This project only supports x64 Windows and Linux."
#endif

#include <assert.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>

#define GIB_SIZE ((size_t)1024U * 1024U * 1024U)
#define KIB_SIZE ((size_t)1024U)
#define PAGE_SIZE_4KB ((size_t)4096U)

_Static_assert(sizeof(size_t) >= 8, "This program requires a 64-bit size_t.");
_Static_assert(PAGE_SIZE_4KB > 0 && (PAGE_SIZE_4KB & (PAGE_SIZE_4KB - 1U)) == 0,
               "PAGE_SIZE_4KB must be a non-zero power of two.");

static size_t gs_resource_size = GIB_SIZE * 4U;

static int parse_resource_size(const char *arg, size_t *out_size)
{
    assert(out_size != NULL);
    if (out_size == NULL || arg == NULL || arg[0] < '0' || arg[0] > '9') {
        return 0;
    }

    errno = 0;
    char *end = NULL;
    unsigned long long parsed = strtoull(arg, &end, 10);
    if (errno != 0 || end == arg || *end != '\0') {
        return 0;
    }

    /* Reject sizes near SIZE_MAX so the page-touch loop (i += PAGE_SIZE_4KB) cannot wrap around. */
    if (parsed == 0 || parsed > ((size_t)-1) - PAGE_SIZE_4KB) {
        return 0;
    }

    *out_size = (size_t)parsed;
    return 1;
}

static void print_error(const char *message)
{
    assert(message != NULL);
#if defined(_WIN64)
    fprintf(stderr, "[ERROR] %s (Win32 Error Code: %lu)\n", message, GetLastError());
#elif defined(__linux__)
    perror(message);
#else
#error "This project only supports x64 Windows and Linux."
#endif
}

static volatile unsigned char *allocate_pages(size_t size)
{
    assert(size > 0);
#if defined(_WIN64)
    return VirtualAlloc(NULL, size, MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE);
#elif defined(__linux__)
    void *pages = mmap(NULL, size, PROT_READ | PROT_WRITE,
                       MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (pages == MAP_FAILED) {
        return NULL;
    }

    return pages;
#else
#error "This project only supports x64 Windows and Linux."
#endif
}

static void free_pages(volatile unsigned char *mut_pages, size_t size)
{
    assert(mut_pages != NULL);
    assert(size > 0);
#if defined(_WIN64)
    if (VirtualFree((void *)mut_pages, 0, MEM_RELEASE) == 0) {
        print_error("VirtualFree");
        abort();
    }
#elif defined(__linux__)
    if (munmap((void *)mut_pages, size) != 0) {
        print_error("munmap");
        abort();
    }
#else
#error "This project only supports x64 Windows and Linux."
#endif
}

#if defined(__linux__)
static int read_smaps_rollup_gib(double *out_rss_gib, double *out_pss_gib)
{
    assert(out_rss_gib != NULL);
    assert(out_pss_gib != NULL);

    FILE *fp = fopen("/proc/self/smaps_rollup", "r");
    if (fp == NULL) {
        return 0;
    }

    char line[256];
    long rss_kib = -1;
    long pss_kib = -1;
    int at_line_start = 1;

    while (fgets(line, sizeof(line), fp) != NULL) {
        if (at_line_start != 0) {
            if (strncmp(line, "Rss:", 4) == 0) {
                if (sscanf(line + 4, "%ld", &rss_kib) != 1) {
                    rss_kib = -1;
                }
            } else if (strncmp(line, "Pss:", 4) == 0) {
                if (sscanf(line + 4, "%ld", &pss_kib) != 1) {
                    pss_kib = -1;
                }
            }
        }

        if (rss_kib >= 0 && pss_kib >= 0) {
            break;
        }

        at_line_start = (strchr(line, '\n') != NULL);
    }

    fclose(fp);

    if (rss_kib < 0 || pss_kib < 0) {
        return 0;
    }

    *out_rss_gib = ((double)rss_kib * (double)KIB_SIZE) / (double)GIB_SIZE;
    *out_pss_gib = ((double)pss_kib * (double)KIB_SIZE) / (double)GIB_SIZE;
    return 1;
}

static int read_statm_gib(double *out_rss_gib)
{
    assert(out_rss_gib != NULL);

    int fd = open("/proc/self/statm", O_RDONLY);
    if (fd == -1) {
        return 0;
    }

    char buffer[128];
    ssize_t count = read(fd, buffer, sizeof(buffer) - 1);
    close(fd);

    if (count <= 0) {
        return 0;
    }

    long rss_pages;
    buffer[count] = '\0';
    if (sscanf(buffer, "%*s %ld", &rss_pages) != 1 || rss_pages < 0) {
        return 0;
    }

    long page_size = sysconf(_SC_PAGESIZE);
    if (page_size <= 0) {
        return 0;
    }

    *out_rss_gib = ((double)rss_pages * (double)page_size) / (double)GIB_SIZE;
    return 1;
}
#endif

static void print_physical_memory_usage(const char *label)
{
    assert(label != NULL);
#if defined(_WIN64)
    PROCESS_MEMORY_COUNTERS counters;

    if (GetProcessMemoryInfo(GetCurrentProcess(), &counters, sizeof(counters)) == 0) {
        print_error("GetProcessMemoryInfo");
        abort();
    }

    printf("[%s] Physical Memory Usage (Working Set): %.4lf GB\n", label,
           (double)counters.WorkingSetSize / (double)GIB_SIZE);
#elif defined(__linux__)
    double rss_gib = 0.0;
    double pss_gib = 0.0;

    if (read_smaps_rollup_gib(&rss_gib, &pss_gib) != 0) {
        printf("[%s] Physical Memory Usage (RSS: %.4lf GB, PSS: %.4lf GB)\n",
               label, rss_gib, pss_gib);
    } else if (read_statm_gib(&rss_gib) != 0) {
        printf("[%s] Physical Memory Usage (RSS, statm fallback): %.4lf GB\n",
               label, rss_gib);
    } else {
        fprintf(stderr,
                "[ERROR] Failed to read physical memory usage from /proc/self/smaps_rollup and /proc/self/statm.\n");
        abort();
    }
#else
#error "This project only supports x64 Windows and Linux."
#endif /* defined(_WIN64) */
}

static void run_test(const char *test_name, int should_touch_pages)
{
    assert(test_name != NULL);
    assert(should_touch_pages == 0 || should_touch_pages == 1);
    if (test_name == NULL || (should_touch_pages != 0 && should_touch_pages != 1)) {
        return;
    }

    printf("\n--- Starting Test: %s ---\n", test_name);
    print_physical_memory_usage("Before Allocation");

    volatile unsigned char *large_data = allocate_pages(gs_resource_size);
    if (large_data == NULL) {
        print_error(test_name);
        exit(EXIT_FAILURE);
    }

    printf("[INFO] Successfully allocated %zu bytes (%.4lf GB) virtual memory.\n",
           gs_resource_size, (double)gs_resource_size / (double)GIB_SIZE);
    print_physical_memory_usage("After Allocation (Before Touch)");

    if (should_touch_pages == 1) {
        printf("[INFO] Touching all pages to force commit...\n");
        for (size_t i = 0; i < gs_resource_size; i += PAGE_SIZE_4KB) {
            large_data[i] = 0xAB; /* dummy access to force page faults and commit physical memory */
        }
        print_physical_memory_usage("After Touching Pages");
    }

    printf("[INFO] Sleeping for 2 seconds...\n");
#if defined(_WIN64)
    Sleep(2000);
#elif defined(__linux__)
    sleep(2);
#else
#error "This project only supports x64 Windows and Linux."
#endif

    free_pages(large_data, gs_resource_size);
    large_data = NULL;
    printf("[INFO] Memory released.\n");
    print_physical_memory_usage("After Free");
    printf("--- Test Finished ---\n");
}

int main(int argc, char *argv[])
{
    const char *program_name = (argc > 0 && argv[0] != NULL) ? argv[0] : "MemoryPageCommitTest";

    if (argc > 2) {
        fprintf(stderr, "Usage: %s [size_in_bytes]\n", program_name);
        return EXIT_FAILURE;
    }

    if (argc == 2) {
        if (parse_resource_size(argv[1], &gs_resource_size) == 0) {
            fprintf(stderr, "[ERROR] Invalid size in bytes: %s\nUsage: %s [size_in_bytes]\n",
                    argv[1], program_name);
            return EXIT_FAILURE;
        }
    }

    printf("Memory Paging Strategy Test (Win: VirtualAlloc vs Linux: mmap)\n");

    run_test("Lazy Allocation Test", 0);

    printf("\nPress Enter to start Force Commit Test...");
    fflush(stdout);
    getchar();

    run_test("Force Commit Test", 1);

    return 0;
}
