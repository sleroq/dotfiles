#include <alsa/asoundlib.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/i2c-dev.h>
#include <linux/input.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>

#define TOF_ENABLE_PATH "/sys/devices/virtual/input/input0/enable_ps_sensor"
#define TOF_DELAY_PATH "/sys/devices/virtual/input/input0/set_delay_ms"
#define MIC_MUTE_PATH "/run/mic-muted"

#define SN3236_BUS "/dev/i2c-0"
#define SN3236_ADDR 0x3c
#define REG_SHUTDOWN 0x00
#define REG_PWM_BASE 0x01
#define REG_UPDATE 0x25
#define REG_LED_CTRL_BASE 0x26

/* VL53L0X stmvl53l0 driver ABS codes */
#define TOF_ABS_MM ABS_HAT1X     /* 0x12: RangeMilliMeter */
#define TOF_ABS_STATUS ABS_HAT1Y /* 0x13: RangeStatus (0 = valid) */

#define HAND_MIN_MM 50
#define HAND_MAX_MM 340
#define HAND_DETECT_MAX_MM 390
#define HAND_ENGAGE_MS 180
#define HAND_RELEASE_MS 350
#define LED_HOLD_MS 700
#define LONG_PRESS_MS 1000
#define VOL_EMA_ALPHA 0.28f

/* Physical zone order on YNDX-0004 SN3236 (6 RGB LEDs, BGR byte order). */
static const int ZONE_SLOT[6] = {0, 5, 4, 3, 2, 1};

static volatile sig_atomic_t g_stop = 0;

static void on_signal(int sig) {
  (void)sig;
  g_stop = 1;
}

static int64_t now_ms(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (int64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

static void write_sysfs(const char *path, const char *val) {
  int fd = open(path, O_WRONLY);
  if (fd < 0) {
    return;
  }
  ssize_t n = write(fd, val, strlen(val));
  (void)n;
  close(fd);
}

/* --- SN3236 LED ring --- */

struct led_ring {
  int fd;
  bool awake;
};

static int led_write_regs(int fd, uint8_t reg, const uint8_t *data, size_t len) {
  uint8_t buf[32];
  if (len + 1 > sizeof(buf)) {
    return -1;
  }
  buf[0] = reg;
  memcpy(buf + 1, data, len);
  return write(fd, buf, len + 1) == (ssize_t)(len + 1) ? 0 : -1;
}

static void led_open(struct led_ring *led) {
  led->fd = open(SN3236_BUS, O_RDWR);
  led->awake = false;
  if (led->fd >= 0 && ioctl(led->fd, I2C_SLAVE, SN3236_ADDR) < 0) {
    close(led->fd);
    led->fd = -1;
  }
}

static void led_ensure_awake(struct led_ring *led) {
  if (led->fd < 0 || led->awake) {
    return;
  }
  uint8_t one = 0x01;
  uint8_t enable[18];
  memset(enable, 0x01, sizeof(enable));
  if (led_write_regs(led->fd, REG_SHUTDOWN, &one, 1) == 0 &&
      led_write_regs(led->fd, REG_LED_CTRL_BASE, enable, sizeof(enable)) == 0) {
    led->awake = true;
  }
}

static void led_off(struct led_ring *led) {
  if (led->fd < 0) {
    return;
  }
  uint8_t zeros[18];
  uint8_t latch = 0xaa;
  uint8_t zero = 0x00;
  memset(zeros, 0, sizeof(zeros));
  led_write_regs(led->fd, REG_PWM_BASE, zeros, sizeof(zeros));
  led_write_regs(led->fd, REG_UPDATE, &latch, 1);
  led_write_regs(led->fd, REG_SHUTDOWN, &zero, 1);
  led->awake = false;
}

static void led_solid(struct led_ring *led, uint8_t r, uint8_t g, uint8_t b) {
  if (led->fd < 0) {
    return;
  }
  led_ensure_awake(led);
  uint8_t pwm[18];
  for (int i = 0; i < 6; i++) {
    pwm[i * 3 + 0] = b;
    pwm[i * 3 + 1] = g;
    pwm[i * 3 + 2] = r;
  }
  uint8_t latch = 0xaa;
  led_write_regs(led->fd, REG_PWM_BASE, pwm, sizeof(pwm));
  led_write_regs(led->fd, REG_UPDATE, &latch, 1);
}

/* Render 0..100% volume smoothly across the 6 RGB LEDs in cyan-white. */
static void led_show_volume(struct led_ring *led, int pct) {
  if (led->fd < 0) {
    return;
  }
  if (pct <= 0) {
    led_solid(led, 18, 4, 4);
    return;
  }
  led_ensure_awake(led);
  uint8_t pwm[18];
  memset(pwm, 0, sizeof(pwm));

  float lit = ((float)pct / 100.0f) * 6.0f;
  for (int i = 0; i < 6; i++) {
    float frac = lit - (float)i;
    if (frac < 0.0f) {
      frac = 0.0f;
    } else if (frac > 1.0f) {
      frac = 1.0f;
    }
    int slot = ZONE_SLOT[i];
    pwm[slot * 3 + 0] = (uint8_t)(frac * 150.0f); /* B */
    pwm[slot * 3 + 1] = (uint8_t)(frac * 120.0f); /* G */
    pwm[slot * 3 + 2] = (uint8_t)(frac * 35.0f);  /* R */
  }
  uint8_t latch = 0xaa;
  led_write_regs(led->fd, REG_PWM_BASE, pwm, sizeof(pwm));
  led_write_regs(led->fd, REG_UPDATE, &latch, 1);
}

/* --- ALSA Master mixer --- */

struct mixer_ctl {
  snd_mixer_t *handle;
  snd_mixer_elem_t *elem;
  long min_val;
  long max_val;
};

static bool mixer_open(struct mixer_ctl *m) {
  memset(m, 0, sizeof(*m));
  if (snd_mixer_open(&m->handle, 0) < 0) {
    return false;
  }
  if (snd_mixer_attach(m->handle, "hw:0") < 0 ||
      snd_mixer_selem_register(m->handle, NULL, NULL) < 0 ||
      snd_mixer_load(m->handle) < 0) {
    snd_mixer_close(m->handle);
    m->handle = NULL;
    return false;
  }
  snd_mixer_selem_id_t *sid = NULL;
  snd_mixer_selem_id_alloca(&sid);
  snd_mixer_selem_id_set_index(sid, 0);
  snd_mixer_selem_id_set_name(sid, "Master");
  m->elem = snd_mixer_find_selem(m->handle, sid);
  if (!m->elem) {
    snd_mixer_close(m->handle);
    m->handle = NULL;
    return false;
  }
  snd_mixer_selem_get_playback_volume_range(m->elem, &m->min_val, &m->max_val);
  return true;
}

static int mixer_get_pct(struct mixer_ctl *m) {
  if (!m->elem && !mixer_open(m)) {
    return 80;
  }
  snd_mixer_handle_events(m->handle);
  long val = 0;
  if (snd_mixer_selem_get_playback_volume(m->elem, SND_MIXER_SCHN_FRONT_LEFT, &val) < 0) {
    return 80;
  }
  long span = m->max_val - m->min_val;
  if (span <= 0) {
    return 80;
  }
  return (int)(((val - m->min_val) * 100 + span / 2) / span);
}

static void mixer_set_pct(struct mixer_ctl *m, int pct) {
  if (pct < 0) {
    pct = 0;
  } else if (pct > 100) {
    pct = 100;
  }
  if (!m->elem && !mixer_open(m)) {
    return;
  }
  long span = m->max_val - m->min_val;
  long val = m->min_val + (span * pct + 50) / 100;
  snd_mixer_selem_set_playback_volume_all(m->elem, val);
}

/* --- Input device discovery by name --- */

static int open_input_by_name(const char *substr) {
  char path[64];
  char name[128];
  for (int i = 0; i < 16; i++) {
    snprintf(path, sizeof(path), "/dev/input/event%d", i);
    int fd = open(path, O_RDONLY | O_NONBLOCK);
    if (fd < 0) {
      continue;
    }
    memset(name, 0, sizeof(name));
    if (ioctl(fd, EVIOCGNAME(sizeof(name) - 1), name) >= 0 && strstr(name, substr) != NULL) {
      return fd;
    }
    close(fd);
  }
  return -1;
}

static void set_mic_muted(bool muted) {
  if (muted) {
    int fd = open(MIC_MUTE_PATH, O_CREAT | O_WRONLY | O_TRUNC, 0644);
    if (fd >= 0) {
      close(fd);
    }
  } else {
    unlink(MIC_MUTE_PATH);
  }
}

static void restore_idle_led(struct led_ring *led, bool spk_muted, bool mic_muted) {
  if (spk_muted) {
    led_solid(led, 45, 4, 0);
  } else if (mic_muted) {
    led_solid(led, 35, 0, 35);
  } else {
    led_off(led);
  }
}

int main(void) {
  signal(SIGINT, on_signal);
  signal(SIGTERM, on_signal);

  write_sysfs(TOF_DELAY_PATH, "30");
  write_sysfs(TOF_ENABLE_PATH, "1");

  struct led_ring led;
  led_open(&led);

  struct mixer_ctl mixer;
  mixer_open(&mixer);

  int tof_fd = open_input_by_name("VL53L0");
  int key_fd = open_input_by_name("adc_keypad");

  bool spk_muted = false;
  bool mic_muted = (access(MIC_MUTE_PATH, F_OK) == 0);
  int saved_vol = mixer_get_pct(&mixer);
  if (saved_vol <= 0) {
    saved_vol = 60;
  }
  int current_vol = saved_vol;

  /* VL53L0X gesture state */
  int tof_mm = 8190;
  int tof_status = 4;
  int64_t hand_first_seen = 0;
  int64_t hand_last_seen = 0;
  bool hand_active = false;
  float smooth_vol = (float)current_vol;

  /* Mute button press state */
  int64_t mute_down_at = 0;
  bool mute_long_handled = false;

  /* Temporary LED overlay timer */
  int64_t led_overlay_until = 0;

  while (!g_stop) {
    struct pollfd pfds[2];
    nfds_t nfds = 0;
    int tof_idx = -1, key_idx = -1;

    if (tof_fd >= 0) {
      tof_idx = (int)nfds;
      pfds[nfds].fd = tof_fd;
      pfds[nfds].events = POLLIN;
      nfds++;
    }
    if (key_fd >= 0) {
      key_idx = (int)nfds;
      pfds[nfds].fd = key_fd;
      pfds[nfds].events = POLLIN;
      nfds++;
    }

    int timeout_ms = (led_overlay_until > 0 || mute_down_at > 0 || hand_active) ? 100 : 1000;
    int ret = poll(pfds, nfds, timeout_ms);
    int64_t t = now_ms();

    if (ret > 0 && tof_idx >= 0 && (pfds[tof_idx].revents & POLLIN)) {
      struct input_event ev;
      while (read(tof_fd, &ev, sizeof(ev)) == (ssize_t)sizeof(ev)) {
        if (ev.type == EV_ABS) {
          if (ev.code == TOF_ABS_MM) {
            tof_mm = ev.value;
          } else if (ev.code == TOF_ABS_STATUS) {
            tof_status = ev.value;
          }
        } else if (ev.type == EV_SYN && ev.code == SYN_REPORT) {
          bool in_zone = (tof_status == 0 && tof_mm >= HAND_MIN_MM - 20 && tof_mm <= HAND_DETECT_MAX_MM);
          if (in_zone) {
            hand_last_seen = t;
            if (hand_first_seen == 0) {
              hand_first_seen = t;
            }
            if (!hand_active && (t - hand_first_seen) >= HAND_ENGAGE_MS) {
              hand_active = true;
              smooth_vol = (float)(spk_muted ? saved_vol : mixer_get_pct(&mixer));
            }
            if (hand_active) {
              int clamped = tof_mm;
              if (clamped < HAND_MIN_MM) {
                clamped = HAND_MIN_MM;
              } else if (clamped > HAND_MAX_MM) {
                clamped = HAND_MAX_MM;
              }
              float target = ((float)(clamped - HAND_MIN_MM) * 100.0f) / (float)(HAND_MAX_MM - HAND_MIN_MM);
              smooth_vol = smooth_vol * (1.0f - VOL_EMA_ALPHA) + target * VOL_EMA_ALPHA;
              int new_vol = (int)(smooth_vol + 0.5f);
              if (spk_muted || abs(new_vol - current_vol) >= 1) {
                spk_muted = false;
                current_vol = new_vol;
                saved_vol = (new_vol > 0) ? new_vol : saved_vol;
                mixer_set_pct(&mixer, current_vol);
              }
              led_show_volume(&led, current_vol);
              led_overlay_until = t + LED_HOLD_MS;
            }
          } else {
            if (!hand_active) {
              hand_first_seen = 0;
            } else if ((t - hand_last_seen) >= HAND_RELEASE_MS) {
              hand_active = false;
              hand_first_seen = 0;
            }
          }
        }
      }
    }

    if (ret > 0 && key_idx >= 0 && (pfds[key_idx].revents & POLLIN)) {
      struct input_event ev;
      while (read(key_fd, &ev, sizeof(ev)) == (ssize_t)sizeof(ev)) {
        if (ev.type != EV_KEY) {
          continue;
        }
        if (ev.code == KEY_MUTE) {
          if (ev.value == 1) {
            mute_down_at = t;
            mute_long_handled = false;
          } else if (ev.value == 0 && mute_down_at > 0) {
            if (!mute_long_handled) {
              /* Short press: toggle speaker mute */
              spk_muted = !spk_muted;
              if (spk_muted) {
                int v = mixer_get_pct(&mixer);
                if (v > 0) {
                  saved_vol = v;
                }
                current_vol = 0;
                mixer_set_pct(&mixer, 0);
              } else {
                current_vol = saved_vol;
                mixer_set_pct(&mixer, current_vol);
                led_show_volume(&led, current_vol);
                led_overlay_until = t + LED_HOLD_MS;
              }
              if (spk_muted) {
                led_overlay_until = 0;
                restore_idle_led(&led, spk_muted, mic_muted);
              }
            }
            mute_down_at = 0;
            mute_long_handled = false;
          }
        } else if ((ev.code == KEY_VOLUMEUP || ev.code == KEY_VOLUMEDOWN) && ev.value >= 1) {
          int delta = (ev.code == KEY_VOLUMEUP) ? 5 : -5;
          int base = spk_muted ? saved_vol : mixer_get_pct(&mixer);
          spk_muted = false;
          current_vol = base + delta;
          if (current_vol < 0) {
            current_vol = 0;
          } else if (current_vol > 100) {
            current_vol = 100;
          }
          if (current_vol > 0) {
            saved_vol = current_vol;
          }
          mixer_set_pct(&mixer, current_vol);
          led_show_volume(&led, current_vol);
          led_overlay_until = t + LED_HOLD_MS;
        }
      }
    }

    /* Long press on MUTE (~1s): toggle mic mute */
    if (mute_down_at > 0 && !mute_long_handled && (t - mute_down_at) >= LONG_PRESS_MS) {
      mute_long_handled = true;
      mic_muted = !mic_muted;
      set_mic_muted(mic_muted);
      if (mic_muted) {
        led_solid(&led, 120, 0, 120);
      } else {
        led_solid(&led, 0, 120, 40);
      }
      led_overlay_until = t + 500;
    }

    if (hand_active && (t - hand_last_seen) >= HAND_RELEASE_MS) {
      hand_active = false;
      hand_first_seen = 0;
    }

    if (led_overlay_until > 0 && t >= led_overlay_until && !hand_active) {
      led_overlay_until = 0;
      restore_idle_led(&led, spk_muted, mic_muted);
    }
  }

  write_sysfs(TOF_ENABLE_PATH, "0");
  led_off(&led);
  if (tof_fd >= 0) {
    close(tof_fd);
  }
  if (key_fd >= 0) {
    close(key_fd);
  }
  if (led.fd >= 0) {
    close(led.fd);
  }
  if (mixer.handle) {
    snd_mixer_close(mixer.handle);
  }
  return 0;
}
