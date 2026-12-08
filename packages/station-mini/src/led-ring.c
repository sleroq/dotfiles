#include <fcntl.h>
#include <linux/i2c-dev.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

#define SN3236_BUS "/dev/i2c-0"
#define SN3236_ADDR 0x3c

#define REG_SHUTDOWN 0x00
#define REG_PWM_BASE 0x01
#define REG_UPDATE 0x25
#define REG_LED_CTRL_BASE 0x26

/* Physical zone order on YNDX-0004 SN3236 (6 RGB LEDs, BGR byte order). */
static const int ZONE_SLOT[6] = {0, 5, 4, 3, 2, 1};

static int write_regs(int fd, uint8_t reg, const uint8_t *data, size_t len) {
  uint8_t buf[32];
  if (len + 1 > sizeof(buf)) {
    return -1;
  }
  buf[0] = reg;
  memcpy(buf + 1, data, len);
  return write(fd, buf, len + 1) == (ssize_t)(len + 1) ? 0 : -1;
}

static int parse_rgb(const char *hex, uint8_t *r, uint8_t *g, uint8_t *b) {
  if (hex[0] == '#') {
    hex++;
  }
  if (strlen(hex) != 6) {
    return -1;
  }
  char *end = NULL;
  unsigned long v = strtoul(hex, &end, 16);
  if (end == NULL || *end != '\0') {
    return -1;
  }
  *r = (uint8_t)((v >> 16) & 0xff);
  *g = (uint8_t)((v >> 8) & 0xff);
  *b = (uint8_t)(v & 0xff);
  return 0;
}

static int init_chip(int fd) {
  uint8_t one = 0x01;
  uint8_t enable[18];
  memset(enable, 0x01, sizeof(enable));
  if (write_regs(fd, REG_SHUTDOWN, &one, 1) < 0) {
    return -1;
  }
  return write_regs(fd, REG_LED_CTRL_BASE, enable, sizeof(enable));
}

static int apply_frame(int fd, const uint8_t pwm[18]) {
  uint8_t latch = 0xaa;
  if (write_regs(fd, REG_PWM_BASE, pwm, 18) < 0) {
    return -1;
  }
  return write_regs(fd, REG_UPDATE, &latch, 1);
}

int main(int argc, char **argv) {
  if (argc < 2) {
    fprintf(stderr,
            "usage:\n"
            "  led-ring off\n"
            "  led-ring solid RRGGBB [scale 0..255]\n"
            "  led-ring ring C1 C2 C3 C4 C5 C6\n");
    return 2;
  }

  int fd = open(SN3236_BUS, O_RDWR);
  if (fd < 0) {
    perror("open " SN3236_BUS);
    return 1;
  }
  if (ioctl(fd, I2C_SLAVE, SN3236_ADDR) < 0) {
    perror("ioctl I2C_SLAVE");
    close(fd);
    return 1;
  }

  uint8_t pwm[18];
  memset(pwm, 0, sizeof(pwm));

  if (strcmp(argv[1], "off") == 0) {
    if (init_chip(fd) < 0 || apply_frame(fd, pwm) < 0) {
      perror("sn3236 off");
      close(fd);
      return 1;
    }
    uint8_t zero = 0x00;
    write_regs(fd, REG_SHUTDOWN, &zero, 1);
    close(fd);
    return 0;
  }

  if (strcmp(argv[1], "solid") == 0 && argc >= 3) {
    uint8_t r = 0, g = 0, b = 0;
    if (parse_rgb(argv[2], &r, &g, &b) < 0) {
      fprintf(stderr, "invalid hex color: %s\n", argv[2]);
      close(fd);
      return 2;
    }
    unsigned scale = (argc >= 4) ? (unsigned)strtoul(argv[3], NULL, 10) : 255;
    if (scale > 255) {
      scale = 255;
    }
    r = (uint8_t)((r * scale) / 255);
    g = (uint8_t)((g * scale) / 255);
    b = (uint8_t)((b * scale) / 255);
    for (int i = 0; i < 6; i++) {
      pwm[i * 3 + 0] = b;
      pwm[i * 3 + 1] = g;
      pwm[i * 3 + 2] = r;
    }
  } else if (strcmp(argv[1], "ring") == 0 && argc == 8) {
    for (int i = 0; i < 6; i++) {
      uint8_t r = 0, g = 0, b = 0;
      if (parse_rgb(argv[2 + i], &r, &g, &b) < 0) {
        fprintf(stderr, "invalid hex color: %s\n", argv[2 + i]);
        close(fd);
        return 2;
      }
      int slot = ZONE_SLOT[i];
      pwm[slot * 3 + 0] = b;
      pwm[slot * 3 + 1] = g;
      pwm[slot * 3 + 2] = r;
    }
  } else {
    fprintf(stderr, "invalid arguments\n");
    close(fd);
    return 2;
  }

  if (init_chip(fd) < 0 || apply_frame(fd, pwm) < 0) {
    perror("sn3236 write");
    close(fd);
    return 1;
  }

  close(fd);
  return 0;
}
