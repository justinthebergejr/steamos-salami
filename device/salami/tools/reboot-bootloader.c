// SPDX-License-Identifier: MIT
// Reboot into the bootloader's fastboot mode (reboot reason "bootloader",
// handled by the kernel's nvmem reboot-mode driver). Static AArch64 helper.
#include <linux/reboot.h>
#include <sys/syscall.h>
#include <unistd.h>
#include <stdio.h>

int main(void)
{
    sync();
    syscall(SYS_reboot, LINUX_REBOOT_MAGIC1, LINUX_REBOOT_MAGIC2,
            LINUX_REBOOT_CMD_RESTART2, "bootloader");
    perror("reboot");
    return 1;
}
