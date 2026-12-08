#include <alsa/asoundlib.h>
#include <errno.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define SAMPLE_RATE 48000
#define CHANNELS 2
#define PERIOD_FRAMES 256
#define BUFFER_FRAMES 1024
#define IDLE_PERIODS_BEFORE_CLOSE 375 /* ~2.0 s at 5.33 ms/period */
#define MIC_GAIN 8.0f
#define HPF_R 0.995f

static volatile sig_atomic_t g_stop = 0;

static void on_signal(int sig) {
  (void)sig;
  g_stop = 1;
}

static snd_pcm_t *open_pcm(const char *name, snd_pcm_stream_t stream) {
  snd_pcm_t *pcm = NULL;
  if (snd_pcm_open(&pcm, name, stream, 0) < 0) {
    return NULL;
  }

  snd_pcm_hw_params_t *hw = NULL;
  snd_pcm_hw_params_alloca(&hw);
  if (snd_pcm_hw_params_any(pcm, hw) < 0 ||
      snd_pcm_hw_params_set_access(pcm, hw, SND_PCM_ACCESS_RW_INTERLEAVED) < 0 ||
      snd_pcm_hw_params_set_format(pcm, hw, SND_PCM_FORMAT_S16_LE) < 0 ||
      snd_pcm_hw_params_set_channels(pcm, hw, CHANNELS) < 0) {
    snd_pcm_close(pcm);
    return NULL;
  }

  unsigned int rate = SAMPLE_RATE;
  if (snd_pcm_hw_params_set_rate_near(pcm, hw, &rate, NULL) < 0) {
    snd_pcm_close(pcm);
    return NULL;
  }

  snd_pcm_uframes_t period = PERIOD_FRAMES;
  snd_pcm_uframes_t buffer = BUFFER_FRAMES;
  snd_pcm_hw_params_set_period_size_near(pcm, hw, &period, NULL);
  snd_pcm_hw_params_set_buffer_size_near(pcm, hw, &buffer);

  if (snd_pcm_hw_params(pcm, hw) < 0 || snd_pcm_prepare(pcm) < 0) {
    snd_pcm_close(pcm);
    return NULL;
  }
  return pcm;
}

static bool has_audio(const int16_t *buf, size_t samples) {
  for (size_t i = 0; i < samples; i++) {
    if (buf[i] != 0) {
      return true;
    }
  }
  return false;
}

static int write_all(snd_pcm_t *pcm, const int16_t *buf, snd_pcm_uframes_t frames) {
  snd_pcm_uframes_t off = 0;
  while (off < frames && !g_stop) {
    snd_pcm_sframes_t n = snd_pcm_writei(pcm, buf + off * CHANNELS, frames - off);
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

/* Bridge USB UAC2 host playback (hw:1,0 capture) -> Mini speaker (dmix + softvol). */
static int run_speaker(const char *cap_dev, const char *play_dev) {
  int16_t buf[PERIOD_FRAMES * CHANNELS];
  snd_pcm_t *cap = NULL;
  snd_pcm_t *play = NULL;
  int idle_periods = 0;

  while (!g_stop) {
    if (!cap) {
      cap = open_pcm(cap_dev, SND_PCM_STREAM_CAPTURE);
      if (!cap) {
        usleep(100000);
        continue;
      }
    }

    snd_pcm_sframes_t n = snd_pcm_readi(cap, buf, PERIOD_FRAMES);
    if (n < 0) {
      if (n == -EPIPE || n == -ESTRPIPE) {
        if (snd_pcm_recover(cap, (int)n, 1) == 0) {
          continue;
        }
      }
      if (play) {
        snd_pcm_close(play);
        play = NULL;
      }
      snd_pcm_close(cap);
      cap = NULL;
      usleep(50000);
      continue;
    }

    if (has_audio(buf, (size_t)n * CHANNELS)) {
      idle_periods = 0;
      if (!play) {
        play = open_pcm(play_dev, SND_PCM_STREAM_PLAYBACK);
      }
      if (play && write_all(play, buf, (snd_pcm_uframes_t)n) < 0) {
        snd_pcm_close(play);
        play = NULL;
      }
    } else if (play) {
      idle_periods++;
      if (idle_periods >= IDLE_PERIODS_BEFORE_CLOSE) {
        snd_pcm_drain(play);
        snd_pcm_close(play);
        play = NULL;
        idle_periods = 0;
      } else if (write_all(play, buf, (snd_pcm_uframes_t)n) < 0) {
        snd_pcm_close(play);
        play = NULL;
      }
    }
  }

  if (play) {
    snd_pcm_close(play);
  }
  if (cap) {
    snd_pcm_close(cap);
  }
  return 0;
}

/* Bridge Mini PDM mic (dsnoop) -> USB UAC2 host mic (hw:1,0 playback) with DC HPF + gain. */
static int run_mic(const char *cap_dev, const char *play_dev) {
  int16_t buf[PERIOD_FRAMES * CHANNELS];
  float prev_x[CHANNELS] = {0};
  float prev_y[CHANNELS] = {0};
  snd_pcm_t *cap = NULL;
  snd_pcm_t *play = NULL;
  int mute_check_ticks = 0;
  bool mic_muted = false;

  while (!g_stop) {
    if (!cap) {
      cap = open_pcm(cap_dev, SND_PCM_STREAM_CAPTURE);
      if (!cap) {
        usleep(100000);
        continue;
      }
    }
    if (!play) {
      play = open_pcm(play_dev, SND_PCM_STREAM_PLAYBACK);
      if (!play) {
        usleep(100000);
        continue;
      }
    }

    snd_pcm_sframes_t n = snd_pcm_readi(cap, buf, PERIOD_FRAMES);
    if (n < 0) {
      if (n == -EPIPE || n == -ESTRPIPE) {
        if (snd_pcm_recover(cap, (int)n, 1) == 0) {
          continue;
        }
      }
      snd_pcm_close(cap);
      cap = NULL;
      usleep(50000);
      continue;
    }

    if (++mute_check_ticks >= 32) {
      mute_check_ticks = 0;
      mic_muted = (access("/run/mic-muted", F_OK) == 0);
    }

    if (mic_muted) {
      memset(buf, 0, (size_t)n * CHANNELS * sizeof(int16_t));
    } else {
      for (snd_pcm_sframes_t i = 0; i < n; i++) {
        for (int c = 0; c < CHANNELS; c++) {
          size_t idx = (size_t)i * CHANNELS + (size_t)c;
          float x = (float)buf[idx];
          float y = x - prev_x[c] + HPF_R * prev_y[c];
          prev_x[c] = x;
          prev_y[c] = y;
          float out = y * MIC_GAIN;
          if (out > 32767.0f) {
            out = 32767.0f;
          } else if (out < -32768.0f) {
            out = -32768.0f;
          }
          buf[idx] = (int16_t)out;
        }
      }
    }

    if (write_all(play, buf, (snd_pcm_uframes_t)n) < 0) {
      snd_pcm_close(play);
      play = NULL;
      usleep(50000);
    }
  }

  if (play) {
    snd_pcm_close(play);
  }
  if (cap) {
    snd_pcm_close(cap);
  }
  return 0;
}

int main(int argc, char **argv) {
  if (argc < 2) {
    fprintf(stderr, "usage: usb-audio-bridge <speaker|mic> [capture_pcm] [playback_pcm]\n");
    return 2;
  }

  signal(SIGINT, on_signal);
  signal(SIGTERM, on_signal);

  if (strcmp(argv[1], "speaker") == 0) {
    const char *cap = (argc >= 3) ? argv[2] : "hw:1,0";
    const char *play = (argc >= 4) ? argv[3] : "speaker";
    return run_speaker(cap, play);
  }
  if (strcmp(argv[1], "mic") == 0) {
    const char *cap = (argc >= 3) ? argv[2] : "mic_pdm";
    const char *play = (argc >= 4) ? argv[3] : "hw:1,0";
    return run_mic(cap, play);
  }

  fprintf(stderr, "unknown mode: %s\n", argv[1]);
  return 2;
}
