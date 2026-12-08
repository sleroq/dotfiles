#include <alsa/asoundlib.h>
#include <arpa/inet.h>
#include <ctype.h>
#include <dbus/dbus.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/i2c-dev.h>
#include <netinet/in.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/sysinfo.h>
#include <time.h>
#include <unistd.h>

#define ADAPTER_PATH "/org/bluez/hci0"
#define PAIRING_UNTIL_PATH "/run/bt-pairing-until"
#define MIC_MUTE_PATH "/run/mic-muted"
#define SAVED_VOL_PATH "/run/web-saved-vol"
#define PAIR_WINDOW_SEC 60

#define SN3236_BUS "/dev/i2c-0"
#define SN3236_ADDR 0x3c

static volatile sig_atomic_t g_stop = 0;

static void on_signal(int sig) {
  (void)sig;
  g_stop = 1;
}

static const char INDEX_HTML[] =
    "<!doctype html>\n"
    "<html lang=\"en\">\n"
    "<head>\n"
    "<meta charset=\"utf-8\">\n"
    "<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">\n"
    "<title>Station Mini</title>\n"
    "<style>\n"
    ":root {\n"
    "  color-scheme: light dark;\n"
    "  --bg: #f6f6f7;\n"
    "  --surface: #ffffff;\n"
    "  --border: rgba(0,0,0,0.09);\n"
    "  --text: #161618;\n"
    "  --muted: #64646c;\n"
    "  --accent: #0a7cff;\n"
    "  --accent-text: #ffffff;\n"
    "  --danger: #d63638;\n"
    "  --ok: #1f8b4c;\n"
    "  --btn-bg: rgba(0,0,0,0.05);\n"
    "  --btn-hover: rgba(0,0,0,0.09);\n"
    "  -webkit-font-smoothing: antialiased;\n"
    "  -moz-osx-font-smoothing: grayscale;\n"
    "}\n"
    "@media (prefers-color-scheme: dark) {\n"
    "  :root {\n"
    "    --bg: #0f1012;\n"
    "    --surface: #181a1e;\n"
    "    --border: rgba(255,255,255,0.09);\n"
    "    --text: #f2f2f5;\n"
    "    --muted: #989aa3;\n"
    "    --accent: #3b93ff;\n"
    "    --danger: #f05d5e;\n"
    "    --ok: #38c172;\n"
    "    --btn-bg: rgba(255,255,255,0.07);\n"
    "    --btn-hover: rgba(255,255,255,0.12);\n"
    "  }\n"
    "}\n"
    "* { box-sizing: border-box; }\n"
    "body {\n"
    "  margin: 0; padding: 24px 16px;\n"
    "  font: 15px/1.5 -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif;\n"
    "  background: var(--bg); color: var(--text);\n"
    "}\n"
    "main { max-width: 480px; margin: 0 auto; display: grid; gap: 16px; }\n"
    "header { display: flex; align-items: baseline; justify-content: space-between; gap: 12px; }\n"
    "h1 { margin: 0; font-size: 20px; font-weight: 600; letter-spacing: -0.02em; }\n"
    "h2 { margin: 0 0 12px; font-size: 13px; font-weight: 600; color: var(--muted); text-transform: uppercase; letter-spacing: 0.04em; }\n"
    ".card {\n"
    "  background: var(--surface); border: 1px solid var(--border);\n"
    "  border-radius: 16px; padding: 16px;\n"
    "}\n"
    ".row { display: flex; align-items: center; justify-content: space-between; gap: 10px; }\n"
    ".stack { display: grid; gap: 10px; }\n"
    ".pill {\n"
    "  display: inline-flex; align-items: center; gap: 6px;\n"
    "  padding: 4px 10px; border-radius: 999px; font-size: 12px; font-weight: 500;\n"
    "  background: var(--btn-bg); color: var(--muted); white-space: nowrap;\n"
    "  font-variant-numeric: tabular-nums;\n"
    "}\n"
    ".pill.open { background: color-mix(in srgb, var(--accent) 18%, transparent); color: var(--accent); }\n"
    ".pill.ok { background: color-mix(in srgb, var(--ok) 18%, transparent); color: var(--ok); }\n"
    ".dot { width: 7px; height: 7px; border-radius: 50%; background: currentColor; }\n"
    "button {\n"
    "  appearance: none; border: 1px solid var(--border); background: var(--btn-bg); color: var(--text);\n"
    "  font: inherit; font-weight: 500; padding: 10px 14px; border-radius: 10px; cursor: pointer;\n"
    "  min-height: 40px; transition: scale 160ms ease-out;\n"
    "}\n"
    "button:active { scale: 0.97; }\n"
    "@media (hover: hover) { button:hover { background: var(--btn-hover); } }\n"
    "button:focus-visible, input:focus-visible { outline: 2px solid var(--accent); outline-offset: 2px; }\n"
    "button.primary { background: var(--accent); color: var(--accent-text); border-color: transparent; }\n"
    "@media (hover: hover) { button.primary:hover { filter: brightness(1.06); background: var(--accent); } }\n"
    "button.danger { color: var(--danger); }\n"
    "button.active { border-color: var(--danger); color: var(--danger); }\n"
    "button.sm { padding: 6px 10px; min-height: 32px; font-size: 13px; border-radius: 8px; }\n"
    ".vol-val { font-variant-numeric: tabular-nums; font-weight: 600; min-width: 3.2em; text-align: end; }\n"
    "input[type=range] { width: 100%; accent-color: var(--accent); height: 28px; margin: 4px 0; }\n"
    ".dev { padding: 10px 0; border-top: 1px solid var(--border); display: flex; align-items: center; justify-content: space-between; gap: 8px; }\n"
    ".dev:first-child { border-top: 0; padding-top: 0; }\n"
    ".dev-name { font-weight: 500; overflow-wrap: break-word; }\n"
    ".dev-meta { font-size: 12px; color: var(--muted); font-family: ui-monospace, SFMono-Regular, monospace; }\n"
    ".dev-actions { display: flex; gap: 6px; flex-shrink: 0; }\n"
    ".empty { color: var(--muted); font-size: 14px; margin: 4px 0 0; }\n"
    "footer { font-size: 12px; color: var(--muted); text-align: center; font-variant-numeric: tabular-nums; }\n"
    "</style>\n"
    "</head>\n"
    "<body>\n"
    "<main>\n"
    "  <header>\n"
    "    <h1>Station Mini</h1>\n"
    "    <span id=\"usb-pill\" class=\"pill\">USB Audio</span>\n"
    "  </header>\n"
    "\n"
    "  <section class=\"card stack\">\n"
    "    <div class=\"row\">\n"
    "      <h2 style=\"margin:0\">Bluetooth</h2>\n"
    "      <span id=\"bt-pill\" class=\"pill\" role=\"status\"><span class=\"dot\"></span><span id=\"bt-state\">Locked</span></span>\n"
    "    </div>\n"
    "    <div class=\"row\">\n"
    "      <button id=\"pair-btn\" class=\"primary\" type=\"button\">Open pairing (60 s)</button>\n"
    "      <span id=\"bt-addr\" class=\"dev-meta\"></span>\n"
    "    </div>\n"
    "    <div id=\"devices\"></div>\n"
    "  </section>\n"
    "\n"
    "  <section class=\"card stack\">\n"
    "    <div class=\"row\">\n"
    "      <h2 style=\"margin:0\">Audio</h2>\n"
    "      <span id=\"vol-val\" class=\"vol-val\">--%</span>\n"
    "    </div>\n"
    "    <label for=\"vol\" style=\"position:absolute;width:1px;height:1px;overflow:hidden\">Volume</label>\n"
    "    <input id=\"vol\" type=\"range\" min=\"0\" max=\"100\" value=\"80\">\n"
    "    <div class=\"row\">\n"
    "      <button id=\"mute-spk\" type=\"button\" style=\"flex:1\">Mute speaker</button>\n"
    "      <button id=\"mute-mic\" type=\"button\" style=\"flex:1\">Mute microphone</button>\n"
    "    </div>\n"
    "  </section>\n"
    "\n"
    "  <footer id=\"meta\">Loading…</footer>\n"
    "</main>\n"
    "<script>\n"
    "const $ = id => document.getElementById(id);\n"
    "let dragging = false;\n"
    "let lastStatus = null;\n"
    "\n"
    "async function post(url) {\n"
    "  await fetch(url, { method: 'POST' });\n"
    "  await refresh();\n"
    "}\n"
    "\n"
    "function fmtUptime(s) {\n"
    "  const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60);\n"
    "  return h > 0 ? `${h}h ${m}m` : `${m}m ${s % 60}s`;\n"
    "}\n"
    "\n"
    "function renderDevices(list) {\n"
    "  const box = $('devices');\n"
    "  box.textContent = '';\n"
    "  if (!list.length) {\n"
    "    const p = document.createElement('p');\n"
    "    p.className = 'empty';\n"
    "    p.textContent = 'No paired devices yet. Open pairing to connect your phone or PC.';\n"
    "    box.appendChild(p);\n"
    "    return;\n"
    "  }\n"
    "  for (const d of list) {\n"
    "    const row = document.createElement('div');\n"
    "    row.className = 'dev';\n"
    "    const info = document.createElement('div');\n"
    "    const name = document.createElement('div');\n"
    "    name.className = 'dev-name';\n"
    "    name.textContent = (d.name || d.mac) + (d.connected ? ' · Connected' : '');\n"
    "    const meta = document.createElement('div');\n"
    "    meta.className = 'dev-meta';\n"
    "    meta.textContent = d.mac;\n"
    "    info.append(name, meta);\n"
    "\n"
    "    const acts = document.createElement('div');\n"
    "    acts.className = 'dev-actions';\n"
    "    const toggle = document.createElement('button');\n"
    "    toggle.type = 'button';\n"
    "    toggle.className = 'sm';\n"
    "    toggle.textContent = d.connected ? 'Disconnect' : 'Connect';\n"
    "    toggle.onclick = () => post(`/api/bt/${d.connected ? 'disconnect' : 'connect'}?mac=${encodeURIComponent(d.mac)}`);\n"
    "\n"
    "    const forget = document.createElement('button');\n"
    "    forget.type = 'button';\n"
    "    forget.className = 'sm danger';\n"
    "    forget.textContent = 'Forget';\n"
    "    forget.onclick = () => post(`/api/bt/forget?mac=${encodeURIComponent(d.mac)}`);\n"
    "\n"
    "    acts.append(toggle, forget);\n"
    "    row.append(info, acts);\n"
    "    box.appendChild(row);\n"
    "  }\n"
    "}\n"
    "\n"
    "async function refresh() {\n"
    "  try {\n"
    "    const r = await fetch('/api/status');\n"
    "    const s = await r.json();\n"
    "    lastStatus = s;\n"
    "    if (!dragging) {\n"
    "      $('vol').value = s.volume;\n"
    "      $('vol-val').textContent = `${s.volume}%`;\n"
    "    }\n"
    "    $('mute-spk').classList.toggle('active', s.spk_muted);\n"
    "    $('mute-spk').textContent = s.spk_muted ? 'Unmute speaker' : 'Mute speaker';\n"
    "    $('mute-mic').classList.toggle('active', s.mic_muted);\n"
    "    $('mute-mic').textContent = s.mic_muted ? 'Unmute microphone' : 'Mute microphone';\n"
    "\n"
    "    const pill = $('bt-pill');\n"
    "    const btn = $('pair-btn');\n"
    "    if (!s.bt_ready) {\n"
    "      pill.className = 'pill';\n"
    "      $('bt-state').textContent = 'Starting…';\n"
    "      btn.disabled = true;\n"
    "    } else if (s.bt_pairing_left > 0) {\n"
    "      pill.className = 'pill open';\n"
    "      $('bt-state').textContent = `Pairing open · ${s.bt_pairing_left}s`;\n"
    "      btn.disabled = false;\n"
    "      btn.className = '';\n"
    "      btn.textContent = 'Close pairing';\n"
    "    } else {\n"
    "      pill.className = 'pill ok';\n"
    "      $('bt-state').textContent = 'Locked';\n"
    "      btn.disabled = false;\n"
    "      btn.className = 'primary';\n"
    "      btn.textContent = 'Open pairing (60 s)';\n"
    "    }\n"
    "    $('bt-addr').textContent = s.bt_addr || '';\n"
    "    $('usb-pill').className = s.usb_audio ? 'pill ok' : 'pill';\n"
    "    $('usb-pill').textContent = s.usb_audio ? 'USB Audio ready' : 'USB Audio off';\n"
    "    renderDevices(s.devices || []);\n"
    "    $('meta').textContent = `station-mini · uptime ${fmtUptime(s.uptime)}`;\n"
    "  } catch (e) {\n"
    "    $('meta').textContent = 'Reconnecting…';\n"
    "  }\n"
    "}\n"
    "\n"
    "$('pair-btn').onclick = () => {\n"
    "  if (lastStatus && lastStatus.bt_pairing_left > 0) post('/api/bt/pair/stop');\n"
    "  else post('/api/bt/pair');\n"
    "};\n"
    "$('mute-spk').onclick = () => post('/api/mute/speaker');\n"
    "$('mute-mic').onclick = () => post('/api/mute/mic');\n"
    "$('vol').oninput = e => { dragging = true; $('vol-val').textContent = `${e.target.value}%`; };\n"
    "$('vol').onchange = async e => { dragging = false; await post(`/api/volume?value=${e.target.value}`); };\n"
    "\n"
    "refresh();\n"
    "setInterval(refresh, 1500);\n"
    "</script>\n"
    "</body>\n"
    "</html>\n";

static void led_set(uint8_t r, uint8_t g, uint8_t b, bool off) {
  int fd = open(SN3236_BUS, O_RDWR);
  if (fd < 0) {
    return;
  }
  if (ioctl(fd, I2C_SLAVE, SN3236_ADDR) < 0) {
    close(fd);
    return;
  }
  uint8_t buf[20];
  if (off) {
    buf[0] = 0x01;
    memset(buf + 1, 0, 18);
    (void)write(fd, buf, 19);
    buf[0] = 0x25;
    buf[1] = 0xaa;
    (void)write(fd, buf, 2);
    buf[0] = 0x00;
    buf[1] = 0x00;
    (void)write(fd, buf, 2);
  } else {
    buf[0] = 0x00;
    buf[1] = 0x01;
    (void)write(fd, buf, 2);
    buf[0] = 0x26;
    memset(buf + 1, 0x01, 18);
    (void)write(fd, buf, 19);
    buf[0] = 0x01;
    for (int i = 0; i < 6; i++) {
      buf[1 + i * 3 + 0] = b;
      buf[1 + i * 3 + 1] = g;
      buf[1 + i * 3 + 2] = r;
    }
    (void)write(fd, buf, 19);
    buf[0] = 0x25;
    buf[1] = 0xaa;
    (void)write(fd, buf, 2);
  }
  close(fd);
}

/* --- ALSA Master helpers --- */

static int get_volume_pct(void) {
  snd_mixer_t *h = NULL;
  if (snd_mixer_open(&h, 0) < 0) {
    return 0;
  }
  int pct = 0;
  if (snd_mixer_attach(h, "hw:0") == 0 &&
      snd_mixer_selem_register(h, NULL, NULL) == 0 &&
      snd_mixer_load(h) == 0) {
    snd_mixer_selem_id_t *sid = NULL;
    snd_mixer_selem_id_alloca(&sid);
    snd_mixer_selem_id_set_index(sid, 0);
    snd_mixer_selem_id_set_name(sid, "Master");
    snd_mixer_elem_t *e = snd_mixer_find_selem(h, sid);
    if (e) {
      long mn = 0, mx = 255, cur = 0;
      snd_mixer_selem_get_playback_volume_range(e, &mn, &mx);
      if (snd_mixer_selem_get_playback_volume(e, SND_MIXER_SCHN_FRONT_LEFT, &cur) == 0 && mx > mn) {
        pct = (int)(((cur - mn) * 100 + (mx - mn) / 2) / (mx - mn));
      }
    }
  }
  snd_mixer_close(h);
  return pct;
}

static void set_volume_pct(int pct) {
  if (pct < 0) {
    pct = 0;
  } else if (pct > 100) {
    pct = 100;
  }
  snd_mixer_t *h = NULL;
  if (snd_mixer_open(&h, 0) < 0) {
    return;
  }
  if (snd_mixer_attach(h, "hw:0") == 0 &&
      snd_mixer_selem_register(h, NULL, NULL) == 0 &&
      snd_mixer_load(h) == 0) {
    snd_mixer_selem_id_t *sid = NULL;
    snd_mixer_selem_id_alloca(&sid);
    snd_mixer_selem_id_set_index(sid, 0);
    snd_mixer_selem_id_set_name(sid, "Master");
    snd_mixer_elem_t *e = snd_mixer_find_selem(h, sid);
    if (e) {
      long mn = 0, mx = 255;
      snd_mixer_selem_get_playback_volume_range(e, &mn, &mx);
      long val = mn + ((mx - mn) * pct + 50) / 100;
      snd_mixer_selem_set_playback_volume_all(e, val);
    }
  }
  snd_mixer_close(h);
}

/* --- BlueZ D-Bus helpers --- */

static DBusConnection *get_dbus(void) {
  static DBusConnection *conn = NULL;
  if (conn && dbus_connection_get_is_connected(conn)) {
    return conn;
  }
  if (conn) {
    dbus_connection_unref(conn);
    conn = NULL;
  }
  DBusError err;
  dbus_error_init(&err);
  conn = dbus_bus_get(DBUS_BUS_SYSTEM, &err);
  if (!conn) {
    dbus_error_free(&err);
  }
  return conn;
}

static void dbus_set_bool(DBusConnection *conn, const char *path,
                          const char *iface, const char *prop, bool val) {
  DBusMessage *msg = dbus_message_new_method_call(
      "org.bluez", path, "org.freedesktop.DBus.Properties", "Set");
  if (!msg) {
    return;
  }
  DBusMessageIter args, var;
  dbus_bool_t b = val ? TRUE : FALSE;
  dbus_message_iter_init_append(msg, &args);
  dbus_message_iter_append_basic(&args, DBUS_TYPE_STRING, &iface);
  dbus_message_iter_append_basic(&args, DBUS_TYPE_STRING, &prop);
  dbus_message_iter_open_container(&args, DBUS_TYPE_VARIANT, "b", &var);
  dbus_message_iter_append_basic(&var, DBUS_TYPE_BOOLEAN, &b);
  dbus_message_iter_close_container(&args, &var);
  DBusMessage *reply = dbus_connection_send_with_reply_and_block(conn, msg, 2000, NULL);
  if (reply) {
    dbus_message_unref(reply);
  }
  dbus_message_unref(msg);
}

static bool valid_mac(const char *mac) {
  if (!mac || strlen(mac) != 17) {
    return false;
  }
  for (int i = 0; i < 17; i++) {
    if ((i + 1) % 3 == 0) {
      if (mac[i] != ':') {
        return false;
      }
    } else if (!isxdigit((unsigned char)mac[i])) {
      return false;
    }
  }
  return true;
}

static void mac_to_dev_path(const char *mac, char *out, size_t out_sz) {
  char clean[18];
  for (int i = 0; i < 17; i++) {
    clean[i] = (mac[i] == ':') ? '_' : (char)toupper((unsigned char)mac[i]);
  }
  clean[17] = '\0';
  snprintf(out, out_sz, ADAPTER_PATH "/dev_%s", clean);
}

static void bt_open_pairing(void) {
  DBusConnection *conn = get_dbus();
  if (!conn) {
    return;
  }
  dbus_set_bool(conn, ADAPTER_PATH, "org.bluez.Adapter1", "Powered", true);
  dbus_set_bool(conn, ADAPTER_PATH, "org.bluez.Adapter1", "Pairable", true);
  dbus_set_bool(conn, ADAPTER_PATH, "org.bluez.Adapter1", "Discoverable", true);

  FILE *f = fopen(PAIRING_UNTIL_PATH, "w");
  if (f) {
    fprintf(f, "%lld\n", (long long)time(NULL) + PAIR_WINDOW_SEC);
    fclose(f);
  }
  led_set(10, 70, 180, false);
}

static void bt_close_pairing(void) {
  DBusConnection *conn = get_dbus();
  if (conn) {
    dbus_set_bool(conn, ADAPTER_PATH, "org.bluez.Adapter1", "Discoverable", false);
    dbus_set_bool(conn, ADAPTER_PATH, "org.bluez.Adapter1", "Pairable", false);
  }
  unlink(PAIRING_UNTIL_PATH);
  led_set(0, 0, 0, true);
}

static void bt_device_call(const char *mac, const char *method) {
  if (!valid_mac(mac)) {
    return;
  }
  DBusConnection *conn = get_dbus();
  if (!conn) {
    return;
  }
  char path[64];
  mac_to_dev_path(mac, path, sizeof(path));

  DBusMessage *msg = NULL;
  if (strcmp(method, "Forget") == 0) {
    msg = dbus_message_new_method_call("org.bluez", ADAPTER_PATH,
                                       "org.bluez.Adapter1", "RemoveDevice");
    if (msg) {
      const char *p = path;
      dbus_message_append_args(msg, DBUS_TYPE_OBJECT_PATH, &p, DBUS_TYPE_INVALID);
    }
  } else {
    msg = dbus_message_new_method_call("org.bluez", path, "org.bluez.Device1", method);
  }
  if (!msg) {
    return;
  }
  /* Fire-and-forget for Connect so HTTP returns promptly; short block for Disconnect/Forget. */
  if (strcmp(method, "Connect") == 0) {
    dbus_connection_send(conn, msg, NULL);
    dbus_connection_flush(conn);
  } else {
    DBusMessage *reply = dbus_connection_send_with_reply_and_block(conn, msg, 2500, NULL);
    if (reply) {
      dbus_message_unref(reply);
    }
  }
  dbus_message_unref(msg);
}

static void json_escape(const char *src, char *dst, size_t dst_sz) {
  size_t o = 0;
  for (size_t i = 0; src[i] && o + 2 < dst_sz; i++) {
    unsigned char c = (unsigned char)src[i];
    if (c == '"' || c == '\\') {
      dst[o++] = '\\';
      dst[o++] = (char)c;
    } else if (c >= 0x20) {
      dst[o++] = (char)c;
    }
  }
  dst[o] = '\0';
}

static void append_str(char *buf, size_t sz, size_t *pos, const char *s) {
  size_t len = strlen(s);
  if (*pos + len >= sz) {
    len = (*pos < sz) ? (sz - *pos - 1) : 0;
  }
  memcpy(buf + *pos, s, len);
  *pos += len;
  buf[*pos] = '\0';
}

static void build_status_json(char *out, size_t out_sz) {
  int vol = get_volume_pct();
  bool spk_muted = (vol == 0);
  bool mic_muted = (access(MIC_MUTE_PATH, F_OK) == 0);
  bool usb_audio = (access("/proc/asound/card1", F_OK) == 0);

  int64_t pair_left = 0;
  FILE *pf = fopen(PAIRING_UNTIL_PATH, "r");
  if (pf) {
    long long until = 0;
    if (fscanf(pf, "%lld", &until) == 1) {
      int64_t diff = (int64_t)until - (int64_t)time(NULL);
      if (diff > 0) {
        pair_left = diff;
      }
    }
    fclose(pf);
  }

  struct sysinfo si;
  long uptime = (sysinfo(&si) == 0) ? si.uptime : 0;

  bool bt_ready = false;
  char bt_addr[32] = "";
  char devs_json[4096];
  size_t dpos = 0;
  devs_json[0] = '\0';
  bool first_dev = true;

  DBusConnection *conn = get_dbus();
  if (conn) {
    DBusMessage *msg = dbus_message_new_method_call(
        "org.bluez", "/", "org.freedesktop.DBus.ObjectManager", "GetManagedObjects");
    DBusMessage *reply = msg ? dbus_connection_send_with_reply_and_block(conn, msg, 1500, NULL) : NULL;
    if (msg) {
      dbus_message_unref(msg);
    }
    if (reply) {
      DBusMessageIter root, obj_arr;
      if (dbus_message_iter_init(reply, &root) &&
          dbus_message_iter_get_arg_type(&root) == DBUS_TYPE_ARRAY) {
        dbus_message_iter_recurse(&root, &obj_arr);
        while (dbus_message_iter_get_arg_type(&obj_arr) == DBUS_TYPE_DICT_ENTRY) {
          DBusMessageIter obj_ent, if_arr;
          const char *obj_path = NULL;
          dbus_message_iter_recurse(&obj_arr, &obj_ent);
          dbus_message_iter_get_basic(&obj_ent, &obj_path);
          dbus_message_iter_next(&obj_ent);
          dbus_message_iter_recurse(&obj_ent, &if_arr);

          while (dbus_message_iter_get_arg_type(&if_arr) == DBUS_TYPE_DICT_ENTRY) {
            DBusMessageIter if_ent, prop_arr;
            const char *iface = NULL;
            dbus_message_iter_recurse(&if_arr, &if_ent);
            dbus_message_iter_get_basic(&if_ent, &iface);
            dbus_message_iter_next(&if_ent);
            dbus_message_iter_recurse(&if_ent, &prop_arr);

            if (strcmp(iface, "org.bluez.Adapter1") == 0 && strcmp(obj_path, ADAPTER_PATH) == 0) {
              bt_ready = true;
              while (dbus_message_iter_get_arg_type(&prop_arr) == DBUS_TYPE_DICT_ENTRY) {
                DBusMessageIter pe, var;
                const char *k = NULL;
                dbus_message_iter_recurse(&prop_arr, &pe);
                dbus_message_iter_get_basic(&pe, &k);
                dbus_message_iter_next(&pe);
                dbus_message_iter_recurse(&pe, &var);
                if (strcmp(k, "Address") == 0 && dbus_message_iter_get_arg_type(&var) == DBUS_TYPE_STRING) {
                  const char *s = NULL;
                  dbus_message_iter_get_basic(&var, &s);
                  snprintf(bt_addr, sizeof(bt_addr), "%s", s ? s : "");
                }
                dbus_message_iter_next(&prop_arr);
              }
            } else if (strcmp(iface, "org.bluez.Device1") == 0) {
              char mac[32] = "";
              char name[128] = "";
              bool paired = false, connected = false, trusted = false;
              while (dbus_message_iter_get_arg_type(&prop_arr) == DBUS_TYPE_DICT_ENTRY) {
                DBusMessageIter pe, var;
                const char *k = NULL;
                dbus_message_iter_recurse(&prop_arr, &pe);
                dbus_message_iter_get_basic(&pe, &k);
                dbus_message_iter_next(&pe);
                dbus_message_iter_recurse(&pe, &var);
                int t = dbus_message_iter_get_arg_type(&var);
                if (strcmp(k, "Address") == 0 && t == DBUS_TYPE_STRING) {
                  const char *s = NULL;
                  dbus_message_iter_get_basic(&var, &s);
                  snprintf(mac, sizeof(mac), "%s", s ? s : "");
                } else if (strcmp(k, "Alias") == 0 && t == DBUS_TYPE_STRING) {
                  const char *s = NULL;
                  dbus_message_iter_get_basic(&var, &s);
                  snprintf(name, sizeof(name), "%s", s ? s : "");
                } else if (strcmp(k, "Paired") == 0 && t == DBUS_TYPE_BOOLEAN) {
                  dbus_bool_t b = FALSE;
                  dbus_message_iter_get_basic(&var, &b);
                  paired = (b != FALSE);
                } else if (strcmp(k, "Connected") == 0 && t == DBUS_TYPE_BOOLEAN) {
                  dbus_bool_t b = FALSE;
                  dbus_message_iter_get_basic(&var, &b);
                  connected = (b != FALSE);
                } else if (strcmp(k, "Trusted") == 0 && t == DBUS_TYPE_BOOLEAN) {
                  dbus_bool_t b = FALSE;
                  dbus_message_iter_get_basic(&var, &b);
                  trusted = (b != FALSE);
                }
                dbus_message_iter_next(&prop_arr);
              }
              if (paired && mac[0]) {
                char esc_name[256];
                json_escape(name, esc_name, sizeof(esc_name));
                char item[384];
                snprintf(item, sizeof(item),
                         "%s{\"mac\":\"%s\",\"name\":\"%s\",\"connected\":%s,\"trusted\":%s}",
                         first_dev ? "" : ",", mac, esc_name,
                         connected ? "true" : "false", trusted ? "true" : "false");
                append_str(devs_json, sizeof(devs_json), &dpos, item);
                first_dev = false;
              }
            }
            dbus_message_iter_next(&if_arr);
          }
          dbus_message_iter_next(&obj_arr);
        }
      }
      dbus_message_unref(reply);
    }
  }

  snprintf(out, out_sz,
           "{\"volume\":%d,\"spk_muted\":%s,\"mic_muted\":%s,"
           "\"usb_audio\":%s,\"bt_ready\":%s,\"bt_addr\":\"%s\","
           "\"bt_pairing_left\":%lld,\"uptime\":%ld,\"devices\":[%s]}",
           vol, spk_muted ? "true" : "false", mic_muted ? "true" : "false",
           usb_audio ? "true" : "false", bt_ready ? "true" : "false", bt_addr,
           (long long)pair_left, uptime, devs_json);
}

static bool query_param(const char *query, const char *key, char *out, size_t out_sz) {
  if (!query) {
    return false;
  }
  size_t klen = strlen(key);
  const char *p = query;
  while (*p) {
    if (strncmp(p, key, klen) == 0 && p[klen] == '=') {
      p += klen + 1;
      size_t o = 0;
      while (*p && *p != '&' && o + 1 < out_sz) {
        if (*p == '%' && isxdigit((unsigned char)p[1]) && isxdigit((unsigned char)p[2])) {
          char hex[3] = {p[1], p[2], '\0'};
          out[o++] = (char)strtol(hex, NULL, 16);
          p += 3;
        } else {
          out[o++] = *p++;
        }
      }
      out[o] = '\0';
      return true;
    }
    const char *amp = strchr(p, '&');
    if (!amp) {
      break;
    }
    p = amp + 1;
  }
  return false;
}

static void send_response(int fd, const char *status, const char *ctype, const char *body) {
  char hdr[256];
  size_t blen = strlen(body);
  int hlen = snprintf(hdr, sizeof(hdr),
                      "HTTP/1.1 %s\r\n"
                      "Content-Type: %s\r\n"
                      "Content-Length: %zu\r\n"
                      "Cache-Control: no-store\r\n"
                      "Connection: close\r\n\r\n",
                      status, ctype, blen);
  if (hlen > 0) {
    (void)send(fd, hdr, (size_t)hlen, MSG_NOSIGNAL);
  }
  if (blen > 0) {
    (void)send(fd, body, blen, MSG_NOSIGNAL);
  }
}

static void handle_client(int fd) {
  struct timeval tv = {.tv_sec = 2, .tv_usec = 0};
  setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
  setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

  char req[2048];
  ssize_t n = recv(fd, req, sizeof(req) - 1, 0);
  if (n <= 0) {
    return;
  }
  req[n] = '\0';

  char method[16] = "", target[512] = "";
  if (sscanf(req, "%15s %511s", method, target) != 2) {
    send_response(fd, "400 Bad Request", "text/plain", "bad request\n");
    return;
  }

  char *query = strchr(target, '?');
  if (query) {
    *query++ = '\0';
  }

  if (strcmp(method, "GET") == 0 && strcmp(target, "/") == 0) {
    send_response(fd, "200 OK", "text/html; charset=utf-8", INDEX_HTML);
    return;
  }

  if (strcmp(method, "GET") == 0 && strcmp(target, "/api/status") == 0) {
    char json[6144];
    build_status_json(json, sizeof(json));
    send_response(fd, "200 OK", "application/json", json);
    return;
  }

  if (strcmp(method, "POST") == 0) {
    if (strcmp(target, "/api/bt/pair") == 0) {
      bt_open_pairing();
      send_response(fd, "200 OK", "application/json", "{\"ok\":true}");
      return;
    }
    if (strcmp(target, "/api/bt/pair/stop") == 0) {
      bt_close_pairing();
      send_response(fd, "200 OK", "application/json", "{\"ok\":true}");
      return;
    }
    if (strcmp(target, "/api/bt/connect") == 0 ||
        strcmp(target, "/api/bt/disconnect") == 0 ||
        strcmp(target, "/api/bt/forget") == 0) {
      char mac[32] = "";
      if (!query_param(query, "mac", mac, sizeof(mac)) || !valid_mac(mac)) {
        send_response(fd, "400 Bad Request", "application/json", "{\"error\":\"invalid mac\"}");
        return;
      }
      if (strcmp(target, "/api/bt/connect") == 0) {
        bt_device_call(mac, "Connect");
      } else if (strcmp(target, "/api/bt/disconnect") == 0) {
        bt_device_call(mac, "Disconnect");
      } else {
        bt_device_call(mac, "Forget");
      }
      send_response(fd, "200 OK", "application/json", "{\"ok\":true}");
      return;
    }
    if (strcmp(target, "/api/volume") == 0) {
      char val[16] = "";
      if (query_param(query, "value", val, sizeof(val))) {
        set_volume_pct((int)strtol(val, NULL, 10));
      }
      send_response(fd, "200 OK", "application/json", "{\"ok\":true}");
      return;
    }
    if (strcmp(target, "/api/mute/speaker") == 0) {
      int cur = get_volume_pct();
      if (cur > 0) {
        FILE *f = fopen(SAVED_VOL_PATH, "w");
        if (f) {
          fprintf(f, "%d\n", cur);
          fclose(f);
        }
        set_volume_pct(0);
      } else {
        int saved = 70;
        FILE *f = fopen(SAVED_VOL_PATH, "r");
        if (f) {
          (void)fscanf(f, "%d", &saved);
          fclose(f);
        }
        set_volume_pct(saved > 0 ? saved : 70);
      }
      send_response(fd, "200 OK", "application/json", "{\"ok\":true}");
      return;
    }
    if (strcmp(target, "/api/mute/mic") == 0) {
      if (access(MIC_MUTE_PATH, F_OK) == 0) {
        unlink(MIC_MUTE_PATH);
      } else {
        int mfd = open(MIC_MUTE_PATH, O_CREAT | O_WRONLY | O_TRUNC, 0644);
        if (mfd >= 0) {
          close(mfd);
        }
      }
      send_response(fd, "200 OK", "application/json", "{\"ok\":true}");
      return;
    }
  }

  send_response(fd, "404 Not Found", "text/plain", "not found\n");
}

int main(int argc, char **argv) {
  int port = (argc >= 2) ? (int)strtol(argv[1], NULL, 10) : 80;
  signal(SIGINT, on_signal);
  signal(SIGTERM, on_signal);
  signal(SIGPIPE, SIG_IGN);

  int srv = socket(AF_INET, SOCK_STREAM, 0);
  if (srv < 0) {
    perror("socket");
    return 1;
  }
  int yes = 1;
  setsockopt(srv, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));

  struct sockaddr_in addr;
  memset(&addr, 0, sizeof(addr));
  addr.sin_family = AF_INET;
  addr.sin_addr.s_addr = htonl(INADDR_ANY);
  addr.sin_port = htons((uint16_t)port);

  if (bind(srv, (struct sockaddr *)&addr, sizeof(addr)) < 0 || listen(srv, 16) < 0) {
    perror("bind/listen");
    close(srv);
    return 1;
  }

  while (!g_stop) {
    int cfd = accept(srv, NULL, NULL);
    if (cfd < 0) {
      if (errno == EINTR) {
        continue;
      }
      usleep(50000);
      continue;
    }
    handle_client(cfd);
    close(cfd);
  }

  close(srv);
  return 0;
}
