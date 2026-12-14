#include <alsa/asoundlib.h>
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/i2c-dev.h>
#include <math.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <pthread.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

#define DEFAULT_PORT 7800
#define MAX_FRAME_LEN 65536

/* Wire frame types */
#define FRAME_PING 0x00
#define FRAME_MIC_PCM 0x01
#define FRAME_EVENT 0x02
#define FRAME_SPK_PCM 0x10
#define FRAME_SPK_START 0x11
#define FRAME_SPK_END 0x12
#define FRAME_SPK_STOP 0x13
#define FRAME_LED_STATE 0x14
#define FRAME_CHIME 0x15

/* Mic capture (48 kHz 4-ch S32_LE dsnoop -> filtered + AGC 16 kHz mono s16le) */
#define MIC_HW_RATE 48000
#define MIC_HW_CHANNELS 4
#define MIC_DECIM 3
#define MIC_OUT_FRAMES 512
#define MIC_HW_FRAMES (MIC_OUT_FRAMES * MIC_DECIM)
#define MIC_TARGET_RMS 0.12f
#define MIC_NOISE_GATE_RMS 0.00012f
#define MIC_GAIN_MIN 8.0f
#define MIC_GAIN_IDLE 64.0f
#define MIC_GAIN_MAX 256.0f
#define MIC_MUTE_PATH "/run/mic-muted"

/* SN3236 6-RGB LED ring */
#define SN3236_BUS "/dev/i2c-0"
#define SN3236_ADDR 0x3c
#define REG_SHUTDOWN 0x00
#define REG_PWM_BASE 0x01
#define REG_UPDATE 0x25
#define REG_LED_CTRL_BASE 0x26
static const int ZONE_SLOT[6] = {0, 5, 4, 3, 2, 1};

/* Playback ring buffer (256 KiB ~ 5.3s at 24 kHz mono s16le) */
#define SPK_RING_CAP (256 * 1024)

typedef enum {
  LED_IDLE = 0,
  LED_LISTENING,
  LED_THINKING,
  LED_SPEAKING,
  LED_ALERT,
  LED_ERROR,
} led_mode_t;

static volatile sig_atomic_t g_stop = 0;

/* Active client socket + serialized writes */
static pthread_mutex_t g_tx_mu = PTHREAD_MUTEX_INITIALIZER;
static int g_client_fd = -1;
static volatile int g_client_gen = 0;

/* LED animation state */
static pthread_mutex_t g_led_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t g_led_cv = PTHREAD_COND_INITIALIZER;
static led_mode_t g_led_mode = LED_IDLE;

/* Playback queue state */
static pthread_mutex_t g_spk_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t g_spk_cv = PTHREAD_COND_INITIALIZER;
static uint8_t g_spk_ring[SPK_RING_CAP];
static size_t g_spk_head = 0;
static size_t g_spk_tail = 0;
static size_t g_spk_used = 0;
static bool g_spk_active = false;
static bool g_spk_eof = false;
static bool g_spk_abort = false;
static uint32_t g_spk_id = 0;
static uint32_t g_spk_rate = 24000;
static int g_spk_chime = 0; /* 1=wake, 2=done, 3=error */

static void on_signal(int sig) {
  (void)sig;
  g_stop = 1;
}

static uint32_t read_u32le(const uint8_t *p) {
  return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static void write_u32le(uint8_t *p, uint32_t v) {
  p[0] = (uint8_t)(v & 0xff);
  p[1] = (uint8_t)((v >> 8) & 0xff);
  p[2] = (uint8_t)((v >> 16) & 0xff);
  p[3] = (uint8_t)((v >> 24) & 0xff);
}

static int write_exact(int fd, const void *buf, size_t len) {
  const uint8_t *p = (const uint8_t *)buf;
  size_t off = 0;
  while (off < len) {
    ssize_t n = send(fd, p + off, len - off, MSG_NOSIGNAL);
    if (n > 0) {
      off += (size_t)n;
      continue;
    }
    if (n < 0 && errno == EINTR) {
      continue;
    }
    return -1;
  }
  return 0;
}

static int read_exact(int fd, void *buf, size_t len) {
  uint8_t *p = (uint8_t *)buf;
  size_t off = 0;
  while (off < len) {
    ssize_t n = recv(fd, p + off, len - off, 0);
    if (n > 0) {
      off += (size_t)n;
      continue;
    }
    if (n < 0 && errno == EINTR) {
      if (g_stop) {
        return -1;
      }
      continue;
    }
    return -1;
  }
  return 0;
}

static int send_frame(uint8_t type, const void *payload, uint32_t len) {
  uint8_t hdr[5];
  hdr[0] = type;
  write_u32le(hdr + 1, len);

  pthread_mutex_lock(&g_tx_mu);
  int fd = g_client_fd;
  int rc = -1;
  if (fd >= 0) {
    rc = write_exact(fd, hdr, sizeof(hdr));
    if (rc == 0 && len > 0) {
      rc = write_exact(fd, payload, len);
    }
  }
  pthread_mutex_unlock(&g_tx_mu);
  return rc;
}

static void send_event(const char *json) {
  (void)send_frame(FRAME_EVENT, json, (uint32_t)strlen(json));
}

/* ---------------- SN3236 LED Ring ---------------- */

static int i2c_write_regs(int fd, uint8_t reg, const uint8_t *data, size_t len) {
  uint8_t buf[32];
  if (len + 1 > sizeof(buf)) {
    return -1;
  }
  buf[0] = reg;
  memcpy(buf + 1, data, len);
  return write(fd, buf, len + 1) == (ssize_t)(len + 1) ? 0 : -1;
}

static int sn3236_open(void) {
  int fd = open(SN3236_BUS, O_RDWR);
  if (fd < 0) {
    return -1;
  }
  if (ioctl(fd, I2C_SLAVE, SN3236_ADDR) < 0) {
    close(fd);
    return -1;
  }
  return fd;
}

static void sn3236_apply(int fd, const uint8_t pwm[18], bool on) {
  if (fd < 0) {
    return;
  }
  if (!on) {
    uint8_t zeros[18] = {0};
    uint8_t latch = 0xaa;
    uint8_t zero = 0x00;
    (void)i2c_write_regs(fd, REG_PWM_BASE, zeros, sizeof(zeros));
    (void)i2c_write_regs(fd, REG_UPDATE, &latch, 1);
    (void)i2c_write_regs(fd, REG_SHUTDOWN, &zero, 1);
    return;
  }
  uint8_t one = 0x01;
  uint8_t enable[18];
  memset(enable, 0x01, sizeof(enable));
  uint8_t latch = 0xaa;
  (void)i2c_write_regs(fd, REG_SHUTDOWN, &one, 1);
  (void)i2c_write_regs(fd, REG_LED_CTRL_BASE, enable, sizeof(enable));
  (void)i2c_write_regs(fd, REG_PWM_BASE, pwm, 18);
  (void)i2c_write_regs(fd, REG_UPDATE, &latch, 1);
}

static void set_zone(uint8_t pwm[18], int zone, uint8_t r, uint8_t g, uint8_t b) {
  int slot = ZONE_SLOT[zone % 6];
  pwm[slot * 3 + 0] = b;
  pwm[slot * 3 + 1] = g;
  pwm[slot * 3 + 2] = r;
}

static void set_led_mode(led_mode_t mode) {
  pthread_mutex_lock(&g_led_mu);
  g_led_mode = mode;
  pthread_cond_signal(&g_led_cv);
  pthread_mutex_unlock(&g_led_mu);
}

static void *led_thread(void *arg) {
  (void)arg;
  int i2c = sn3236_open();
  int frame = 0;
  bool was_on = false;

  while (!g_stop) {
    pthread_mutex_lock(&g_led_mu);
    while (!g_stop && g_led_mode == LED_IDLE) {
      if (was_on) {
        uint8_t off[18] = {0};
        sn3236_apply(i2c, off, false);
        was_on = false;
      }
      pthread_cond_wait(&g_led_cv, &g_led_mu);
    }
    led_mode_t mode = g_led_mode;
    pthread_mutex_unlock(&g_led_mu);

    if (g_stop) {
      break;
    }

    uint8_t pwm[18] = {0};
    double t = (double)frame * 0.05;
    if (mode == LED_LISTENING) {
      /* Miku teal #39C5BB smooth breathing */
      double s = 0.45 + 0.55 * (0.5 + 0.5 * sin(t * 4.5));
      for (int i = 0; i < 6; i++) {
        set_zone(pwm, i, (uint8_t)(57 * s), (uint8_t)(197 * s), (uint8_t)(187 * s));
      }
    } else if (mode == LED_THINKING) {
      /* Miku teal rotating comet */
      int head = (frame / 2) % 6;
      for (int i = 0; i < 6; i++) {
        int dist = (head - i + 6) % 6;
        double s = (dist == 0) ? 1.0 : (dist == 1) ? 0.45 : (dist == 2) ? 0.15 : 0.04;
        set_zone(pwm, i, (uint8_t)(57 * s), (uint8_t)(197 * s), (uint8_t)(187 * s));
      }
    } else if (mode == LED_SPEAKING) {
      /* Soft cyan-teal shimmer */
      for (int i = 0; i < 6; i++) {
        double phase = t * 6.0 + (double)i * 1.05;
        double s = 0.35 + 0.65 * (0.5 + 0.5 * sin(phase));
        set_zone(pwm, i, (uint8_t)(80 * s), (uint8_t)(220 * s), (uint8_t)(210 * s));
      }
    } else if (mode == LED_ALERT) {
      /* Miku teal + pink alternating pulse */
      double s = 0.3 + 0.7 * (0.5 + 0.5 * sin(t * 5.0));
      for (int i = 0; i < 6; i++) {
        if ((i + (frame / 6)) % 2 == 0) {
          set_zone(pwm, i, (uint8_t)(57 * s), (uint8_t)(197 * s), (uint8_t)(187 * s));
        } else {
          set_zone(pwm, i, (uint8_t)(220 * s), (uint8_t)(50 * s), (uint8_t)(130 * s));
        }
      }
    } else if (mode == LED_ERROR) {
      double s = 0.3 + 0.7 * (0.5 + 0.5 * sin(t * 8.0));
      for (int i = 0; i < 6; i++) {
        set_zone(pwm, i, (uint8_t)(220 * s), (uint8_t)(30 * s), (uint8_t)(40 * s));
      }
    }

    if (i2c < 0) {
      i2c = sn3236_open();
    }
    sn3236_apply(i2c, pwm, true);
    was_on = true;
    frame++;
    usleep(50000);
  }

  if (i2c >= 0) {
    uint8_t off[18] = {0};
    sn3236_apply(i2c, off, false);
    close(i2c);
  }
  return NULL;
}

/* ---------------- ALSA Helpers ---------------- */

static snd_pcm_t *open_pcm(const char *name, snd_pcm_stream_t stream, snd_pcm_format_t fmt,
                           unsigned int rate, unsigned int channels, snd_pcm_uframes_t period,
                           snd_pcm_uframes_t buffer) {
  snd_pcm_t *pcm = NULL;
  if (snd_pcm_open(&pcm, name, stream, 0) < 0) {
    return NULL;
  }

  snd_pcm_hw_params_t *hw = NULL;
  snd_pcm_hw_params_alloca(&hw);
  if (snd_pcm_hw_params_any(pcm, hw) < 0 ||
      snd_pcm_hw_params_set_access(pcm, hw, SND_PCM_ACCESS_RW_INTERLEAVED) < 0 ||
      snd_pcm_hw_params_set_format(pcm, hw, fmt) < 0 ||
      snd_pcm_hw_params_set_channels(pcm, hw, channels) < 0) {
    snd_pcm_close(pcm);
    return NULL;
  }

  unsigned int actual_rate = rate;
  if (snd_pcm_hw_params_set_rate_near(pcm, hw, &actual_rate, NULL) < 0) {
    snd_pcm_close(pcm);
    return NULL;
  }

  snd_pcm_hw_params_set_period_size_near(pcm, hw, &period, NULL);
  snd_pcm_hw_params_set_buffer_size_near(pcm, hw, &buffer);

  if (snd_pcm_hw_params(pcm, hw) < 0 || snd_pcm_prepare(pcm) < 0) {
    snd_pcm_close(pcm);
    return NULL;
  }
  return pcm;
}

static int pcm_write_all(snd_pcm_t *pcm, const int16_t *samples, snd_pcm_uframes_t frames,
                         unsigned int channels) {
  snd_pcm_uframes_t off = 0;
  while (off < frames && !g_stop) {
    snd_pcm_sframes_t n = snd_pcm_writei(pcm, samples + off * channels, frames - off);
    if (n > 0) {
      off += (snd_pcm_uframes_t)n;
      continue;
    }
    if (n == -EPIPE || n == -ESTRPIPE) {
      if (snd_pcm_recover(pcm, (int)n, 1) < 0) {
        return -1;
      }
      continue;
    }
    if (n == -EINTR) {
      continue;
    }
    return -1;
  }
  return 0;
}

static void play_synth_chime(int kind) {
  const unsigned int rate = 24000;
  snd_pcm_t *pcm = open_pcm("speaker", SND_PCM_STREAM_PLAYBACK, SND_PCM_FORMAT_S16_LE, rate, 1, 512, 2048);
  if (!pcm) {
    return;
  }

  /* Two-tone soft sine chime (wake: A5->E6, done: E6->A5, error: C4->C4) */
  double f1 = (kind == 1) ? 880.0 : (kind == 2) ? 1318.5 : 261.6;
  double f2 = (kind == 1) ? 1318.5 : (kind == 2) ? 880.0 : 220.0;
  const size_t total = rate / 6; /* ~166 ms */
  int16_t buf[4096];
  size_t half = total / 2;

  for (size_t i = 0; i < total && i < 4096; i++) {
    double f = (i < half) ? f1 : f2;
    size_t local = (i < half) ? i : (i - half);
    double env = sin(M_PI * (double)local / (double)half);
    double sample = sin(2.0 * M_PI * f * (double)i / (double)rate) * env * 9000.0;
    buf[i] = (int16_t)sample;
  }

  (void)pcm_write_all(pcm, buf, (snd_pcm_uframes_t)(total < 4096 ? total : 4096), 1);
  snd_pcm_drain(pcm);
  snd_pcm_close(pcm);
}

/* ---------------- Playback Thread ---------------- */

static void spk_reset_locked(void) {
  g_spk_head = 0;
  g_spk_tail = 0;
  g_spk_used = 0;
  g_spk_active = false;
  g_spk_eof = false;
}

static void *spk_thread(void *arg) {
  (void)arg;
  snd_pcm_t *pcm = NULL;
  uint32_t open_rate = 0;
  uint8_t chunk[2048];

  while (!g_stop) {
    pthread_mutex_lock(&g_spk_mu);
    while (!g_stop && !g_spk_abort && g_spk_chime == 0 && !g_spk_active) {
      pthread_cond_wait(&g_spk_cv, &g_spk_mu);
    }

    int chime = g_spk_chime;
    g_spk_chime = 0;

    if (g_spk_abort) {
      g_spk_abort = false;
      spk_reset_locked();
      pthread_mutex_unlock(&g_spk_mu);
      if (pcm) {
        snd_pcm_drop(pcm);
        snd_pcm_close(pcm);
        pcm = NULL;
        open_rate = 0;
      }
      send_event("{\"event\":\"playback_stopped\"}");
      continue;
    }

    if (chime != 0 && !g_spk_active) {
      pthread_mutex_unlock(&g_spk_mu);
      play_synth_chime(chime);
      continue;
    }

    if (!g_spk_active) {
      pthread_mutex_unlock(&g_spk_mu);
      continue;
    }

    uint32_t rate = g_spk_rate;
    uint32_t utt_id = g_spk_id;

    while (!g_stop && !g_spk_abort && g_spk_used < 2 && !g_spk_eof) {
      pthread_cond_wait(&g_spk_cv, &g_spk_mu);
    }

    if (g_spk_abort) {
      g_spk_abort = false;
      spk_reset_locked();
      pthread_mutex_unlock(&g_spk_mu);
      if (pcm) {
        snd_pcm_drop(pcm);
        snd_pcm_close(pcm);
        pcm = NULL;
        open_rate = 0;
      }
      send_event("{\"event\":\"playback_stopped\"}");
      continue;
    }

    size_t avail = g_spk_used & ~(size_t)1; /* whole s16le samples */
    size_t take = avail < sizeof(chunk) ? avail : sizeof(chunk);
    for (size_t i = 0; i < take; i++) {
      chunk[i] = g_spk_ring[g_spk_tail];
      g_spk_tail = (g_spk_tail + 1) % SPK_RING_CAP;
    }
    g_spk_used -= take;
    bool finished = (g_spk_eof && g_spk_used < 2);
    if (finished) {
      spk_reset_locked();
    }
    pthread_cond_signal(&g_spk_cv);
    pthread_mutex_unlock(&g_spk_mu);

    if (take > 0) {
      if (!pcm || open_rate != rate) {
        if (pcm) {
          snd_pcm_close(pcm);
        }
        pcm = open_pcm("speaker", SND_PCM_STREAM_PLAYBACK, SND_PCM_FORMAT_S16_LE, rate, 1, 512, 4096);
        open_rate = pcm ? rate : 0;
      }
      if (pcm) {
        if (pcm_write_all(pcm, (const int16_t *)chunk, (snd_pcm_uframes_t)(take / 2), 1) < 0) {
          snd_pcm_close(pcm);
          pcm = NULL;
          open_rate = 0;
        }
      }
    }

    if (finished) {
      if (pcm) {
        snd_pcm_drain(pcm);
        snd_pcm_close(pcm);
        pcm = NULL;
        open_rate = 0;
      }
      char ev[64];
      snprintf(ev, sizeof(ev), "{\"event\":\"playback_done\",\"id\":%u}", utt_id);
      send_event(ev);
    }
  }

  if (pcm) {
    snd_pcm_close(pcm);
  }
  return NULL;
}

/* ---------------- Mic Capture Thread ---------------- */

typedef struct {
  float b0, b1, b2, a1, a2;
  float z1, z2;
} biquad_t;

static void biquad_reset(biquad_t *q) {
  q->z1 = 0.0f;
  q->z2 = 0.0f;
}

static void biquad_init_hpf(biquad_t *q, double fc, double fs) {
  double k = tan(M_PI * fc / fs);
  double sq2 = 1.4142135623730951;
  double norm = 1.0 / (1.0 + sq2 * k + k * k);
  q->b0 = (float)norm;
  q->b1 = (float)(-2.0 * norm);
  q->b2 = (float)norm;
  q->a1 = (float)(2.0 * (k * k - 1.0) * norm);
  q->a2 = (float)((1.0 - sq2 * k + k * k) * norm);
  biquad_reset(q);
}

static void biquad_init_lpf(biquad_t *q, double fc, double fs) {
  double k = tan(M_PI * fc / fs);
  double sq2 = 1.4142135623730951;
  double norm = 1.0 / (1.0 + sq2 * k + k * k);
  q->b0 = (float)(k * k * norm);
  q->b1 = (float)(2.0 * k * k * norm);
  q->b2 = (float)(k * k * norm);
  q->a1 = (float)(2.0 * (k * k - 1.0) * norm);
  q->a2 = (float)((1.0 - sq2 * k + k * k) * norm);
  biquad_reset(q);
}

static inline float biquad_step(biquad_t *q, float x) {
  float y = q->b0 * x + q->z1;
  q->z1 = q->b1 * x - q->a1 * y + q->z2;
  q->z2 = q->b2 * x - q->a2 * y;
  return y;
}

static void *mic_thread(void *arg) {
  (void)arg;
  int32_t hw_buf[MIC_HW_FRAMES * MIC_HW_CHANNELS];
  float decim_buf[MIC_OUT_FRAMES];
  int16_t out_buf[MIC_OUT_FRAMES];
  biquad_t hpf, lpf1, lpf2;
  biquad_init_hpf(&hpf, 100.0, (double)MIC_HW_RATE);
  biquad_init_lpf(&lpf1, 6500.0, (double)MIC_HW_RATE);
  biquad_init_lpf(&lpf2, 6500.0, (double)MIC_HW_RATE);

  float agc_gain = MIC_GAIN_IDLE;
  int warmup_frames = 0;
  snd_pcm_t *cap = NULL;
  bool last_muted = false;
  int last_gen = -1;
  int mute_tick = 0;

  while (!g_stop) {
    pthread_mutex_lock(&g_tx_mu);
    int fd = g_client_fd;
    int gen = g_client_gen;
    pthread_mutex_unlock(&g_tx_mu);

    if (fd < 0) {
      if (cap) {
        snd_pcm_close(cap);
        cap = NULL;
      }
      usleep(50000);
      continue;
    }

    if (gen != last_gen) {
      last_gen = gen;
      last_muted = (access(MIC_MUTE_PATH, F_OK) == 0);
      biquad_reset(&hpf);
      biquad_reset(&lpf1);
      biquad_reset(&lpf2);
      agc_gain = MIC_GAIN_IDLE;
      mute_tick = 0;
    }

    if (!cap) {
      cap = open_pcm("dsnoop_mic", SND_PCM_STREAM_CAPTURE, SND_PCM_FORMAT_S32_LE,
                     MIC_HW_RATE, MIC_HW_CHANNELS, 512, 4096);
      if (!cap) {
        usleep(100000);
        continue;
      }
      biquad_reset(&hpf);
      biquad_reset(&lpf1);
      biquad_reset(&lpf2);
      agc_gain = MIC_GAIN_IDLE;
      warmup_frames = 12; /* ~384 ms for PDM hardware RC settle */
    }

    /* Read in 512-frame chunks (matching ALSA period_size) so we never overrun the 2048-frame ring. */
    snd_pcm_sframes_t n = 0;
    bool read_err = false;
    while (n < MIC_HW_FRAMES && !g_stop) {
      snd_pcm_uframes_t want = (snd_pcm_uframes_t)(MIC_HW_FRAMES - n);
      if (want > 512) {
        want = 512;
      }
      snd_pcm_sframes_t got = snd_pcm_readi(cap, hw_buf + (size_t)n * MIC_HW_CHANNELS, want);
      if (got < 0) {
        if (got == -EPIPE || got == -ESTRPIPE) {
          if (snd_pcm_recover(cap, (int)got, 1) == 0) {
            continue;
          }
        }
        read_err = true;
        break;
      }
      n += got;
    }
    if (read_err) {
      snd_pcm_close(cap);
      cap = NULL;
      usleep(50000);
      continue;
    }

    if (++mute_tick >= 8) {
      mute_tick = 0;
      bool muted = (access(MIC_MUTE_PATH, F_OK) == 0);
      if (muted != last_muted) {
        last_muted = muted;
        char ev[64];
        snprintf(ev, sizeof(ev), "{\"event\":\"mic_mute\",\"muted\":%s}", muted ? "true" : "false");
        send_event(ev);
      }
    }

    size_t out_n = (size_t)n / MIC_DECIM;
    if (last_muted || warmup_frames > 0) {
      /* Keep filters settling during warmup while sending silence. */
      if (warmup_frames > 0) {
        for (snd_pcm_sframes_t f = 0; f < n; f++) {
          float sum = (float)hw_buf[f * 4 + 0] + (float)hw_buf[f * 4 + 1] +
                      (float)hw_buf[f * 4 + 2] + (float)hw_buf[f * 4 + 3];
          float x = sum * (0.25f / 2147483648.0f);
          (void)biquad_step(&lpf2, biquad_step(&lpf1, biquad_step(&hpf, x)));
        }
        warmup_frames--;
      }
      memset(out_buf, 0, out_n * sizeof(int16_t));
    } else {
      double sum_sq = 0.0;
      for (size_t o = 0; o < out_n; o++) {
        float y = 0.0f;
        for (size_t k = 0; k < MIC_DECIM; k++) {
          size_t f = o * MIC_DECIM + k;
          float sum = (float)hw_buf[f * 4 + 0] + (float)hw_buf[f * 4 + 1] +
                      (float)hw_buf[f * 4 + 2] + (float)hw_buf[f * 4 + 3];
          float x = sum * (0.25f / 2147483648.0f);
          y = biquad_step(&lpf2, biquad_step(&lpf1, biquad_step(&hpf, x)));
        }
        decim_buf[o] = y;
        sum_sq += (double)y * (double)y;
      }

      float rms = (out_n > 0) ? (float)sqrt(sum_sq / (double)out_n) : 0.0f;
      if (rms > MIC_NOISE_GATE_RMS) {
        float desired = MIC_TARGET_RMS / rms;
        if (desired < MIC_GAIN_MIN) {
          desired = MIC_GAIN_MIN;
        } else if (desired > MIC_GAIN_MAX) {
          desired = MIC_GAIN_MAX;
        }
        float alpha = (desired < agc_gain) ? 0.35f : 0.06f;
        agc_gain += alpha * (desired - agc_gain);
      } else {
        agc_gain += 0.02f * (MIC_GAIN_IDLE - agc_gain);
      }

      for (size_t o = 0; o < out_n; o++) {
        float s = decim_buf[o] * agc_gain;
        if (s > 0.85f || s < -0.85f) {
          s = tanhf(s);
        }
        float v = s * 32767.0f;
        if (v > 32767.0f) {
          v = 32767.0f;
        } else if (v < -32768.0f) {
          v = -32768.0f;
        }
        out_buf[o] = (int16_t)v;
      }
    }

    if (out_n > 0) {
      if (send_frame(FRAME_MIC_PCM, out_buf, (uint32_t)(out_n * sizeof(int16_t))) < 0) {
        usleep(20000);
      }
    }
  }

  if (cap) {
    snd_pcm_close(cap);
  }
  return NULL;
}

/* ---------------- Client Frame Dispatch ---------------- */

static void handle_frame(uint8_t type, const uint8_t *payload, uint32_t len) {
  switch (type) {
    case FRAME_PING:
      (void)send_frame(FRAME_PING, NULL, 0);
      break;

    case FRAME_SPK_START: {
      uint32_t id = (len >= 4) ? read_u32le(payload) : 0;
      uint32_t rate = (len >= 8) ? read_u32le(payload + 4) : 24000;
      if (rate != 16000 && rate != 22050 && rate != 24000 && rate != 48000) {
        rate = 24000;
      }
      pthread_mutex_lock(&g_spk_mu);
      spk_reset_locked();
      g_spk_abort = false;
      g_spk_active = true;
      g_spk_id = id;
      g_spk_rate = rate;
      pthread_cond_signal(&g_spk_cv);
      pthread_mutex_unlock(&g_spk_mu);
      break;
    }

    case FRAME_SPK_PCM: {
      size_t off = 0;
      pthread_mutex_lock(&g_spk_mu);
      while (off < len && g_spk_active && !g_spk_abort && !g_stop) {
        while (g_spk_used >= SPK_RING_CAP && g_spk_active && !g_spk_abort && !g_stop) {
          pthread_cond_wait(&g_spk_cv, &g_spk_mu);
        }
        if (!g_spk_active || g_spk_abort || g_stop) {
          break;
        }
        size_t space = SPK_RING_CAP - g_spk_used;
        size_t rem = len - off;
        size_t n = rem < space ? rem : space;
        for (size_t i = 0; i < n; i++) {
          g_spk_ring[g_spk_head] = payload[off + i];
          g_spk_head = (g_spk_head + 1) % SPK_RING_CAP;
        }
        g_spk_used += n;
        off += n;
        pthread_cond_signal(&g_spk_cv);
      }
      pthread_mutex_unlock(&g_spk_mu);
      break;
    }

    case FRAME_SPK_END:
      pthread_mutex_lock(&g_spk_mu);
      if (g_spk_active) {
        g_spk_eof = true;
        pthread_cond_signal(&g_spk_cv);
      }
      pthread_mutex_unlock(&g_spk_mu);
      break;

    case FRAME_SPK_STOP:
      pthread_mutex_lock(&g_spk_mu);
      g_spk_abort = true;
      pthread_cond_signal(&g_spk_cv);
      pthread_mutex_unlock(&g_spk_mu);
      break;

    case FRAME_LED_STATE: {
      char s[32];
      size_t n = len < sizeof(s) - 1 ? len : sizeof(s) - 1;
      memcpy(s, payload, n);
      s[n] = '\0';
      if (strcmp(s, "listening") == 0) {
        set_led_mode(LED_LISTENING);
      } else if (strcmp(s, "thinking") == 0) {
        set_led_mode(LED_THINKING);
      } else if (strcmp(s, "speaking") == 0) {
        set_led_mode(LED_SPEAKING);
      } else if (strcmp(s, "alert") == 0) {
        set_led_mode(LED_ALERT);
      } else if (strcmp(s, "error") == 0) {
        set_led_mode(LED_ERROR);
      } else {
        set_led_mode(LED_IDLE);
      }
      break;
    }

    case FRAME_CHIME: {
      char s[32];
      size_t n = len < sizeof(s) - 1 ? len : sizeof(s) - 1;
      memcpy(s, payload, n);
      s[n] = '\0';
      int kind = 0;
      if (strcmp(s, "wake") == 0) {
        kind = 1;
      } else if (strcmp(s, "done") == 0) {
        kind = 2;
      } else if (strcmp(s, "error") == 0) {
        kind = 3;
      }
      if (kind != 0) {
        pthread_mutex_lock(&g_spk_mu);
        g_spk_chime = kind;
        pthread_cond_signal(&g_spk_cv);
        pthread_mutex_unlock(&g_spk_mu);
      }
      break;
    }

    default:
      break;
  }
}

static void serve_client(int fd) {
  int one = 1;
  setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));

  pthread_mutex_lock(&g_tx_mu);
  g_client_fd = fd;
  g_client_gen++;
  pthread_mutex_unlock(&g_tx_mu);

  bool muted = (access(MIC_MUTE_PATH, F_OK) == 0);
  char hello[128];
  snprintf(hello, sizeof(hello),
           "{\"event\":\"hello\",\"sample_rate\":16000,\"channels\":1,\"format\":\"s16le\","
           "\"mic_muted\":%s}",
           muted ? "true" : "false");
  send_event(hello);

  uint8_t *payload = malloc(MAX_FRAME_LEN);
  if (!payload) {
    goto done;
  }

  while (!g_stop) {
    uint8_t hdr[5];
    if (read_exact(fd, hdr, sizeof(hdr)) < 0) {
      break;
    }
    uint8_t type = hdr[0];
    uint32_t len = read_u32le(hdr + 1);
    if (len > MAX_FRAME_LEN) {
      break;
    }
    if (len > 0 && read_exact(fd, payload, len) < 0) {
      break;
    }
    handle_frame(type, payload, len);
  }

  free(payload);

done:
  pthread_mutex_lock(&g_tx_mu);
  if (g_client_fd == fd) {
    g_client_fd = -1;
  }
  pthread_mutex_unlock(&g_tx_mu);

  pthread_mutex_lock(&g_spk_mu);
  if (g_spk_active) {
    g_spk_abort = true;
    pthread_cond_signal(&g_spk_cv);
  }
  pthread_mutex_unlock(&g_spk_mu);
  set_led_mode(LED_IDLE);
  close(fd);
}

int main(int argc, char **argv) {
  int port = (argc >= 2) ? atoi(argv[1]) : DEFAULT_PORT;
  if (port <= 0 || port > 65535) {
    port = DEFAULT_PORT;
  }

  signal(SIGINT, on_signal);
  signal(SIGTERM, on_signal);
  signal(SIGPIPE, SIG_IGN);

  int srv = socket(AF_INET, SOCK_STREAM, 0);
  if (srv < 0) {
    perror("socket");
    return 1;
  }
  int one = 1;
  setsockopt(srv, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));

  struct sockaddr_in addr;
  memset(&addr, 0, sizeof(addr));
  addr.sin_family = AF_INET;
  addr.sin_addr.s_addr = htonl(INADDR_ANY);
  addr.sin_port = htons((uint16_t)port);
  if (bind(srv, (struct sockaddr *)&addr, sizeof(addr)) < 0 || listen(srv, 4) < 0) {
    perror("bind/listen");
    close(srv);
    return 1;
  }

  pthread_t t_led, t_spk, t_mic;
  pthread_create(&t_led, NULL, led_thread, NULL);
  pthread_create(&t_spk, NULL, spk_thread, NULL);
  pthread_create(&t_mic, NULL, mic_thread, NULL);

  while (!g_stop) {
    int cfd = accept(srv, NULL, NULL);
    if (cfd < 0) {
      if (errno == EINTR) {
        continue;
      }
      usleep(50000);
      continue;
    }
    serve_client(cfd);
  }

  close(srv);
  pthread_cond_broadcast(&g_led_cv);
  pthread_cond_broadcast(&g_spk_cv);
  pthread_join(t_mic, NULL);
  pthread_join(t_spk, NULL);
  pthread_join(t_led, NULL);
  return 0;
}
