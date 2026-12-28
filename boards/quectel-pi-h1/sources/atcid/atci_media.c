/*
 * atci_media - C-only helper for atcid HEADSET/CAMERA factory commands.
 * Modes: "camera" (V4L2 + xdg-shell preview) and "headset" (jack + PipeWire).
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <grp.h>
#include <limits.h>
#include <linux/input.h>
#include <linux/videodev2.h>
#include <poll.h>
#include <pwd.h>
#include <signal.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include <wayland-client.h>
#include "xdg-shell-client-protocol.h"

#define VIDEO_DEV "/dev/video10"
#define CAM_W 1280
#define CAM_H 720
#define CAM_BUFS 4
#define REC_PATH "/tmp/atci_headset_rec.wav"

static volatile sig_atomic_t g_stop;

static void on_signal(int sig)
{
    (void)sig;
    g_stop = 1;
}

static void media_log(const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    vfprintf(stderr, fmt, ap);
    fputc('\n', stderr);
    fflush(stderr);
    va_end(ap);
}

static long long now_ms(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (long long)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

static int all_digits(const char *s)
{
    if (!*s)
        return 0;
    for (; *s; s++)
        if (*s < '0' || *s > '9')
            return 0;
    return 1;
}

static int path_exists(const char *path)
{
    return access(path, F_OK) == 0;
}

/* Find an active /run/user/<uid> session socket, preferring a graphical one. */
static int find_session_dir(const char *sock, const char *prefer,
                            char *out, size_t outsz,
                            uid_t *uid_out, gid_t *gid_out)
{
    DIR *d = opendir("/run/user");
    if (!d)
        return -1;
    char first[320] = "";
    char best[320] = "";
    uid_t first_uid = 0, best_uid = 0;
    gid_t first_gid = 0, best_gid = 0;
    struct dirent *de;

    while ((de = readdir(d)) != NULL) {
        if (!all_digits(de->d_name))
            continue;
        char dir[320], spath[512], ppath[512];
        snprintf(dir, sizeof(dir), "/run/user/%s", de->d_name);
        struct stat st;
        if (stat(dir, &st) != 0 || !S_ISDIR(st.st_mode))
            continue;
        snprintf(spath, sizeof(spath), "%s/%s", dir, sock);
        if (!path_exists(spath))
            continue;
        snprintf(ppath, sizeof(ppath), "%s/%s", dir, prefer);
        if (first[0] == '\0') {
            snprintf(first, sizeof(first), "%s", dir);
            first_uid = st.st_uid;
            first_gid = st.st_gid;
        }
        if (path_exists(ppath)) {
            snprintf(best, sizeof(best), "%s", dir);
            best_uid = st.st_uid;
            best_gid = st.st_gid;
            break;
        }
    }
    closedir(d);
    if (best[0]) {
        snprintf(out, outsz, "%s", best);
        if (uid_out)
            *uid_out = best_uid;
        if (gid_out)
            *gid_out = best_gid;
        return 0;
    }
    if (first[0]) {
        snprintf(out, outsz, "%s", first);
        if (uid_out)
            *uid_out = first_uid;
        if (gid_out)
            *gid_out = first_gid;
        return 0;
    }
    return -1;
}

/* ----------------------------- camera mode ----------------------------- */

struct v4l2_state {
    int fd;
    unsigned count;
    void *planes[CAM_BUFS];
    size_t lens[CAM_BUFS];
    int streaming;
    int width;
    int height;
    size_t stride;
};

static int v4l2_open_stream(struct v4l2_state *st)
{
    memset(st, 0, sizeof(*st));
    st->fd = -1;
    st->width = CAM_W;
    st->height = CAM_H;

    st->fd = open(VIDEO_DEV, O_RDWR | O_NONBLOCK);
    if (st->fd < 0) {
        media_log("[CAMERA] open %s failed: %s", VIDEO_DEV, strerror(errno));
        return -1;
    }

    struct v4l2_format fmt;
    memset(&fmt, 0, sizeof(fmt));
    fmt.type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
    fmt.fmt.pix.width = CAM_W;
    fmt.fmt.pix.height = CAM_H;
    fmt.fmt.pix.pixelformat = V4L2_PIX_FMT_NV12;
    fmt.fmt.pix.field = V4L2_FIELD_NONE;
    if (ioctl(st->fd, VIDIOC_S_FMT, &fmt) < 0) {
        media_log("[CAMERA] VIDIOC_S_FMT failed: %s", strerror(errno));
        return -1;
    }
    if (fmt.fmt.pix.pixelformat != V4L2_PIX_FMT_NV12 ||
        (int)fmt.fmt.pix.width != CAM_W || (int)fmt.fmt.pix.height != CAM_H) {
        media_log("[CAMERA] unsupported format %c%c%c%c %ux%u",
                  (fmt.fmt.pix.pixelformat >> 0) & 0xff,
                  (fmt.fmt.pix.pixelformat >> 8) & 0xff,
                  (fmt.fmt.pix.pixelformat >> 16) & 0xff,
                  (fmt.fmt.pix.pixelformat >> 24) & 0xff,
                  fmt.fmt.pix.width, fmt.fmt.pix.height);
        return -1;
    }
    st->stride = fmt.fmt.pix.bytesperline ? fmt.fmt.pix.bytesperline : CAM_W;
    if (st->stride < (size_t)CAM_W) {
        media_log("[CAMERA] bad stride %zu", st->stride);
        return -1;
    }

    struct v4l2_requestbuffers req;
    memset(&req, 0, sizeof(req));
    req.count = CAM_BUFS;
    req.type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
    req.memory = V4L2_MEMORY_MMAP;
    if (ioctl(st->fd, VIDIOC_REQBUFS, &req) < 0) {
        media_log("[CAMERA] VIDIOC_REQBUFS failed: %s", strerror(errno));
        return -1;
    }
    if (req.count == 0 || req.count > CAM_BUFS) {
        media_log("[CAMERA] unexpected buffer count %u", req.count);
        return -1;
    }
    st->count = req.count;

    for (unsigned i = 0; i < st->count; i++) {
        struct v4l2_buffer b;
        memset(&b, 0, sizeof(b));
        b.type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
        b.memory = V4L2_MEMORY_MMAP;
        b.index = i;
        if (ioctl(st->fd, VIDIOC_QUERYBUF, &b) < 0) {
            media_log("[CAMERA] VIDIOC_QUERYBUF %u failed: %s", i,
                      strerror(errno));
            return -1;
        }
        st->lens[i] = b.length;
        st->planes[i] = mmap(NULL, b.length, PROT_READ | PROT_WRITE,
                             MAP_SHARED, st->fd, b.m.offset);
        if (st->planes[i] == MAP_FAILED) {
            st->planes[i] = NULL;
            media_log("[CAMERA] mmap %u failed: %s", i, strerror(errno));
            return -1;
        }
    }

    for (unsigned i = 0; i < st->count; i++) {
        struct v4l2_buffer b;
        memset(&b, 0, sizeof(b));
        b.type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
        b.memory = V4L2_MEMORY_MMAP;
        b.index = i;
        if (ioctl(st->fd, VIDIOC_QBUF, &b) < 0) {
            media_log("[CAMERA] VIDIOC_QBUF %u failed: %s", i,
                      strerror(errno));
            return -1;
        }
    }
    enum v4l2_buf_type type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
    if (ioctl(st->fd, VIDIOC_STREAMON, &type) < 0) {
        media_log("[CAMERA] VIDIOC_STREAMON failed: %s", strerror(errno));
        return -1;
    }
    st->streaming = 1;
    media_log("[CAMERA] V4L2 %s NV12 %dx%d stride=%zu buffers=%u",
              VIDEO_DEV, CAM_W, CAM_H, st->stride, st->count);
    return 0;
}

static void v4l2_close_stream(struct v4l2_state *st)
{
    if (st->fd >= 0) {
        if (st->streaming) {
            enum v4l2_buf_type type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
            ioctl(st->fd, VIDIOC_STREAMOFF, &type);
            st->streaming = 0;
        }
        for (unsigned i = 0; i < st->count; i++) {
            if (st->planes[i])
                munmap(st->planes[i], st->lens[i]);
            st->planes[i] = NULL;
        }
        struct v4l2_requestbuffers req;
        memset(&req, 0, sizeof(req));
        req.count = 0;
        req.type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
        req.memory = V4L2_MEMORY_MMAP;
        ioctl(st->fd, VIDIOC_REQBUFS, &req);
        close(st->fd);
        st->fd = -1;
    }
}

struct shm_buf {
    struct wl_buffer *buffer;
    void *data;
    size_t size;
    int busy;
};

struct wayland_state {
    struct wl_display *display;
    struct wl_registry *registry;
    struct wl_compositor *compositor;
    struct wl_shm *shm;
    struct xdg_wm_base *wm_base;
    struct wl_surface *surface;
    struct xdg_surface *xdg_surface;
    struct xdg_toplevel *toplevel;
    struct shm_buf bufs[2];
    int configured;
    int closed;
};

static void shm_buffer_release(void *data, struct wl_buffer *buffer)
{
    (void)buffer;
    struct shm_buf *b = data;
    b->busy = 0;
}

static const struct wl_buffer_listener shm_buffer_listener = {
    .release = shm_buffer_release,
};

static void wm_base_ping(void *data, struct xdg_wm_base *wm, uint32_t serial)
{
    (void)data;
    xdg_wm_base_pong(wm, serial);
}

static const struct xdg_wm_base_listener wm_base_listener = {
    .ping = wm_base_ping,
};

static void registry_handle_global(void *data, struct wl_registry *registry,
                                   uint32_t name, const char *interface,
                                   uint32_t version)
{
    struct wayland_state *ws = data;
    (void)version;
    if (strcmp(interface, wl_compositor_interface.name) == 0) {
        ws->compositor = wl_registry_bind(registry, name,
                                          &wl_compositor_interface, 1);
    } else if (strcmp(interface, wl_shm_interface.name) == 0) {
        ws->shm = wl_registry_bind(registry, name, &wl_shm_interface, 1);
    } else if (strcmp(interface, xdg_wm_base_interface.name) == 0) {
        ws->wm_base = wl_registry_bind(registry, name,
                                       &xdg_wm_base_interface, 1);
        xdg_wm_base_add_listener(ws->wm_base, &wm_base_listener, ws);
    }
}

static void registry_handle_global_remove(void *data, struct wl_registry *reg,
                                          uint32_t name)
{
    (void)data;
    (void)reg;
    (void)name;
}

static const struct wl_registry_listener registry_listener = {
    .global = registry_handle_global,
    .global_remove = registry_handle_global_remove,
};

static void xdg_surface_handle_configure(void *data,
                                         struct xdg_surface *xdg_surface,
                                         uint32_t serial)
{
    struct wayland_state *ws = data;
    xdg_surface_ack_configure(xdg_surface, serial);
    ws->configured = 1;
}

static const struct xdg_surface_listener xdg_surface_listener = {
    .configure = xdg_surface_handle_configure,
};

static void toplevel_handle_configure(void *data,
                                      struct xdg_toplevel *toplevel,
                                      int32_t width, int32_t height,
                                      struct wl_array *states)
{
    (void)data;
    (void)toplevel;
    (void)width;
    (void)height;
    (void)states;
}

static void toplevel_handle_close(void *data, struct xdg_toplevel *toplevel)
{
    (void)toplevel;
    struct wayland_state *ws = data;
    ws->closed = 1;
}

static const struct xdg_toplevel_listener toplevel_listener = {
    .configure = toplevel_handle_configure,
    .close = toplevel_handle_close,
};

static int create_shm_buffer(struct wl_shm *shm, int w, int h,
                             struct shm_buf *out)
{
    int stride = w * 4;
    size_t size = (size_t)stride * (size_t)h;
    int fd = memfd_create("atci-media-shm", MFD_CLOEXEC);
    if (fd < 0) {
        media_log("[CAMERA] memfd_create failed: %s", strerror(errno));
        return -1;
    }
    if (ftruncate(fd, (off_t)size) < 0) {
        media_log("[CAMERA] ftruncate failed: %s", strerror(errno));
        close(fd);
        return -1;
    }
    void *data = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (data == MAP_FAILED) {
        media_log("[CAMERA] shm mmap failed: %s", strerror(errno));
        close(fd);
        return -1;
    }
    struct wl_shm_pool *pool = wl_shm_create_pool(shm, fd, (int)size);
    struct wl_buffer *buffer = wl_shm_pool_create_buffer(
        pool, 0, w, h, stride, WL_SHM_FORMAT_XRGB8888);
    wl_shm_pool_destroy(pool);
    close(fd);
    if (!buffer) {
        media_log("[CAMERA] wl_shm buffer creation failed");
        munmap(data, size);
        return -1;
    }
    memset(out, 0, sizeof(*out));
    out->buffer = buffer;
    out->data = data;
    out->size = size;
    out->busy = 0;
    wl_buffer_add_listener(buffer, &shm_buffer_listener, out);
    return 0;
}

static void wayland_cleanup(struct wayland_state *ws)
{
    for (int i = 0; i < 2; i++) {
        if (ws->bufs[i].buffer)
            wl_buffer_destroy(ws->bufs[i].buffer);
        if (ws->bufs[i].data)
            munmap(ws->bufs[i].data, ws->bufs[i].size);
    }
    if (ws->toplevel)
        xdg_toplevel_destroy(ws->toplevel);
    if (ws->xdg_surface)
        xdg_surface_destroy(ws->xdg_surface);
    if (ws->surface)
        wl_surface_destroy(ws->surface);
    if (ws->wm_base)
        xdg_wm_base_destroy(ws->wm_base);
    if (ws->shm)
        wl_shm_destroy(ws->shm);
    if (ws->compositor)
        wl_compositor_destroy(ws->compositor);
    if (ws->registry)
        wl_registry_destroy(ws->registry);
    if (ws->display) {
        wl_display_flush(ws->display);
        wl_display_disconnect(ws->display);
    }
}

static int wayland_init(struct wayland_state *ws)
{
    memset(ws, 0, sizeof(*ws));
    ws->display = wl_display_connect(NULL);
    if (!ws->display) {
        media_log("[CAMERA] wl_display_connect failed");
        return -1;
    }
    ws->registry = wl_display_get_registry(ws->display);
    wl_registry_add_listener(ws->registry, &registry_listener, ws);
    if (wl_display_roundtrip(ws->display) < 0) {
        media_log("[CAMERA] Wayland registry roundtrip failed");
        return -1;
    }
    if (!ws->compositor || !ws->shm || !ws->wm_base) {
        media_log("[CAMERA] missing Wayland globals: compositor=%p shm=%p "
                  "xdg_wm_base=%p", (void *)ws->compositor, (void *)ws->shm,
                  (void *)ws->wm_base);
        return -1;
    }
    ws->surface = wl_compositor_create_surface(ws->compositor);
    ws->xdg_surface = xdg_wm_base_get_xdg_surface(ws->wm_base, ws->surface);
    xdg_surface_add_listener(ws->xdg_surface, &xdg_surface_listener, ws);
    ws->toplevel = xdg_surface_get_toplevel(ws->xdg_surface);
    xdg_toplevel_add_listener(ws->toplevel, &toplevel_listener, ws);
    xdg_toplevel_set_title(ws->toplevel, "Camera Preview");
    xdg_toplevel_set_app_id(ws->toplevel, "atci-media");
    xdg_toplevel_set_min_size(ws->toplevel, CAM_W, CAM_H);
    xdg_toplevel_set_max_size(ws->toplevel, CAM_W, CAM_H);
    wl_surface_commit(ws->surface);
    wl_display_flush(ws->display);

    while (!ws->configured && !ws->closed && !g_stop) {
        struct pollfd pfd;
        pfd.fd = wl_display_get_fd(ws->display);
        pfd.events = POLLIN;
        pfd.revents = 0;
        int pr = poll(&pfd, 1, 100);
        if (pr < 0) {
            if (errno == EINTR)
                continue;
            break;
        }
        if (pr > 0 && (pfd.revents & POLLIN)) {
            if (wl_display_dispatch(ws->display) < 0) {
                media_log("[CAMERA] Wayland dispatch failed while waiting "
                          "for configure");
                return -1;
            }
        }
    }
    if (!ws->configured) {
        media_log("[CAMERA] xdg_surface not configured");
        return -1;
    }
    if (create_shm_buffer(ws->shm, CAM_W, CAM_H, &ws->bufs[0]) != 0)
        return -1;
    if (create_shm_buffer(ws->shm, CAM_W, CAM_H, &ws->bufs[1]) != 0)
        return -1;
    media_log("[CAMERA] Wayland xdg-shell window ready");
    return 0;
}

static void convert_nv12_to_xrgb(const uint8_t *src, size_t src_len,
                                 int w, int h, size_t stride, uint32_t *dst)
{
    size_t need = stride * (size_t)h + stride * (size_t)(h / 2);
    if (need > src_len) {
        media_log("[CAMERA] short V4L2 buffer %zu < %zu", src_len, need);
        return;
    }
    const uint8_t *uv = src + stride * (size_t)h;
    for (int row = 0; row < h; row++) {
        const uint8_t *yrow = src + stride * (size_t)row;
        const uint8_t *uvrow = uv + stride * (size_t)(row / 2);
        uint32_t *drow = dst + (size_t)row * (size_t)w;
        for (int col = 0; col < w; col++) {
            int y = yrow[col];
            int u = uvrow[(col & ~1)];
            int v = uvrow[(col & ~1) + 1];
            int c = y - 16;
            int d = u - 128;
            int e = v - 128;
            if (c < 0)
                c = 0;
            int r = (298 * c + 409 * e + 128) >> 8;
            int g = (298 * c - 100 * d - 208 * e + 128) >> 8;
            int b = (298 * c + 516 * d + 128) >> 8;
            if (r < 0) r = 0; else if (r > 255) r = 255;
            if (g < 0) g = 0; else if (g > 255) g = 255;
            if (b < 0) b = 0; else if (b > 255) b = 255;
            drow[col] = 0xFF000000u | ((uint32_t)r << 16) |
                        ((uint32_t)g << 8) | (uint32_t)b;
        }
    }
}

static int camera_main(void)
{
    char session[PATH_MAX];
    if (find_session_dir("wayland-0", "pipewire-0", session,
                         sizeof(session), NULL, NULL) != 0) {
        media_log("[CAMERA] no active Wayland session under /run/user");
        return 1;
    }
    setenv("XDG_RUNTIME_DIR", session, 1);
    setenv("WAYLAND_DISPLAY", "wayland-0", 1);
    unsetenv("WAYLAND_SOCKET");
    media_log("[CAMERA] session %s display wayland-0", session);

    struct v4l2_state vs;
    if (v4l2_open_stream(&vs) != 0) {
        v4l2_close_stream(&vs);
        return 1;
    }
    struct wayland_state ws;
    if (wayland_init(&ws) != 0) {
        wayland_cleanup(&ws);
        v4l2_close_stream(&vs);
        return 1;
    }

    int next = 0;
    int ret = 0;
    while (!g_stop && !ws.closed) {
        if (wl_display_dispatch_pending(ws.display) < 0) {
            media_log("[CAMERA] Wayland dispatch pending failed");
            ret = 1;
            break;
        }
        if (wl_display_flush(ws.display) < 0 && errno != EAGAIN) {
            media_log("[CAMERA] Wayland flush failed: %s", strerror(errno));
            ret = 1;
            break;
        }
        struct pollfd fds[2];
        fds[0].fd = vs.fd;
        fds[0].events = POLLIN;
        fds[0].revents = 0;
        fds[1].fd = wl_display_get_fd(ws.display);
        fds[1].events = POLLIN;
        fds[1].revents = 0;
        int pr = poll(fds, 2, 200);
        if (pr < 0) {
            if (errno == EINTR)
                continue;
            media_log("[CAMERA] poll failed: %s", strerror(errno));
            ret = 1;
            break;
        }
        if (fds[1].revents & POLLIN) {
            if (wl_display_dispatch(ws.display) < 0) {
                media_log("[CAMERA] Wayland dispatch failed");
                ret = 1;
                break;
            }
        }
        if (fds[1].revents & (POLLERR | POLLHUP)) {
            media_log("[CAMERA] Wayland connection closed");
            ret = 1;
            break;
        }
        if (ws.closed || g_stop)
            break;
        if (!(fds[0].revents & POLLIN))
            continue;
        if (ws.bufs[0].busy && ws.bufs[1].busy)
            continue;
        if (ws.bufs[next].busy)
            next ^= 1;
        if (ws.bufs[next].busy) {
            next ^= 1;
            continue;
        }
        struct v4l2_buffer vb;
        memset(&vb, 0, sizeof(vb));
        vb.type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
        vb.memory = V4L2_MEMORY_MMAP;
        if (ioctl(vs.fd, VIDIOC_DQBUF, &vb) < 0) {
            if (errno == EAGAIN)
                continue;
            media_log("[CAMERA] VIDIOC_DQBUF failed: %s", strerror(errno));
            ret = 1;
            break;
        }
        if (vb.index >= vs.count) {
            media_log("[CAMERA] bad buffer index %u", vb.index);
            ret = 1;
            break;
        }
        convert_nv12_to_xrgb(vs.planes[vb.index], vs.lens[vb.index],
                             CAM_W, CAM_H, vs.stride,
                             ws.bufs[next].data);
        if (ioctl(vs.fd, VIDIOC_QBUF, &vb) < 0) {
            media_log("[CAMERA] VIDIOC_QBUF failed: %s", strerror(errno));
            ret = 1;
            break;
        }
        struct shm_buf *sb = &ws.bufs[next];
        wl_surface_attach(ws.surface, sb->buffer, 0, 0);
        wl_surface_damage(ws.surface, 0, 0, CAM_W, CAM_H);
        wl_surface_commit(ws.surface);
        sb->busy = 1;
        next ^= 1;
    }
    media_log("[CAMERA] stopping (signal=%d closed=%d)", (int)g_stop,
              ws.closed);
    wayland_cleanup(&ws);
    v4l2_close_stream(&vs);
    return ret;
}

/* ----------------------------- headset mode ---------------------------- */

static int bit_set(const unsigned long *bits, unsigned int idx)
{
    return (bits[idx / (8 * sizeof(unsigned long))] >>
            (idx % (8 * sizeof(unsigned long)))) & 1UL;
}

/* Returns 1 plugged, 0 unplugged, -1 unknown. */
static int check_headset_jack(void)
{
    int found = 0;
    int valid = 0;
    int plugged = 0;
    for (int i = 0; i < 64; i++) {
        char path[64], name[256];
        snprintf(path, sizeof(path), "/dev/input/event%d", i);
        int fd = open(path, O_RDONLY | O_NONBLOCK);
        if (fd < 0)
            continue;
        memset(name, 0, sizeof(name));
        if (ioctl(fd, EVIOCGNAME(sizeof(name) - 1), name) < 0) {
            close(fd);
            continue;
        }
        if (!strcasestr(name, "headset jack")) {
            close(fd);
            continue;
        }
        found = 1;
        unsigned long sw[8];
        memset(sw, 0, sizeof(sw));
        if (ioctl(fd, EVIOCGSW(sizeof(sw)), sw) < 0) {
            media_log("[HEADSET] WARN %s EVIOCGSW failed: %s", path,
                      strerror(errno));
            close(fd);
            continue;
        }
        valid = 1;
        int hp = bit_set(sw, SW_HEADPHONE_INSERT);
        int mic = bit_set(sw, SW_MICROPHONE_INSERT);
        media_log("[HEADSET] jack %s (%s) headphone=%d mic=%d",
                  path, name, hp, mic);
        /* A 4-pole headset can be classified as HEADPHONE with mic=0. */
        if (hp || mic)
            plugged = 1;
        close(fd);
    }
    if (!found || !valid)
        return -1;
    return plugged;
}

static int switch_user(uid_t uid, gid_t gid, const char *home,
                       const char *runtime)
{
    if (runtime)
        setenv("XDG_RUNTIME_DIR", runtime, 1);
    if (home && *home)
        setenv("HOME", home, 1);
    if (geteuid() == 0) {
        if (setgroups(0, NULL) != 0)
            return -1;
        if (setgid(gid) != 0)
            return -1;
        if (setuid(uid) != 0)
            return -1;
    }
    return 0;
}

static int run_user_capture(uid_t uid, gid_t gid, const char *home,
                            const char *runtime, char *const argv[],
                            char **out, size_t *out_len)
{
    int pfd[2];
    *out = NULL;
    *out_len = 0;
    if (pipe(pfd) != 0) {
        media_log("[HEADSET] pipe failed: %s", strerror(errno));
        return -1;
    }
    pid_t pid = fork();
    if (pid < 0) {
        media_log("[HEADSET] fork failed: %s", strerror(errno));
        close(pfd[0]);
        close(pfd[1]);
        return -1;
    }
    if (pid == 0) {
        close(pfd[0]);
        dup2(pfd[1], STDOUT_FILENO);
        if (pfd[1] > 2)
            close(pfd[1]);
        if (switch_user(uid, gid, home, runtime) != 0)
            _exit(126);
        execvp(argv[0], argv);
        _exit(127);
    }
    close(pfd[1]);
    size_t cap = 8192, len = 0;
    char *buf = malloc(cap);
    if (!buf) {
        close(pfd[0]);
        while (waitpid(pid, NULL, 0) < 0 && errno == EINTR)
            ;
        return -1;
    }
    for (;;) {
        if (len + 4096 + 1 > cap) {
            cap *= 2;
            char *nb = realloc(buf, cap);
            if (!nb)
                break;
            buf = nb;
        }
        ssize_t n = read(pfd[0], buf + len, cap - len - 1);
        if (n < 0) {
            if (errno == EINTR)
                continue;
            break;
        }
        if (n == 0)
            break;
        len += (size_t)n;
        if (cap > 1024 * 1024)
            break;
    }
    buf[len] = '\0';
    close(pfd[0]);
    int status = 0;
    pid_t w;
    do {
        w = waitpid(pid, &status, 0);
    } while (w < 0 && errno == EINTR);
    *out = buf;
    *out_len = len;
    if (w != pid)
        return -1;
    return (WIFEXITED(status) && WEXITSTATUS(status) == 0) ? 0 : -1;
}

/* Run a program as the session user. Returns 0 ok, 1 killed/interrupted, -1 error. */
static int run_user_program(uid_t uid, gid_t gid, const char *home,
                            const char *runtime, char *const argv[],
                            int timeout_sec)
{
    pid_t pid = fork();
    if (pid < 0) {
        media_log("[HEADSET] fork failed: %s", strerror(errno));
        return -1;
    }
    if (pid == 0) {
        setpgid(0, 0);
        if (switch_user(uid, gid, home, runtime) != 0)
            _exit(126);
        execvp(argv[0], argv);
        _exit(127);
    }
    setpgid(pid, pid);
    long long start = now_ms();
    long long kill_at = 0;
    int stage = 0;
    int interrupted = 0;
    int timed_out = 0;

    for (;;) {
        int status = 0;
        pid_t w = waitpid(pid, &status, WNOHANG);
        if (w == pid) {
            if (timed_out || interrupted)
                return 1;
            return (WIFEXITED(status) && WEXITSTATUS(status) == 0) ? 0 : -1;
        }
        if (w < 0 && errno != EINTR) {
            media_log("[HEADSET] waitpid failed: %s", strerror(errno));
            return -1;
        }
        long long now = now_ms();
        if (stage == 0) {
            if (g_stop || (timeout_sec > 0 &&
                           now - start >= (long long)timeout_sec * 1000)) {
                if (g_stop)
                    interrupted = 1;
                else
                    timed_out = 1;
                kill(-pid, SIGINT);
                kill(pid, SIGINT);
                kill_at = now;
                stage = 1;
            }
        } else if (stage == 1 && now - kill_at >= 1000) {
            kill(-pid, SIGTERM);
            kill(pid, SIGTERM);
            kill_at = now;
            stage = 2;
        } else if (stage == 2 && now - kill_at >= 1000) {
            kill(-pid, SIGKILL);
            kill(pid, SIGKILL);
            kill_at = now;
            stage = 3;
        } else if (stage == 3 && now - kill_at >= 1000) {
            while (waitpid(pid, NULL, 0) < 0 && errno == EINTR)
                ;
            return -1;
        }
        usleep(20000);
    }
}

/* Run wpctl without g_stop interference so restore always completes. */
static int wpctl_run(uid_t uid, gid_t gid, const char *home,
                     const char *runtime, char *const argv[])
{
    char *out = NULL;
    size_t len = 0;
    int rc = run_user_capture(uid, gid, home, runtime, argv, &out, &len);
    free(out);
    return rc;
}

static int parse_wpctl_volume(const char *text, char *vol, size_t volsz,
                              int *muted)
{
    vol[0] = '\0';
    *muted = 0;
    const char *p = strstr(text, "Volume:");
    if (!p)
        return -1;
    p += 7;
    while (*p == ' ' || *p == '\t')
        p++;
    size_t n = 0;
    while (*p && *p != ' ' && *p != '\t' && *p != '\n' && *p != '\r' &&
           n + 1 < volsz)
        vol[n++] = *p++;
    vol[n] = '\0';
    if (!n)
        return -1;
    if (strstr(text, "[MUTED]"))
        *muted = 1;
    return 0;
}

/* Parse wpctl status output into dynamic source/sink IDs. */
static void parse_wpctl_status(const char *text, int *src_id, int *sink_id)
{
    enum { SEC_NONE, SEC_SINKS, SEC_SOURCES } section = SEC_NONE;
    const char *p = text;
    while (*p) {
        const char *e = strchr(p, '\n');
        size_t len = e ? (size_t)(e - p) : strlen(p);
        char line[1024];
        if (len >= sizeof(line))
            len = sizeof(line) - 1;
        memcpy(line, p, len);
        line[len] = '\0';
        p = e ? e + 1 : p + strlen(p);

        if (strstr(line, "Sinks:") || strstr(line, "Sinks：")) {
            section = SEC_SINKS;
            continue;
        }
        if (strstr(line, "Sources:") || strstr(line, "Sources：")) {
            section = SEC_SOURCES;
            continue;
        }
        if (strstr(line, "Devices:") || strstr(line, "Streams:") ||
            strstr(line, "Clients:") || strstr(line, "Filters:") ||
            strstr(line, "Video")) {
            section = SEC_NONE;
            continue;
        }
        if (section == SEC_NONE)
            continue;
        const char *q = line;
        while (*q && (*q < '0' || *q > '9'))
            q++;
        if (!*q)
            continue;
        char *endp = NULL;
        long id = strtol(q, &endp, 10);
        if (!endp || *endp != '.')
            continue;
        const char *desc = endp + 1;
        while (*desc == ' ' || *desc == '\t')
            desc++;
        if (section == SEC_SOURCES && strcasestr(desc, "Headset microphone"))
            *src_id = (int)id;
        else if (section == SEC_SINKS && strcasestr(desc, "Headphones"))
            *sink_id = (int)id;
    }
}

static uint32_t rd_le32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static uint16_t rd_le16(const uint8_t *p)
{
    return (uint16_t)((uint16_t)p[0] | ((uint16_t)p[1] << 8));
}

static int analyze_wav(const char *path, int *peak_out, double *rms_out,
                       size_t *samples_out, size_t *data_off_out,
                       size_t *data_len_out)
{
    int fd = open(path, O_RDONLY);
    if (fd < 0) {
        media_log("[HEADSET] WAV open failed: %s", strerror(errno));
        return -1;
    }
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size <= 44) {
        media_log("[HEADSET] WAV too small (%lld bytes)",
                  (long long)st.st_size);
        close(fd);
        return -1;
    }
    size_t size = (size_t)st.st_size;
    uint8_t *buf = malloc(size);
    if (!buf) {
        close(fd);
        return -1;
    }
    size_t got = 0;
    while (got < size) {
        ssize_t n = read(fd, buf + got, size - got);
        if (n < 0) {
            if (errno == EINTR)
                continue;
            break;
        }
        if (n == 0)
            break;
        got += (size_t)n;
    }
    close(fd);
    if (got != size) {
        media_log("[HEADSET] WAV short read %zu/%zu", got, size);
        free(buf);
        return -1;
    }
    if (memcmp(buf, "RIFF", 4) != 0 || memcmp(buf + 8, "WAVE", 4) != 0) {
        media_log("[HEADSET] invalid WAV header");
        free(buf);
        return -1;
    }
    size_t off = 12;
    size_t data_off = 0, data_len = 0;
    int bits = 0;
    int found_fmt = 0;
    while (off + 8 <= size) {
        uint32_t csize = rd_le32(buf + off + 4);
        if (memcmp(buf + off, "fmt ", 4) == 0 && off + 8 + 16 <= size) {
            bits = rd_le16(buf + off + 8 + 14);
            found_fmt = 1;
        } else if (memcmp(buf + off, "data", 4) == 0) {
            data_off = off + 8;
            if (data_off > size) {
                data_off = size;
                data_len = 0;
            } else {
                data_len = csize;
                if (data_len == 0 || data_len > size - data_off)
                    data_len = size - data_off;
            }
            break;
        }
        size_t step = 8 + (size_t)csize + (csize & 1);
        if (step <= 8)
            break;
        off += step;
    }
    if (!found_fmt || bits != 16 || data_off == 0 || data_len < 2) {
        media_log("[HEADSET] unsupported WAV fmt=%d bits=%d data=%zu",
                  found_fmt, bits, data_len);
        free(buf);
        return -1;
    }
    size_t nsamples = data_len / 2;
    int peak = 0;
    double sumsq = 0.0;
    for (size_t i = 0; i < nsamples; i++) {
        int16_t v = (int16_t)rd_le16(buf + data_off + i * 2);
        int a = v < 0 ? -(int)v : (int)v;
        if (a > peak)
            peak = a;
        sumsq += (double)v * (double)v;
    }
    double mean = nsamples ? sumsq / (double)nsamples : 0.0;
    double rms = 0.0;
    if (mean > 0.0) {
        double x = mean;
        for (int i = 0; i < 32; i++)
            x = 0.5 * (x + mean / x);
        rms = x;
    }
    free(buf);
    *peak_out = peak;
    *rms_out = rms;
    *samples_out = nsamples;
    if (data_off_out)
        *data_off_out = data_off;
    if (data_len_out)
        *data_len_out = data_len;
    return 0;
}

static double wav_rms(const uint8_t *data, size_t nsamples)
{
    double sumsq = 0.0;
    for (size_t i = 0; i < nsamples; i++) {
        int16_t v = (int16_t)rd_le16(data + i * 2);
        sumsq += (double)v * (double)v;
    }
    double mean = nsamples ? sumsq / (double)nsamples : 0.0;
    double x = mean;
    if (mean > 0.0) {
        for (int i = 0; i < 32; i++)
            x = 0.5 * (x + mean / x);
        return x;
    }
    return 0.0;
}

static int apply_wav_gain(const char *path, size_t data_off, size_t data_len,
                          double gain, int *peak_out, double *rms_out)
{
    int fd = open(path, O_RDWR);
    if (fd < 0) {
        media_log("[HEADSET] WAV reopen failed: %s", strerror(errno));
        return -1;
    }
    uint8_t *data = malloc(data_len);
    if (!data) {
        close(fd);
        return -1;
    }
    size_t got = 0;
    while (got < data_len) {
        ssize_t n = pread(fd, data + got, data_len - got,
                          (off_t)(data_off + got));
        if (n < 0) {
            if (errno == EINTR)
                continue;
            media_log("[HEADSET] WAV read failed: %s", strerror(errno));
            free(data);
            close(fd);
            return -1;
        }
        if (n == 0)
            break;
        got += (size_t)n;
    }
    if (got != data_len) {
        media_log("[HEADSET] WAV short read %zu/%zu", got, data_len);
        free(data);
        close(fd);
        return -1;
    }
    size_t nsamples = data_len / 2;
    int peak = 0;
    for (size_t i = 0; i < nsamples; i++) {
        int16_t v = (int16_t)rd_le16(data + i * 2);
        double s = (double)v * gain;
        long x = s >= 0.0 ? (long)(s + 0.5) : (long)(s - 0.5);
        if (x > 32767)
            x = 32767;
        if (x < -32768)
            x = -32768;
        int16_t w = (int16_t)x;
        data[i * 2] = (uint8_t)(w & 0xff);
        data[i * 2 + 1] = (uint8_t)((uint16_t)w >> 8);
        int a = w < 0 ? -(int)w : (int)w;
        if (a > peak)
            peak = a;
    }
    size_t sent = 0;
    while (sent < data_len) {
        ssize_t n = pwrite(fd, data + sent, data_len - sent,
                           (off_t)(data_off + sent));
        if (n < 0) {
            if (errno == EINTR)
                continue;
            media_log("[HEADSET] WAV write failed: %s", strerror(errno));
            free(data);
            close(fd);
            return -1;
        }
        if (n == 0) {
            media_log("[HEADSET] WAV write returned 0");
            free(data);
            close(fd);
            return -1;
        }
        sent += (size_t)n;
    }
    double rms = wav_rms(data, nsamples);
    free(data);
    close(fd);
    *peak_out = peak;
    *rms_out = rms;
    return 0;
}

static int headset_main(void)
{
    int jack = check_headset_jack();
    if (jack == 0) {
        media_log("[HEADSET] FAIL headset jack unplugged");
        return 3;
    }
    if (jack < 0)
        media_log("[HEADSET] WARN jack state unknown, continuing");

    char session[PATH_MAX], user[64] = "", home[256] = "";
    uid_t uid = 0;
    gid_t gid = 0;
    if (find_session_dir("pipewire-0", "wayland-0", session,
                         sizeof(session), &uid, &gid) != 0) {
        media_log("[HEADSET] FAIL no active PipeWire session under /run/user");
        return 1;
    }
    struct passwd *pw = getpwuid(uid);
    if (pw) {
        snprintf(user, sizeof(user), "%s", pw->pw_name);
        snprintf(home, sizeof(home), "%s", pw->pw_dir);
    }
    media_log("[HEADSET] session %s uid=%u gid=%u user=%s",
              session, (unsigned)uid, (unsigned)gid, user[0] ? user : "?");

    char *const wpctl_argv[] = { "wpctl", "status", NULL };
    char *status = NULL;
    size_t status_len = 0;
    if (run_user_capture(uid, gid, home, session, wpctl_argv,
                         &status, &status_len) != 0) {
        media_log("[HEADSET] FAIL wpctl status failed");
        free(status);
        return 1;
    }
    int src_id = -1, sink_id = -1;
    parse_wpctl_status(status, &src_id, &sink_id);
    free(status);
    if (src_id < 0 || sink_id < 0) {
        media_log("[HEADSET] FAIL audio nodes not found (source=%d sink=%d)",
                  src_id, sink_id);
        return 1;
    }
    media_log("[HEADSET] source Headset microphone id=%d sink Headphones id=%d",
              src_id, sink_id);

    int secs = 3;
    const char *secs_env = getenv("HEADSET_REC_SECS");
    if (secs_env && atoi(secs_env) > 0 && atoi(secs_env) <= 60)
        secs = atoi(secs_env);

    char srcbuf[32], sinkbuf[32];
    snprintf(srcbuf, sizeof(srcbuf), "%d", src_id);
    snprintf(sinkbuf, sizeof(sinkbuf), "%d", sink_id);
    unlink(REC_PATH);
    char *const rec_argv[] = {
        "pw-record", "--target", srcbuf, "--channels", "2",
        "--rate", "48000", "--format", "s16", (char *)REC_PATH, NULL
    };
    media_log("[HEADSET] recording %d s from source %d", secs, src_id);
    int rc = run_user_program(uid, gid, home, session, rec_argv, secs);
    if (g_stop) {
        media_log("[HEADSET] interrupted during record");
        unlink(REC_PATH);
        return 1;
    }
    if (rc < 0) {
        media_log("[HEADSET] FAIL pw-record failed");
        unlink(REC_PATH);
        return 1;
    }
    int peak = 0;
    double rms = 0.0;
    size_t samples = 0, data_off = 0, data_len = 0;
    if (analyze_wav(REC_PATH, &peak, &rms, &samples, &data_off, &data_len) != 0) {
        media_log("[HEADSET] FAIL WAV analysis failed");
        unlink(REC_PATH);
        return 1;
    }
    media_log("[HEADSET] record peak=%d rms=%.1f samples=%zu",
              peak, rms, samples);
    if (peak < 1) {
        media_log("[HEADSET] FAIL silence peak=%d rms=%.1f", peak, rms);
        unlink(REC_PATH);
        return 5;
    }
    double gain = 8.0;
    if (peak > 0) {
        double gp = 20000.0 / (double)peak;
        if (gp < gain)
            gain = gp;
    }
    if (rms > 0.0) {
        double gr = 2000.0 / rms;
        if (gr < gain)
            gain = gr;
    }
    if (gain < 0.1)
        gain = 0.1;
    int peak_after = 0;
    double rms_after = 0.0;
    if (apply_wav_gain(REC_PATH, data_off, data_len, gain,
                       &peak_after, &rms_after) != 0) {
        media_log("[HEADSET] FAIL WAV gain failed");
        unlink(REC_PATH);
        return 1;
    }
    media_log("[HEADSET] gain=%.2f peak_after=%d rms_after=%.1f",
              gain, peak_after, rms_after);

    char orig_vol[32] = "";
    int orig_muted = 0, vol_saved = 0;
    char *const getvol_argv[] = {
        "wpctl", "get-volume", sinkbuf, NULL
    };
    char *vol_out = NULL;
    size_t vol_len = 0;
    if (run_user_capture(uid, gid, home, session, getvol_argv,
                         &vol_out, &vol_len) == 0 && vol_out &&
        parse_wpctl_volume(vol_out, orig_vol, sizeof(orig_vol),
                           &orig_muted) == 0) {
        vol_saved = 1;
        media_log("[HEADSET] saved sink %d volume=%s muted=%d",
                  sink_id, orig_vol, orig_muted);
    } else {
        media_log("[HEADSET] WARN could not read sink %d volume", sink_id);
    }
    free(vol_out);
    if (vol_saved) {
        char *const setvol_argv[] = {
            "wpctl", "set-volume", sinkbuf, "1.0", NULL
        };
        if (wpctl_run(uid, gid, home, session, setvol_argv) != 0)
            media_log("[HEADSET] WARN set-volume 1.0 failed");
        if (orig_muted) {
            char *const unmute_argv[] = {
                "wpctl", "set-mute", sinkbuf, "0", NULL
            };
            if (wpctl_run(uid, gid, home, session, unmute_argv) != 0)
                media_log("[HEADSET] WARN unmute failed");
        }
    }

    char *const play_argv[] = {
        "pw-play", "--target", sinkbuf, (char *)REC_PATH, NULL
    };
    media_log("[HEADSET] playing back to sink %d", sink_id);
    rc = run_user_program(uid, gid, home, session, play_argv, 30);
    if (vol_saved) {
        char *const rvol_argv[] = {
            "wpctl", "set-volume", sinkbuf, orig_vol, NULL
        };
        int r1 = wpctl_run(uid, gid, home, session, rvol_argv);
        int r2 = 0;
        if (orig_muted) {
            char *const rmute_argv[] = {
                "wpctl", "set-mute", sinkbuf, "1", NULL
            };
            r2 = wpctl_run(uid, gid, home, session, rmute_argv);
        }
        media_log("[HEADSET] restore sink %d volume=%s muted=%d rc=%d/%d",
                  sink_id, orig_vol, orig_muted, r1, r2);
    }
    if (rc != 0) {
        media_log("[HEADSET] FAIL pw-play failed (rc=%d)", rc);
        unlink(REC_PATH);
        return 1;
    }
    unlink(REC_PATH);
    media_log("[HEADSET] PASS");
    return 0;
}

int main(int argc, char **argv)
{
    if (argc < 2) {
        media_log("usage: atci_media <camera|headset>");
        return 2;
    }
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = on_signal;
    sigemptyset(&sa.sa_mask);
    sigaction(SIGTERM, &sa, NULL);
    sigaction(SIGINT, &sa, NULL);
    signal(SIGPIPE, SIG_IGN);
    signal(SIGCHLD, SIG_DFL); /* atcid ignores SIGCHLD; restore waitpid */

    if (strcmp(argv[1], "camera") == 0)
        return camera_main();
    if (strcmp(argv[1], "headset") == 0)
        return headset_main();
    media_log("unknown mode: %s", argv[1]);
    return 2;
}
