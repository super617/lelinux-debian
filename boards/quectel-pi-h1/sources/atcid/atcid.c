/*
 * atcid - trimmed Quectel Pi H1 (QCS6490 Debian) AT command daemon.
 *
 * Derived from the QLI meta-quectel atci sources, reduced to Debian-safe
 * commands.  No libevdev, no Yocto sockets/binaries, no destructive paths.
 */
#define _GNU_SOURCE
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

/* Identity macros come from quectel-buildconfig-gen.h generated in build.sh. */
#include "quectel-buildconfig-gen.h"

#define TTY_GS0 "/dev/ttyGS0"
#define FCT_FLAG "/var/persist/fct_done_flag"
#define MAC_FILE "/var/persist/mac_addr"
#define QCOM_DLOAD_MODE "/sys/module/qcom_scm/parameters/download_mode"
#define UDC_SPEED "/sys/class/udc/a600000.usb/current_speed"
#define MEDIA_HELPER "/usr/lib/quectel-pi-h1/atci_media"

#define RESP_MAX 8192

static int g_csdf_mode = 1;
static int g_csdf_auxmode = 1;
static int g_cclk_tz = 0xFFFF;
static int g_vzw_cfg = 0;
static int g_cmec[4] = {2, 2, 2, 2};
static int g_reboot_pending = 0;

enum at_status { RSP_OK = 0, RSP_ERROR = 1 };
enum at_op { OP_BASIC, OP_ACTION, OP_READ, OP_TEST, OP_SET };

static void log_msg(const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    fputs("atcid: ", stderr);
    vfprintf(stderr, fmt, ap);
    fputc('\n', stderr);
    va_end(ap);
}

static int write_all(int fd, const char *buf, size_t len)
{
    while (len > 0) {
        ssize_t n = write(fd, buf, len);
        if (n < 0) {
            if (errno == EINTR)
                continue;
            return -1;
        }
        buf += n;
        len -= (size_t)n;
    }
    return 0;
}

static int read_trim(const char *path, char *buf, size_t sz)
{
    FILE *fp = fopen(path, "r");
    if (!fp)
        return -1;
    if (!fgets(buf, (int)sz, fp)) {
        fclose(fp);
        return -1;
    }
    fclose(fp);
    buf[strcspn(buf, "\r\n")] = '\0';
    return 0;
}

static void trim_ws(char *s)
{
    char *p = s;
    while (*p && isspace((unsigned char)*p))
        p++;
    if (p != s)
        memmove(s, p, strlen(p) + 1);
    size_t n = strlen(s);
    while (n > 0 && isspace((unsigned char)s[n - 1]))
        s[--n] = '\0';
}

static void upcase(char *s)
{
    for (; *s; s++)
        *s = (char)toupper((unsigned char)*s);
}

/*
 * Split a line into command name, operation and argument tail.
 */
static void split_line(char *line, char *cmd, size_t cmdsz,
                       const char **args, enum at_op *op)
{
    char *p = strpbrk(line, "=?");
    *args = NULL;
    if (!p) {
        *op = (strcasecmp(line, "AT") == 0) ? OP_BASIC : OP_ACTION;
    } else if (*p == '=') {
        *p = '\0';
        if (p[1] == '?') {
            *op = OP_TEST;
        } else {
            *op = OP_SET;
            *args = p + 1;
        }
    } else {
        *p = '\0';
        *op = OP_READ;
    }
    trim_ws(line);
    upcase(line);
    size_t n = strnlen(line, cmdsz - 1);
    memcpy(cmd, line, n);
    cmd[n] = '\0';
}

static int next_token(const char **pp, char *out, size_t outsz)
{
    const char *p = *pp;
    size_t n = 0;
    while (*p && (*p == ',' || *p == ' ' || *p == '\t' ||
                  *p == '"' || *p == '\''))
        p++;
    if (!*p)
        return 0;
    while (*p && *p != ',' && *p != ' ' && *p != '\t' &&
           *p != '"' && *p != '\'') {
        if (n + 1 < outsz)
            out[n++] = *p;
        p++;
    }
    out[n] = '\0';
    *pp = p;
    return n > 0;
}

static int fan_hwmon_dir(char *dir, size_t len)
{
    char path[128], name[64];
    for (int i = 0; i < 64; i++) {
        snprintf(path, sizeof(path), "/sys/class/hwmon/hwmon%d/name", i);
        if (read_trim(path, name, sizeof(name)) != 0)
            continue;
        if (strcmp(name, "pwmfan") == 0) {
            snprintf(dir, len, "/sys/class/hwmon/hwmon%d", i);
            return 0;
        }
    }
    return -1;
}

static int fan_set_attr(const char *attr, int value)
{
    char dir[128], path[192], buf[32];
    FILE *fp;

    if (fan_hwmon_dir(dir, sizeof(dir)) != 0) {
        log_msg("pwmfan hwmon not found");
        return -1;
    }
    snprintf(path, sizeof(path), "%s/%s", dir, attr);
    fp = fopen(path, "w");
    if (!fp) {
        log_msg("open %s: %s", path, strerror(errno));
        return -1;
    }
    if (fprintf(fp, "%d\n", value) < 0 || fclose(fp) != 0) {
        log_msg("write %s failed", path);
        return -1;
    }
    if (read_trim(path, buf, sizeof(buf)) != 0 || atoi(buf) != value) {
        log_msg("%s readback mismatch for %d", path, value);
        return -1;
    }
    return 0;
}

static int fan_handle(int on, char *resp, size_t sz)
{
    (void)resp;
    (void)sz;
    if (fan_set_attr("pwm1_enable", 1) < 0)
        return RSP_ERROR;
    if (fan_set_attr("pwm1", on ? 255 : 0) < 0)
        return RSP_ERROR;
    return RSP_OK;
}

/* LED sysfs helper: mirror qpi-config (trigger none, brightness 100/0), no shell. */
static int led_write_attr(const char *path, const char *value)
{
    FILE *fp = fopen(path, "w");
    if (!fp) {
        int saved = errno;
        log_msg("led: open %s failed: %s", path, strerror(saved));
        return -1;
    }
    int ok = fprintf(fp, "%s\n", value) > 0;
    if (fclose(fp) != 0)
        ok = 0;
    if (!ok)
        log_msg("led: write %s failed", path);
    return ok ? 0 : -1;
}

static int led_set(const char *color, int on)
{
    char dir[96], path[160], maxbuf[32], valbuf[16], rbbuf[32];
    int value = on ? 100 : 0;

    snprintf(dir, sizeof(dir), "/sys/class/leds/%s", color);
    snprintf(path, sizeof(path), "%s/max_brightness", dir);
    if (read_trim(path, maxbuf, sizeof(maxbuf)) != 0) {
        log_msg("led %s: cannot read %s", color, path);
        return -1;
    }
    errno = 0;
    char *end = NULL;
    long parsed = strtol(maxbuf, &end, 10);
    int ok = (end != maxbuf && errno == 0);
    while (ok && *end && isspace((unsigned char)*end))
        end++;
    if (!ok || *end != '\0' || parsed <= 0 || parsed > INT_MAX) {
        log_msg("led %s: invalid max_brightness %s", color, maxbuf);
        return -1;
    }
    int max = (int)parsed;
    if (value > max)
        value = max;

    snprintf(path, sizeof(path), "%s/trigger", dir);
    if (led_write_attr(path, "none") < 0)
        return -1;

    snprintf(valbuf, sizeof(valbuf), "%d", value);
    snprintf(path, sizeof(path), "%s/brightness", dir);
    if (led_write_attr(path, valbuf) < 0)
        return -1;
    if (read_trim(path, rbbuf, sizeof(rbbuf)) != 0 || atoi(rbbuf) != value) {
        log_msg("led %s: brightness readback mismatch for %d", color, value);
        return -1;
    }
    log_msg("led %s %s -> %d", color, on ? "on" : "off", value);
    return 0;
}

static int led_handle(enum at_op op, const char *color, int on)
{
    if (op == OP_TEST)
        return RSP_OK;
    if (op != OP_ACTION || on < 0)
        return RSP_ERROR;
    return led_set(color, on) == 0 ? RSP_OK : RSP_ERROR;
}

static const struct led_cmd {
    const char *cmd;
    const char *color;
    int on;
} g_led_cmds[] = {
    /* -1: test-only base names; drop entries and on<0 guard to revert. */
    {"AT+LEDRED", "red", -1},
    {"AT+LEDGREEN", "green", -1},
    {"AT+LEDBLUE", "blue", -1},
    {"AT+LEDREDON", "red", 1},
    {"AT+LEDREDOFF", "red", 0},
    {"AT+LEDGREENON", "green", 1},
    {"AT+LEDGREENOFF", "green", 0},
    {"AT+LEDBLUEON", "blue", 1},
    {"AT+LEDBLUEOFF", "blue", 0},
};

static int qtemp_handle(char *resp, size_t sz)
{
    size_t used = 0;
    resp[0] = '\0';
    for (int i = 0; i < 64; i++) {
        char path[128], temp[32], type[64];
        snprintf(path, sizeof(path),
                 "/sys/class/thermal/thermal_zone%d/temp", i);
        if (read_trim(path, temp, sizeof(temp)) != 0)
            continue;
        snprintf(path, sizeof(path),
                 "/sys/class/thermal/thermal_zone%d/type", i);
        if (read_trim(path, type, sizeof(type)) != 0)
            type[0] = '\0';
        int n = snprintf(resp + used, sz - used,
                         "\r\n+QTEMP:\"%s\",\"%.1f\"\r\n",
                         type, (float)atoi(temp) / 1000.0f);
        if (n < 0 || (size_t)n >= sz - used)
            break;
        used += (size_t)n;
    }
    return RSP_OK;
}

static void clean_mac(const char *src, char *dst, size_t dstsz)
{
    size_t n = 0;
    for (; *src && n + 1 < dstsz; src++) {
        if (isxdigit((unsigned char)*src))
            dst[n++] = *src;
    }
    dst[n] = '\0';
}

static int qmac_handle(enum at_op op, const char *args,
                       char *resp, size_t sz)
{
    if (op == OP_TEST)
        return RSP_OK;
    if (op == OP_READ || op == OP_ACTION) {
        char raw[64], clean[32];
        if (read_trim(MAC_FILE, raw, sizeof(raw)) != 0)
            return RSP_ERROR;
        clean_mac(raw, clean, sizeof(clean));
        if (strlen(clean) != 12)
            return RSP_ERROR;
        snprintf(resp, sz, "+QMAC: %s", clean);
        return RSP_OK;
    }
    if (op == OP_SET && args) {
        const char *p = args;
        char tok[64];
        if (!next_token(&p, tok, sizeof(tok)))
            return RSP_ERROR;
        if (strcasecmp(tok, "MACW") == 0) {
            if (!next_token(&p, tok, sizeof(tok)) || atoi(tok) != 0)
                return RSP_ERROR;
            if (!next_token(&p, tok, sizeof(tok)) || strlen(tok) != 12)
                return RSP_ERROR;
            for (size_t i = 0; i < 12; i++)
                if (!isxdigit((unsigned char)tok[i]))
                    return RSP_ERROR;
            char formatted[24];
            snprintf(formatted, sizeof(formatted),
                     "%c%c:%c%c:%c%c:%c%c:%c%c:%c%c",
                     tok[0], tok[1], tok[2], tok[3], tok[4], tok[5],
                     tok[6], tok[7], tok[8], tok[9], tok[10], tok[11]);
            FILE *fp = fopen(MAC_FILE, "w");
            if (!fp)
                return RSP_ERROR;
            int ok = fprintf(fp, "%s\n", formatted) > 0;
            if (fclose(fp) != 0)
                ok = 0;
            if (!ok)
                return RSP_ERROR;
            sync();
            return RSP_OK;
        }
        if (strcasecmp(tok, "MACR") == 0) {
            if (!next_token(&p, tok, sizeof(tok)) || atoi(tok) != 0)
                return RSP_ERROR;
            char raw[64], clean[32];
            if (read_trim(MAC_FILE, raw, sizeof(raw)) != 0)
                return RSP_ERROR;
            clean_mac(raw, clean, sizeof(clean));
            snprintf(resp, sz, "MACR: \"%s\"", clean);
            return RSP_OK;
        }
    }
    return RSP_ERROR;
}

static int qfct_handle(enum at_op op, const char *args)
{
    if (op == OP_TEST)
        return RSP_OK;
    if (op != OP_SET || !args)
        return RSP_ERROR;
    const char *p = args;
    char tok[64];
    if (!next_token(&p, tok, sizeof(tok)))
        return RSP_ERROR;
    if (strcasecmp(tok, "done") != 0)
        return RSP_ERROR;

    int fd = open(FCT_FLAG, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) {
        log_msg("cannot create %s: %s", FCT_FLAG, strerror(errno));
        return RSP_ERROR;
    }
    fsync(fd);
    close(fd);
    sync();

    if (system("/usr/bin/systemctl start --no-block "
               "quectel-atci-done.service") != 0)
        log_msg("warning: failed to start quectel-atci-done.service");
    return RSP_OK;
}

static int qcfg_handle(enum at_op op, const char *args, char *resp, size_t sz)
{
    const char *p = args ? args : "";
    char tok[64], val[32];
    if (!next_token(&p, tok, sizeof(tok)))
        return RSP_ERROR;
    if (strcasecmp(tok, "dumpenable") != 0)
        return RSP_ERROR;

    if (op == OP_SET && next_token(&p, val, sizeof(val))) {
        const char *mode;
        if (strcmp(val, "1") == 0)
            mode = "full";
        else if (strcmp(val, "0") == 0)
            mode = "off";
        else
            return RSP_ERROR;
        FILE *fp = fopen(QCOM_DLOAD_MODE, "w");
        if (!fp)
            return RSP_ERROR;
        int ok = fputs(mode, fp) != EOF;
        if (fclose(fp) != 0)
            ok = 0;
        return ok ? RSP_OK : RSP_ERROR;
    }
    if (op == OP_READ || op == OP_SET) {
        /* AT+QCFG="dumpenable" is parsed as SET but means query. */
        char mode[32];
        if (read_trim(QCOM_DLOAD_MODE, mode, sizeof(mode)) != 0)
            return RSP_ERROR;
        int enabled = 0;
        if (mode[0] != '\0' && strcasecmp(mode, "off") != 0 &&
            strcasecmp(mode, "0") != 0 && strcasecmp(mode, "n") != 0)
            enabled = 1;
        snprintf(resp, sz, "DumpEnable: %d", enabled);
        return RSP_OK;
    }
    return RSP_ERROR;
}

static int qusbmode_handle(char *resp, size_t sz)
{
    char speed[64];
    if (read_trim(UDC_SPEED, speed, sizeof(speed)) != 0)
        return RSP_ERROR;
    if (strstr(speed, "super-speed"))
        snprintf(resp, sz, "+QUSBMODE: 3");
    else if (strstr(speed, "high-speed"))
        snprintf(resp, sz, "+QUSBMODE: 2");
    else
        snprintf(resp, sz, "+QUSBMODE: %s", speed);
    return RSP_OK;
}

static int cclk_handle(enum at_op op, const char *args,
                       char *resp, size_t sz)
{
    if (op == OP_TEST) {
        snprintf(resp, sz, "+CCLK: yy/MM/dd,hh:mm:ss[+/-tz]");
        return RSP_OK;
    }
    if (op == OP_READ) {
        time_t now = time(NULL);
        struct tm tm;
        gmtime_r(&now, &tm);
        int tz = (g_cclk_tz == 0xFFFF) ? 0 : g_cclk_tz;
        if (tz < -999 || tz > 999)
            tz = 0;
        int year = (g_csdf_auxmode == 2) ? 1900 + tm.tm_year
                                         : (1900 + tm.tm_year) % 100;
        char tzbuf[16];
        if (tz >= 0)
            snprintf(tzbuf, sizeof(tzbuf), "+%02d", tz);
        else
            snprintf(tzbuf, sizeof(tzbuf), "%03d", tz);
        if (g_csdf_auxmode != 1 && g_csdf_auxmode != 2)
            return RSP_ERROR;
        if (g_csdf_auxmode == 2)
            snprintf(resp, sz, "+CCLK: \"%04d/%02d/%02d,%02d:%02d:%02d%s\"\n",
                     year, tm.tm_mon + 1, tm.tm_mday, tm.tm_hour, tm.tm_min,
                     tm.tm_sec, tzbuf);
        else
            snprintf(resp, sz, "+CCLK: \"%02d/%02d/%02d,%02d:%02d:%02d%s\"\n",
                     year, tm.tm_mon + 1, tm.tm_mday, tm.tm_hour, tm.tm_min,
                     tm.tm_sec, tzbuf);
        return RSP_OK;
    }
    if (op == OP_SET && args) {
        char clean[64], tzpart[8] = "";
        size_t n = 0;
        for (const char *p = args; *p && n + 1 < sizeof(clean); p++) {
            if (*p != ' ' && *p != '"' && *p != '\'' && *p != '\r' &&
                *p != '\n')
                clean[n++] = *p;
        }
        clean[n] = '\0';
        char *tzp = strpbrk(clean + 1, "+-");
        if (tzp) {
            snprintf(tzpart, sizeof(tzpart), "%s", tzp);
            *tzp = '\0';
        }
        struct tm tm;
        memset(&tm, 0, sizeof(tm));
        if (sscanf(clean, "%2d/%2d/%2d,%2d:%2d:%2d",
                   &tm.tm_year, &tm.tm_mon, &tm.tm_mday,
                   &tm.tm_hour, &tm.tm_min, &tm.tm_sec) != 6)
            return RSP_ERROR;
        if (tzpart[0]) {
            int tzv = atoi(tzpart);
            if (tzv < -96 || tzv > 96)
                return RSP_ERROR;
            g_cclk_tz = tzv;
        }
        if (tm.tm_mon < 1 || tm.tm_mon > 12 || tm.tm_mday < 1 ||
            tm.tm_mday > 31 || tm.tm_hour > 23 || tm.tm_min > 59 ||
            tm.tm_sec > 59)
            return RSP_ERROR;
        tm.tm_year += 100;
        tm.tm_mon -= 1;
        time_t t = timegm(&tm);
        if (t < 0)
            return RSP_ERROR;
        struct timeval tv = {.tv_sec = t, .tv_usec = 0};
        if (settimeofday(&tv, NULL) != 0)
            return RSP_ERROR;
        return RSP_OK;
    }
    return RSP_ERROR;
}

static int csdf_handle(enum at_op op, const char *args,
                       char *resp, size_t sz)
{
    if (op == OP_READ) {
        snprintf(resp, sz, "+CSDF: %d,%d\n", g_csdf_mode, g_csdf_auxmode);
        return RSP_OK;
    }
    if (op == OP_TEST) {
        snprintf(resp, sz, "+CSDF: (1,2,3,4,5,6,7),(1,2)\n");
        return RSP_OK;
    }
    if (op == OP_SET && args) {
        const char *p = args;
        char tok[16];
        int mode = 1, auxmode = 1;
        if (!next_token(&p, tok, sizeof(tok)))
            return RSP_ERROR;
        mode = atoi(tok);
        if (mode < 1 || mode > 7) {
            if (next_token(&p, tok, sizeof(tok))) {
                auxmode = atoi(tok);
                if (auxmode < 1 || auxmode > 2)
                    return RSP_ERROR;
                /* original marks invalid mode as error when provided */
            }
            return RSP_ERROR;
        }
        if (next_token(&p, tok, sizeof(tok))) {
            auxmode = atoi(tok);
            if (auxmode < 1 || auxmode > 2)
                return RSP_ERROR;
        }
        g_csdf_mode = mode;
        g_csdf_auxmode = auxmode;
        return RSP_OK;
    }
    return RSP_ERROR;
}

static int cmec_handle(enum at_op op, const char *args,
                       char *resp, size_t sz)
{
    if (op == OP_READ) {
        snprintf(resp, sz, "+CMEC:%d,%d,%d,%d\r\n",
                 g_cmec[0], g_cmec[1], g_cmec[2], g_cmec[3]);
        return RSP_OK;
    }
    if (op == OP_TEST) {
        snprintf(resp, sz, "+CMEC:(0-2),(0-2),(0-2),(0-2)");
        return RSP_OK;
    }
    if (op == OP_SET && args) {
        const char *p = args;
        char tok[16];
        int vals[4];
        for (int i = 0; i < 4; i++) {
            if (!next_token(&p, tok, sizeof(tok)))
                return RSP_ERROR;
            vals[i] = atoi(tok);
            if (vals[i] < 0 || vals[i] > 2)
                return RSP_ERROR;
        }
        memcpy(g_cmec, vals, sizeof(g_cmec));
        return RSP_OK;
    }
    return RSP_ERROR;
}

static int vzw_handle(enum at_op op, const char *args,
                      char *resp, size_t sz)
{
    if (op == OP_READ) {
        snprintf(resp, sz, "+VZWATCICFG:%d\r\n", g_vzw_cfg);
        return RSP_OK;
    }
    if (op == OP_TEST) {
        snprintf(resp, sz, "+VZWATCICFG:(0,1)");
        return RSP_OK;
    }
    if (op == OP_SET && args) {
        const char *p = args;
        char tok[16];
        if (!next_token(&p, tok, sizeof(tok)))
            return RSP_ERROR;
        g_vzw_cfg = atoi(tok);
        return RSP_OK;
    }
    return RSP_ERROR;
}

static int cardget_handle(char *resp, size_t sz)
{
    FILE *fp = popen("df -h | grep -E '/media|/mnt'", "r");
    size_t used = 0;
    resp[0] = '\0';
    if (fp) {
        char line[512];
        while (used + 1 < sz && fgets(line, sizeof(line), fp)) {
            size_t n = strlen(line);
            if (n > sz - used - 1)
                n = sz - used - 1;
            memcpy(resp + used, line, n);
            used += n;
            resp[used] = '\0';
        }
        pclose(fp);
    }
    return RSP_OK;
}

static void media_pid_path(const char *mode, char *buf, size_t sz)
{
    snprintf(buf, sz, "/run/atci-%s.pid", mode);
}

static int media_stop(const char *mode)
{
    char path[64], pidbuf[32];
    media_pid_path(mode, path, sizeof(path));
    if (read_trim(path, pidbuf, sizeof(pidbuf)) != 0)
        return RSP_OK;
    pid_t pid = (pid_t)atoi(pidbuf);
    if (pid > 1) {
        kill(-pid, SIGTERM);
        kill(pid, SIGTERM);
        log_msg("stopped %s helper pid %d", mode, (int)pid);
    }
    unlink(path);
    return RSP_OK;
}

static int media_start(const char *mode)
{
    char pidpath[64], logpath[64], pidbuf[32];
    media_pid_path(mode, pidpath, sizeof(pidpath));
    snprintf(logpath, sizeof(logpath), "/tmp/atci_%s.log", mode);
    if (access(MEDIA_HELPER, X_OK) != 0) {
        log_msg("media helper %s missing", MEDIA_HELPER);
        return RSP_ERROR;
    }
    if (read_trim(pidpath, pidbuf, sizeof(pidbuf)) == 0) {
        pid_t old = (pid_t)atoi(pidbuf);
        if (old > 1) {
            kill(-old, SIGTERM);
            kill(old, SIGTERM);
            log_msg("killed stale %s helper pid %d", mode, (int)old);
            usleep(100000);
        }
        unlink(pidpath);
    }
    pid_t pid = fork();
    if (pid < 0) {
        log_msg("fork %s helper failed: %s", mode, strerror(errno));
        return RSP_ERROR;
    }
    if (pid == 0) {
        setsid();
        int nullfd = open("/dev/null", O_RDONLY);
        if (nullfd >= 0) {
            dup2(nullfd, STDIN_FILENO);
            if (nullfd > 2)
                close(nullfd);
        }
        int logfd = open(logpath, O_WRONLY | O_CREAT | O_TRUNC, 0644);
        if (logfd < 0)
            _exit(127);
        dup2(logfd, STDOUT_FILENO);
        dup2(logfd, STDERR_FILENO);
        if (logfd > 2)
            close(logfd);
        execl(MEDIA_HELPER, MEDIA_HELPER, mode, (char *)NULL);
        _exit(127);
    }
    FILE *fp = fopen(pidpath, "w");
    if (!fp) {
        log_msg("cannot write %s: %s", pidpath, strerror(errno));
        kill(pid, SIGTERM);
        return RSP_ERROR;
    }
    fprintf(fp, "%d\n", (int)pid);
    fclose(fp);
    log_msg("started %s helper pid %d", mode, (int)pid);
    return RSP_OK;
}

static int echo_handle(const char *cmd, int *echo)
{
    if (strcmp(cmd, "ATE0") == 0)
        *echo = 0;
    else if (strcmp(cmd, "ATE1") == 0)
        *echo = 1;
    else if (strcmp(cmd, "ATQ0V1E") == 0 || strcmp(cmd, "ATQ0V1E1") == 0)
        *echo = 1;
    return RSP_OK;
}

/* Copy trailing V<digits> from the project revision; fallback "V01". */
static void rev_subversion(const char *rev, char *out, size_t sz)
{
    size_t len = strlen(rev);
    const char *p = rev + len;

    while (p > rev && p[-1] >= '0' && p[-1] <= '9')
        p--;
    if (p > rev && p < rev + len && p[-1] == 'V') {
        snprintf(out, sz, "%s", p - 1);
        return;
    }
    snprintf(out, sz, "V01");
}

/* Short revision: prefix before first '_' if present, else full revision. */
static void rev_short(const char *rev, char *out, size_t sz)
{
    const char *p = strchr(rev, '_');
    size_t len = p ? (size_t)(p - rev) : strlen(rev);

    if (len >= sz)
        len = sz - 1;
    memcpy(out, rev, len);
    out[len] = '\0';
}

struct version_info {
    char mainversion[128];
    char subversion[32];
    char ati_version[128];
};

/* Load version fields from /etc/build_version_wf once, with compiled fallbacks. */
static const struct version_info *version_get(void)
{
    static struct version_info v;
    static int loaded;

    if (loaded)
        return &v;
    loaded = 1;
    snprintf(v.mainversion, sizeof(v.mainversion), "%s", QUECTEL_PROJECT_REV);
    rev_subversion(QUECTEL_PROJECT_REV, v.subversion, sizeof(v.subversion));
    rev_short(QUECTEL_PROJECT_REV, v.ati_version, sizeof(v.ati_version));

    FILE *fp = fopen("/etc/build_version_wf", "r");
    if (!fp)
        return &v;
    char line[256];
    while (fgets(line, sizeof(line), fp)) {
        line[strcspn(line, "\r\n")] = '\0';
        char *eq = strchr(line, '=');
        if (!eq || eq == line)
            continue;
        *eq = '\0';
        const char *val = eq + 1;
        if (!*val)
            continue;
        if (strcmp(line, "mainversion") == 0)
            snprintf(v.mainversion, sizeof(v.mainversion), "%s", val);
        else if (strcmp(line, "subversion") == 0)
            snprintf(v.subversion, sizeof(v.subversion), "%s", val);
        else if (strcmp(line, "ati_vesion") == 0)
            snprintf(v.ati_version, sizeof(v.ati_version), "%s", val);
    }
    fclose(fp);
    return &v;
}

static int dispatch(char *line, char *resp, size_t sz, int *echo)
{
    char cmd[64], work[2048];
    const char *args = NULL;
    enum at_op op;

    snprintf(work, sizeof(work), "%s", line);
    trim_ws(work);
    if (work[0] == '\0')
        return RSP_OK;

    if (strcasecmp(work, "ATE0") == 0 || strcasecmp(work, "ATE1") == 0 ||
        strcasecmp(work, "ATQ0V1E") == 0 || strcasecmp(work, "ATQ0V1E1") == 0) {
        upcase(work);
        return echo_handle(work, echo);
    }

    split_line(work, cmd, sizeof(cmd), &args, &op);
    resp[0] = '\0';

    if (strcmp(cmd, "AT") == 0) {
        return RSP_OK;
    } else if (strcmp(cmd, "ATI") == 0) {
        if (op == OP_BASIC || op == OP_ACTION) {
            const struct version_info *v = version_get();
            snprintf(resp, sz, "Quectel\r\nQCS6490\r\nRevision: %s",
                     v->ati_version);
        }
        return RSP_OK;
    } else if (strcmp(cmd, "AT+GMI") == 0 || strcmp(cmd, "AT+CGMI") == 0) {
        if (op == OP_ACTION || op == OP_READ)
            snprintf(resp, sz, "Quectel");
        return RSP_OK;
    } else if (strcmp(cmd, "AT+GMM") == 0 || strcmp(cmd, "AT+CGMM") == 0) {
        if (op == OP_ACTION || op == OP_READ)
            snprintf(resp, sz, "%s", QUECTEL_PROJECT_NAME);
        return RSP_OK;
    } else if (strcmp(cmd, "AT+GMR") == 0 || strcmp(cmd, "AT+CGMR") == 0 ||
               strcmp(cmd, "AT+QGMR") == 0) {
        const struct version_info *v = version_get();
        snprintf(resp, sz, "Quectel\r\nQCS6490\r\nRevision: %s",
                 v->mainversion);
        return RSP_OK;
    } else if (strcmp(cmd, "AT+QHVN") == 0) {
        if (op == OP_ACTION || op == OP_READ)
            snprintf(resp, sz, "+QHVN: R1.0");
        return RSP_OK;
    } else if (strcmp(cmd, "AT+QSVN") == 0) {
        if (op == OP_ACTION || op == OP_READ)
            snprintf(resp, sz, "+QSVN: %s", QUECTEL_CUSTOM_NAME);
        return RSP_OK;
    } else if (strcmp(cmd, "AT+CSUB") == 0) {
        if (op == OP_READ || op == OP_ACTION)
            snprintf(resp, sz, "SubEdition: %s", version_get()->subversion);
        return RSP_OK;
    } else if (strcmp(cmd, "AT+QAPSUB") == 0) {
        if (op == OP_ACTION || op == OP_READ || op == OP_TEST)
            snprintf(resp, sz, "APSubEdition: %s",
                     version_get()->subversion);
        return RSP_OK;
    } else if (strcmp(cmd, "AT+CFUN") == 0) {
        if (op == OP_TEST) {
            snprintf(resp, sz, "+CFUN: (0,1,4),(0,1)");
            return RSP_OK;
        }
        if (op == OP_READ) {
            snprintf(resp, sz, "+CFUN: 1");
            return RSP_OK;
        }
        if (op == OP_SET && args && strstr(args, "1,1")) {
            g_reboot_pending = 1;
            return RSP_OK;
        }
        return RSP_ERROR;
    } else if (strcmp(cmd, "AT+QTEMP") == 0) {
        return qtemp_handle(resp, sz);
    } else if (strcmp(cmd, "AT+FANON") == 0) {
        if (op == OP_TEST)
            return RSP_OK;
        return fan_handle(1, resp, sz);
    } else if (strcmp(cmd, "AT+FANOFF") == 0) {
        if (op == OP_TEST)
            return RSP_OK;
        return fan_handle(0, resp, sz);
    } else if (strcmp(cmd, "AT+QMAC") == 0) {
        return qmac_handle(op, args, resp, sz);
    } else if (strcmp(cmd, "AT+QFCT") == 0) {
        return qfct_handle(op, args);
    } else if (strcmp(cmd, "AT+QCFG") == 0) {
        return qcfg_handle(op, args, resp, sz);
    } else if (strcmp(cmd, "AT+QUSBMODE") == 0) {
        if (op == OP_TEST)
            return RSP_OK;
        return qusbmode_handle(resp, sz);
    } else if (strcmp(cmd, "AT+QREDDAVN") == 0) {
        if (op == OP_ACTION || op == OP_READ)
            snprintf(resp, sz, "+QREDDAVN: PIH1LINUXREDDAVN001");
        return RSP_OK;
    } else if (strcmp(cmd, "AT+KEYGET") == 0) {
        snprintf(resp, sz, "POWER_LEY: 0\nKEY1: 0\nKEY2: 0");
        return RSP_OK;
    } else if (strcmp(cmd, "AT+CARDGET") == 0) {
        return cardget_handle(resp, sz);
    } else if (strcmp(cmd, "AT+HEADSET_START") == 0) {
        if (op == OP_TEST)
            return RSP_OK;
        if (op != OP_ACTION)
            return RSP_ERROR;
        return media_start("headset");
    } else if (strcmp(cmd, "AT+HEADSET_STOP") == 0) {
        if (op != OP_ACTION)
            return RSP_ERROR;
        return media_stop("headset");
    } else if (strcmp(cmd, "AT+CAMERA0_START") == 0 ||
               strcmp(cmd, "AT+CAMERA1_START") == 0 ||
               strcmp(cmd, "AT+CAMERA2_START") == 0) {
        if (op == OP_TEST)
            return RSP_OK;
        if (op != OP_ACTION)
            return RSP_ERROR;
        return media_start("camera");
    } else if (strcmp(cmd, "AT+CAMERA_STOP") == 0) {
        if (op == OP_TEST)
            return RSP_OK;
        if (op != OP_ACTION)
            return RSP_ERROR;
        return media_stop("camera");
    } else if (strcmp(cmd, "AT+CCLK") == 0) {
        return cclk_handle(op, args, resp, sz);
    } else if (strcmp(cmd, "AT+CSDF") == 0) {
        return csdf_handle(op, args, resp, sz);
    } else if (strcmp(cmd, "AT+CMEC") == 0) {
        return cmec_handle(op, args, resp, sz);
    } else if (strcmp(cmd, "AT+VZWATCICFG") == 0) {
        return vzw_handle(op, args, resp, sz);
    } else if (strcmp(cmd, "AT%REBOOT") == 0) {
        if (op == OP_ACTION) {
            g_reboot_pending = 1;
            return RSP_OK;
        }
        return RSP_ERROR;
    }

    for (size_t i = 0; i < sizeof(g_led_cmds) / sizeof(g_led_cmds[0]); i++) {
        if (strcmp(cmd, g_led_cmds[i].cmd) == 0)
            return led_handle(op, g_led_cmds[i].color, g_led_cmds[i].on);
    }

    /* Absent backend (no rild/atci-service/audio sockets) -> ERROR promptly. */
    return RSP_ERROR;
}

static void set_echo(int fd, int echo);

static void handle_line(int fd, char *line, int *echo)
{
    char resp[RESP_MAX];
    int old_echo = *echo;
    int status = dispatch(line, resp, sizeof(resp), echo);
    char out[RESP_MAX + 64];
    size_t used = 0;

    if (*echo != old_echo)
        set_echo(fd, *echo);

    if (resp[0]) {
        size_t n = strlen(resp);
        if (n > sizeof(out) - 32)
            n = sizeof(out) - 32;
        memcpy(out, resp, n);
        used = n;
    }
    snprintf(out + used, sizeof(out) - used, "\r\n%s\r\n",
             status == RSP_OK ? "OK" : "ERROR");
    used = strlen(out);
    if (write_all(fd, out, used) != 0)
        log_msg("response write failed: %s", strerror(errno));

    if (g_reboot_pending) {
        g_reboot_pending = 0;
        pid_t pid = fork();
        if (pid == 0) {
            usleep(300000);
            sync();
            reboot(RB_AUTOBOOT);
            _exit(0);
        }
    }
}

static int open_tty(void)
{
    int fd;
    struct termios t;

    do {
        fd = open(TTY_GS0, O_RDWR | O_NOCTTY);
    } while (fd < 0 && errno == EINTR);
    if (fd < 0)
        return -1;

    memset(&t, 0, sizeof(t));
    if (tcgetattr(fd, &t) == 0) {
        t.c_lflag = ICANON | ECHO | IEXTEN;
        t.c_iflag |= ICRNL;
        t.c_oflag &= ~(OPOST | OLCUC | ONLRET | ONOCR | OCRNL);
        t.c_cc[VEOL] = 0x1a;
        t.c_cc[VEOL2] = 0x1b;
        tcsetattr(fd, TCSANOW, &t);
        tcflush(fd, TCIFLUSH);
    }
    return fd;
}

static void set_echo(int fd, int echo)
{
    struct termios t;
    if (tcgetattr(fd, &t) != 0)
        return;
    if (echo)
        t.c_lflag |= ECHO;
    else
        t.c_lflag &= ~ECHO;
    tcsetattr(fd, TCSANOW, &t);
}

int main(void)
{
    int echo = 1;
    int fd;
    char buf[2048];
    char line[2048];

    signal(SIGPIPE, SIG_IGN);
    signal(SIGCHLD, SIG_IGN);
    version_get();
    log_msg("atcid-daemon start");

    while (1) {
        fd = open_tty();
        if (fd < 0) {
            usleep(500000);
            continue;
        }
        log_msg("opened %s", TTY_GS0);
        size_t line_len = 0;
        for (;;) {
            ssize_t n = read(fd, buf, sizeof(buf));
            if (n <= 0) {
                if (n < 0 && errno == EINTR)
                    continue;
                log_msg("read from %s failed (%s), reopening",
                        TTY_GS0, n == 0 ? "eof" : strerror(errno));
                close(fd);
                sleep(1);
                break;
            }
            for (ssize_t i = 0; i < n; i++) {
                char c = buf[i];
                if (c == '\r' || c == '\n') {
                    if (line_len > 0) {
                        line[line_len] = '\0';
                        handle_line(fd, line, &echo);
                        line_len = 0;
                    }
                } else if (line_len + 1 < sizeof(line)) {
                    line[line_len++] = c;
                }
            }
        }
    }
    return 0;
}
