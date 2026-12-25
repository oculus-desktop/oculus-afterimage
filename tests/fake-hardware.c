/*
 * Stand-ins for the hardware oculus-afterimage drives, so its tests can run it without touching the real display or
 * console. Linked with --wrap, the program's own looks into /dev, /sys and /proc land under $FAKE_ROOT, and the libdrm
 * calls below replace the library's: one card with a lit CRTC and a dark one, whose dumb buffer is the card's file.
 */
#include <fcntl.h>
#include <pwd.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include <glib.h>
#include <xf86drm.h>
#include <xf86drmMode.h>

int fake_master_free = 0;
int fake_master_held = 0;
int fake_crtcs_shown = 0;
int fake_terminal_mode = -1;

static char *redirect (const char *path) {
    const char *root = g_getenv ("FAKE_ROOT");
    if (root != NULL && (g_str_has_prefix (path, "/dev/") || g_str_has_prefix (path, "/sys/")
                         || g_str_has_prefix (path, "/proc"))) {
        return g_strconcat (root, path, NULL);
    }

    return g_strdup (path);
}

/* libgcov is linked in too and creates its files through these, so the mode has to get through */
int __real_open64 (const char *path, int flags, ...);
static int open_redirected (const char *path, int flags, va_list args) {
    g_autofree char *to = redirect (path);
    mode_t mode = (flags & O_CREAT) ? va_arg (args, mode_t) : 0;
    return __real_open64 (to, flags, mode);
}

int __wrap_open64 (const char *path, int flags, ...) {
    va_list args;
    va_start (args, flags);
    int fd = open_redirected (path, flags, args);
    va_end (args);
    return fd;
}

int __wrap_open (const char *path, int flags, ...) {
    va_list args;
    va_start (args, flags);
    int fd = open_redirected (path, flags, args);
    va_end (args);
    return fd;
}

gboolean __real_g_file_test (const char *path, GFileTest test);
gboolean __wrap_g_file_test (const char *path, GFileTest test) {
    g_autofree char *to = redirect (path);
    return __real_g_file_test (to, test);
}

GDir *__real_g_dir_open (const char *path, guint flags, GError **error);
GDir *__wrap_g_dir_open (const char *path, guint flags, GError **error) {
    g_autofree char *to = redirect (path);
    return __real_g_dir_open (to, flags, error);
}

gboolean __real_g_file_get_contents (const char *path, char **contents, gsize *length, GError **error);
gboolean __wrap_g_file_get_contents (const char *path, char **contents, gsize *length, GError **error) {
    g_autofree char *to = redirect (path);
    return __real_g_file_get_contents (to, contents, length, error);
}

/* Only the console's KDSETMODE reaches here */
int __wrap_ioctl (int fd, unsigned long request, ...) {
    va_list args;
    va_start (args, request);
    if (request == 0x4B3A) {
        fake_terminal_mode = va_arg (args, int);
    }

    va_end (args);
    return 0;
}

/* A fake process is owned by whoever its "uid" file says */
static uid_t owner_of (const char *directory) {
    g_autofree char *file = g_build_filename (directory, "uid", NULL);
    g_autofree char *text = NULL;
    return __real_g_file_get_contents (file, &text, NULL, NULL) ? (uid_t) atoi (text) : 0;
}

int __real_stat64 (const char *path, struct stat64 *info);
int __wrap_stat64 (const char *path, struct stat64 *info) {
    g_autofree char *to = redirect (path);
    int result = __real_stat64 (to, info);
    if (result == 0 && g_str_has_prefix (path, "/proc/")) {
        info->st_uid = owner_of (to);
    }

    return result;
}

int __wrap_stat (const char *path, struct stat *info) {
    return __wrap_stat64 (path, (struct stat64 *) info);
}

struct passwd *__wrap_getpwnam (const char *name) {
    static struct passwd greetd = { .pw_name = (char *) "greetd", .pw_uid = 967 };
    return strcmp (name, "greetd") == 0 ? &greetd : NULL;
}

drmModeResPtr drmModeGetResources (int fd) {
    static uint32_t crtcs[] = { 10, 11 };
    static uint32_t connectors[] = { 20, 21 };
    drmModeResPtr resources = calloc (1, sizeof (drmModeRes));
    resources->count_crtcs = 2;
    resources->crtcs = crtcs;
    resources->count_connectors = 2;
    resources->connectors = connectors;
    return resources;
}

drmModeCrtcPtr drmModeGetCrtc (int fd, uint32_t id) {
    drmModeCrtcPtr crtc = calloc (1, sizeof (drmModeCrtc));
    crtc->crtc_id = id;
    crtc->buffer_id = id == 10 ? 40 : 0;
    crtc->mode_valid = id == 10;
    crtc->mode.hdisplay = 8;
    crtc->mode.vdisplay = 4;
    return crtc;
}

drmModeConnectorPtr drmModeGetConnector (int fd, uint32_t id) {
    drmModeConnectorPtr connector = calloc (1, sizeof (drmModeConnector));
    connector->connector_id = id;
    connector->encoder_id = id == 20 ? 30 : 0;
    return connector;
}

drmModeEncoderPtr drmModeGetEncoder (int fd, uint32_t id) {
    drmModeEncoderPtr encoder = calloc (1, sizeof (drmModeEncoder));
    encoder->encoder_id = id;
    encoder->crtc_id = 10;
    return encoder;
}

drmModeFBPtr drmModeGetFB (int fd, uint32_t id) {
    drmModeFBPtr fb = calloc (1, sizeof (drmModeFB));
    fb->width = 8;
    fb->height = 4;
    fb->pitch = 32;
    fb->bpp = 32;
    fb->handle = 7;
    return fb;
}

void drmModeFreeResources (drmModeResPtr p) { free (p); }
void drmModeFreeCrtc (drmModeCrtcPtr p) { free (p); }
void drmModeFreeConnector (drmModeConnectorPtr p) { free (p); }
void drmModeFreeEncoder (drmModeEncoderPtr p) { free (p); }
void drmModeFreeFB (drmModeFBPtr p) { free (p); }

int drmModeCreateDumbBuffer (int fd, uint32_t width, uint32_t height, uint32_t bpp, uint32_t flags,
                             uint32_t *handle, uint32_t *pitch, uint64_t *size) {
    *handle = 7;
    *pitch = width * 4;
    *size = (uint64_t) width * 4 * height;
    return ftruncate (fd, *size);
}

int drmModeMapDumbBuffer (int fd, uint32_t handle, uint64_t *offset) {
    *offset = 0;
    return 0;
}

int drmModeAddFB (int fd, uint32_t width, uint32_t height, uint8_t depth, uint8_t bpp, uint32_t pitch,
                  uint32_t handle, uint32_t *id) {
    *id = 50;
    return 0;
}

int drmModeSetCrtc (int fd, uint32_t crtc, uint32_t buffer, uint32_t x, uint32_t y, uint32_t *connectors, int count,
                    drmModeModeInfoPtr mode) {
    if (crtc == 10 && buffer == 50 && count == 1 && connectors[0] == 20) {
        fake_crtcs_shown++;
    }

    return 0;
}

int drmSetMaster (int fd) {
    if (!fake_master_free) {
        return -1;
    }

    fake_master_held++;
    return 0;
}

int drmDropMaster (int fd) {
    fake_master_held--;
    return 0;
}
