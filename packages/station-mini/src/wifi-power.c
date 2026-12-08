#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

#define SDIO_POWER_UP _IO('m', 3)
#define SDIO_POWER_DOWN _IO('m', 4)

int main(int argc, char **argv) {
  unsigned long req = SDIO_POWER_UP;
  if (argc > 1 && strcmp(argv[1], "off") == 0) {
    req = SDIO_POWER_DOWN;
  }

  int fd = open("/dev/wifi_power", O_RDWR);
  if (fd < 0) {
    perror("open /dev/wifi_power");
    return 1;
  }

  if (ioctl(fd, req) < 0) {
    perror("ioctl /dev/wifi_power");
    close(fd);
    return 1;
  }

  close(fd);
  return 0;
}
