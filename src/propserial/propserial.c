// propserial: clear the update counter of read-only (ro.*) system properties.
//
// bionic stores a prop_info serial as (value_len << 24) | counter. A property that init adds
// has counter 0; every __system_property_update (init's own overrides, resetprop -n) bumps it.
// A ro.* property should never be updated, so a nonzero counter shows it was rewritten.
// This walks each property area's trie and rewrites such serials to their freshly-added form.
// Values, layout and offsets are untouched, so processes holding prop_info pointers are fine.
//
// usage: propserial [-n] [area files...]   (default: every area under /dev/__properties__)
//        -n  dry run: list what would change
#include <dirent.h>
#include <fcntl.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#define PA_HEADER 128
#define PA_MAGIC 0x504f5250
#define PI_VALUE_MAX 92
#define LONG_FLAG (1u << 16)

struct trie { uint32_t namelen, prop, left, right, children; char name[]; };
struct pinfo { _Atomic uint32_t serial; char value[PI_VALUE_MAX]; char name[]; };

static int dry, changed, scanned;
static uint8_t *data;
static uint32_t data_size;

static int valid(uint32_t off, uint32_t len) { return off < data_size && len <= data_size - off; }

static void visit_prop(const char *file, uint32_t off) {
    if (!valid(off, sizeof(struct pinfo) + 1)) return;
    struct pinfo *pi = (struct pinfo *)(data + off);
    size_t nlen = strnlen(pi->name, data_size - off - sizeof(struct pinfo));
    if (strncmp(pi->name, "ro.", 3) != 0) return;
    scanned++;
    uint32_t s = atomic_load_explicit(&pi->serial, memory_order_relaxed);
    uint32_t want = (s & 0xff000000u) | (s & LONG_FLAG);
    if (s == want) return;
    if (!(s & LONG_FLAG) && (s >> 24) != strnlen(pi->value, PI_VALUE_MAX)) {
        fprintf(stderr, "skip %s: serial %#x does not match value length\n", pi->name, s);
        return;
    }
    printf("%s %s: %#x -> %#x\n", dry ? "would fix" : "fixed", pi->name, s, want);
    (void)nlen;
    (void)file;
    if (!dry) atomic_store_explicit(&pi->serial, want, memory_order_release);
    changed++;
}

static void walk(const char *file, uint32_t off, int depth) {
    if (depth > 64 || !valid(off, sizeof(struct trie))) return;
    struct trie *t = (struct trie *)(data + off);
    if (t->prop) visit_prop(file, t->prop);
    if (t->children) walk(file, t->children, depth + 1);
    if (t->left) walk(file, t->left, depth + 1);
    if (t->right) walk(file, t->right, depth + 1);
}

static void do_area(const char *path) {
    int fd = open(path, dry ? O_RDONLY : O_RDWR | O_CLOEXEC);
    if (fd < 0) { perror(path); return; }
    struct stat st;
    if (fstat(fd, &st) || st.st_size <= PA_HEADER) { close(fd); return; }
    uint8_t *m = mmap(NULL, st.st_size, dry ? PROT_READ : PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    close(fd);
    if (m == MAP_FAILED) { perror(path); return; }
    if (*(uint32_t *)(m + 8) == PA_MAGIC) {
        data = m + PA_HEADER;
        data_size = st.st_size - PA_HEADER;
        walk(path, 0, 0);
    }
    munmap(m, st.st_size);
}

static void do_dir(const char *dir) {
    DIR *d = opendir(dir);
    if (!d) return;
    struct dirent *e;
    char p[512];
    while ((e = readdir(d))) {
        if (e->d_name[0] == '.' || !strcmp(e->d_name, "properties_serial") ||
            !strcmp(e->d_name, "property_info"))
            continue;
        snprintf(p, sizeof(p), "%s/%s", dir, e->d_name);
        if (e->d_type == DT_DIR) { do_dir(p); continue; }
        do_area(p);
    }
    closedir(d);
}

int main(int argc, char **argv) {
    int i = 1;
    if (i < argc && !strcmp(argv[i], "-n")) { dry = 1; i++; }
    if (i == argc) do_dir("/dev/__properties__");
    for (; i < argc; i++) do_area(argv[i]);
    printf("%d ro props scanned, %d %s\n", scanned, changed, dry ? "to fix" : "fixed");
    return 0;
}
