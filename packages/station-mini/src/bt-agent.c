#include <dbus/dbus.h>
#include <fcntl.h>
#include <linux/i2c-dev.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>

#define AGENT_PATH "/org/station/agent"
#define ADAPTER_PATH "/org/bluez/hci0"
#define PAIRING_UNTIL_PATH "/run/bt-pairing-until"

#define SN3236_BUS "/dev/i2c-0"
#define SN3236_ADDR 0x3c

static volatile sig_atomic_t g_stop = 0;

static void on_signal(int sig) {
  (void)sig;
  g_stop = 1;
}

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

static int64_t read_pairing_until(void) {
  FILE *f = fopen(PAIRING_UNTIL_PATH, "r");
  if (!f) {
    return 0;
  }
  long long v = 0;
  if (fscanf(f, "%lld", &v) != 1) {
    v = 0;
  }
  fclose(f);
  return (int64_t)v;
}

static bool pairing_window_open(void) {
  int64_t until = read_pairing_until();
  return until > 0 && (int64_t)time(NULL) < until;
}

static void set_dbus_bool_prop(DBusConnection *conn, const char *path,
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

static bool get_dbus_bool_prop(DBusConnection *conn, const char *path,
                               const char *iface, const char *prop) {
  DBusMessage *msg = dbus_message_new_method_call(
      "org.bluez", path, "org.freedesktop.DBus.Properties", "Get");
  if (!msg) {
    return false;
  }
  DBusMessageIter args;
  dbus_message_iter_init_append(msg, &args);
  dbus_message_iter_append_basic(&args, DBUS_TYPE_STRING, &iface);
  dbus_message_iter_append_basic(&args, DBUS_TYPE_STRING, &prop);

  DBusMessage *reply = dbus_connection_send_with_reply_and_block(conn, msg, 2000, NULL);
  dbus_message_unref(msg);
  if (!reply) {
    return false;
  }

  bool result = false;
  DBusMessageIter iter, var;
  if (dbus_message_iter_init(reply, &iter) &&
      dbus_message_iter_get_arg_type(&iter) == DBUS_TYPE_VARIANT) {
    dbus_message_iter_recurse(&iter, &var);
    if (dbus_message_iter_get_arg_type(&var) == DBUS_TYPE_BOOLEAN) {
      dbus_bool_t b = FALSE;
      dbus_message_iter_get_basic(&var, &b);
      result = (b != FALSE);
    }
  }
  dbus_message_unref(reply);
  return result;
}

static void lock_adapter(DBusConnection *conn) {
  set_dbus_bool_prop(conn, ADAPTER_PATH, "org.bluez.Adapter1", "Discoverable", false);
  set_dbus_bool_prop(conn, ADAPTER_PATH, "org.bluez.Adapter1", "Pairable", false);
  unlink(PAIRING_UNTIL_PATH);
}

static DBusHandlerResult handle_agent_msg(DBusConnection *conn, DBusMessage *msg, void *data) {
  (void)data;
  if (!dbus_message_has_interface(msg, "org.bluez.Agent1")) {
    return DBUS_HANDLER_RESULT_NOT_YET_HANDLED;
  }

  const char *member = dbus_message_get_member(msg);
  if (!member) {
    return DBUS_HANDLER_RESULT_NOT_YET_HANDLED;
  }

  if (strcmp(member, "Release") == 0 || strcmp(member, "Cancel") == 0) {
    DBusMessage *reply = dbus_message_new_method_return(msg);
    if (reply) {
      dbus_connection_send(conn, reply, NULL);
      dbus_message_unref(reply);
    }
    return DBUS_HANDLER_RESULT_HANDLED;
  }

  if (strcmp(member, "AuthorizeService") == 0 ||
      strcmp(member, "RequestConfirmation") == 0 ||
      strcmp(member, "RequestAuthorization") == 0) {
    const char *dev_path = NULL;
    DBusMessageIter iter;
    if (dbus_message_iter_init(msg, &iter) &&
        dbus_message_iter_get_arg_type(&iter) == DBUS_TYPE_OBJECT_PATH) {
      dbus_message_iter_get_basic(&iter, &dev_path);
    }

    bool trusted = dev_path && get_dbus_bool_prop(conn, dev_path, "org.bluez.Device1", "Trusted");
    bool window_open = pairing_window_open();

    if (!trusted && !window_open) {
      DBusMessage *err = dbus_message_new_error(
          msg, "org.bluez.Error.Rejected", "Pairing is locked");
      if (err) {
        dbus_connection_send(conn, err, NULL);
        dbus_message_unref(err);
      }
      return DBUS_HANDLER_RESULT_HANDLED;
    }

    DBusMessage *reply = dbus_message_new_method_return(msg);
    if (reply) {
      dbus_connection_send(conn, reply, NULL);
      dbus_message_unref(reply);
    }

    if (dev_path && !trusted) {
      set_dbus_bool_prop(conn, dev_path, "org.bluez.Device1", "Trusted", true);
    }
    if (window_open && strcmp(member, "AuthorizeService") == 0) {
      lock_adapter(conn);
      led_set(0, 120, 40, false);
      usleep(400000);
      led_set(0, 0, 0, true);
    }
    return DBUS_HANDLER_RESULT_HANDLED;
  }

  DBusMessage *err = dbus_message_new_error(
      msg, "org.bluez.Error.Rejected", "Unsupported method");
  if (err) {
    dbus_connection_send(conn, err, NULL);
    dbus_message_unref(err);
  }
  return DBUS_HANDLER_RESULT_HANDLED;
}

static bool register_agent(DBusConnection *conn) {
  DBusMessage *msg = dbus_message_new_method_call(
      "org.bluez", "/org/bluez", "org.bluez.AgentManager1", "RegisterAgent");
  if (!msg) {
    return false;
  }
  const char *path = AGENT_PATH;
  const char *cap = "NoInputNoOutput";
  dbus_message_append_args(msg, DBUS_TYPE_OBJECT_PATH, &path,
                           DBUS_TYPE_STRING, &cap, DBUS_TYPE_INVALID);
  DBusMessage *reply = dbus_connection_send_with_reply_and_block(conn, msg, 3000, NULL);
  dbus_message_unref(msg);
  if (!reply) {
    return false;
  }
  dbus_message_unref(reply);

  msg = dbus_message_new_method_call(
      "org.bluez", "/org/bluez", "org.bluez.AgentManager1", "RequestDefaultAgent");
  if (!msg) {
    return false;
  }
  dbus_message_append_args(msg, DBUS_TYPE_OBJECT_PATH, &path, DBUS_TYPE_INVALID);
  reply = dbus_connection_send_with_reply_and_block(conn, msg, 3000, NULL);
  dbus_message_unref(msg);
  if (reply) {
    dbus_message_unref(reply);
  }
  return true;
}

int main(void) {
  signal(SIGINT, on_signal);
  signal(SIGTERM, on_signal);

  DBusError err;
  dbus_error_init(&err);

  DBusConnection *conn = NULL;
  for (int i = 0; i < 30 && !g_stop; i++) {
    conn = dbus_bus_get(DBUS_BUS_SYSTEM, &err);
    if (conn) {
      break;
    }
    dbus_error_free(&err);
    usleep(500000);
  }
  if (!conn) {
    return 1;
  }

  static const DBusObjectPathVTable vtable = {
      .unregister_function = NULL,
      .message_function = handle_agent_msg,
  };
  dbus_connection_register_object_path(conn, AGENT_PATH, &vtable, NULL);

  for (int i = 0; i < 20 && !g_stop; i++) {
    if (register_agent(conn)) {
      break;
    }
    usleep(500000);
  }

  /* Ensure adapter is powered and locked down on startup. */
  set_dbus_bool_prop(conn, ADAPTER_PATH, "org.bluez.Adapter1", "Powered", true);
  lock_adapter(conn);

  bool was_open = false;
  while (!g_stop) {
    dbus_connection_read_write_dispatch(conn, 500);
    int64_t until = read_pairing_until();
    if (until > 0) {
      if ((int64_t)time(NULL) >= until) {
        lock_adapter(conn);
        led_set(0, 0, 0, true);
        was_open = false;
      } else {
        was_open = true;
      }
    } else if (was_open) {
      was_open = false;
    }
  }

  dbus_connection_unref(conn);
  return 0;
}
