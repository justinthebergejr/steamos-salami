// SPDX-License-Identifier: MIT
#define _GNU_SOURCE
#include <fcntl.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/utsname.h>
#include <unistd.h>

static bool mainline_salami(void)
{
    static const char expected[] = "oneplus,salami";
    char compatible[sizeof(expected)];
    int fd = open("/sys/firmware/devicetree/base/compatible", O_RDONLY | O_CLOEXEC);
    if (fd < 0)
        return false;

    ssize_t count = read(fd, compatible, sizeof(compatible));
    close(fd);
    return count == (ssize_t)sizeof(expected) && memcmp(compatible, expected, sizeof(expected)) == 0;
}

static bool downstream_cph2451(void)
{
    FILE *cmdline = fopen("/proc/cmdline", "r");
    if (!cmdline)
        return false;
    char *line = NULL;
    size_t capacity = 0;
    bool match = false;
    if (getline(&line, &capacity, cmdline) > 0) {
        for (char *word = strtok(line, " \t\n"); word; word = strtok(NULL, " \t\n")) {
            if (strcmp(word, "oplusboot.prjname=22861") == 0) {
                match = true;
                break;
            }
        }
    }
    free(line);
    fclose(cmdline);
    return match;
}

int main(void)
{
    bool proc_ready = mount("proc", "/proc", "proc", MS_NOSUID | MS_NODEV | MS_NOEXEC, NULL) == 0;
    bool sys_ready = mount("sysfs", "/sys", "sysfs", MS_NOSUID | MS_NODEV | MS_NOEXEC, NULL) == 0;
    bool dev_ready = mount("devtmpfs", "/dev", "devtmpfs", MS_NOSUID | MS_NOEXEC, NULL) == 0;
    bool salami = (sys_ready && mainline_salami()) || (proc_ready && downstream_cph2451());
    struct utsname kernel = {0};
    uname(&kernel);

    char message[256];
    snprintf(message, sizeof(message),
             "SalamiOS diagnostic PID 1: board=%s arch=%s proc=%s sysfs=%s devtmpfs=%s\r\n",
             salami ? "salami" : "other", kernel.machine,
             proc_ready ? "ok" : "failed", sys_ready ? "ok" : "failed",
             dev_ready ? "ok" : "failed");
    fputs(message, stdout);
    fflush(stdout);
    FILE *kmsg = fopen("/dev/kmsg", "w");
    if (kmsg) {
        fprintf(kmsg, "<6>%s", message);
        fclose(kmsg);
    }

    if (salami) {
        // Repeat the marker so a host can open the USB serial port after enumeration.
        for (unsigned int second = 0; second < 90; ++second) {
            int serial = open("/dev/ttyGS0", O_WRONLY | O_NOCTTY | O_NONBLOCK | O_CLOEXEC);
            if (serial >= 0) {
                ssize_t sent = write(serial, message, strlen(message));
                if (sent < 0 && second == 0)
                    perror("USB serial write");
                close(serial);
            }
            sleep(1);
        }
    }

    puts("SalamiOS diagnostic restarting");
    fflush(stdout);
    if (reboot(RB_AUTOBOOT) < 0)
        perror("reboot");
    for (;;)
        pause();
}
