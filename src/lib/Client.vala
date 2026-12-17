/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

[DBus (name = "com.oculusdesktop.InputDevices1")]
private interface OculusDevices.Service : Object {
    public signal void changed ();
    public abstract async HashTable<string, Variant>[] get_devices () throws Error;
    public abstract async HashTable<string, Variant>[] get_receivers () throws Error;
    public abstract async void set_value (string device, string capability, HashTable<string, Variant> value)
        throws Error;
    public abstract async void start_pairing (string receiver) throws Error;
    public abstract async void pair_device (string receiver, string found) throws Error;
    public abstract async void cancel_pairing (string receiver) throws Error;
    public abstract async void remove_device (string receiver, uint slot) throws Error;
}

/* A mouse or keyboard as the service describes it */
public class OculusDevices.Device : Object {
    private VariantDict info;

    internal Device (HashTable<string, Variant> properties) {
        info = dict (properties);
    }

    internal static VariantDict dict (HashTable<string, Variant> properties) {
        var builder = new VariantBuilder (new VariantType ("a{sv}"));
        properties.foreach ((key, value) => builder.add ("{sv}", key, value));
        return new VariantDict (builder.end ());
    }

    private string text (string key) {
        var value = info.lookup_value (key, VariantType.STRING);
        return value == null ? "" : value.get_string ();
    }

    public string id { owned get { return text ("id"); } }
    public string name { owned get { return text ("name"); } }
    /* "mouse", "keyboard", "touchpad", "trackball" or "other" */
    public string kind { owned get { return text ("type"); } }

    public bool online {
        get {
            var value = info.lookup_value ("online", VariantType.BOOLEAN);
            return value != null && value.get_boolean ();
        }
    }

    public string[] system_ids {
        owned get {
            var value = info.lookup_value ("system-ids", VariantType.STRING_ARRAY);
            return value == null ? new string[0] : value.dup_strv ();
        }
    }

    public bool has_battery { get { return info.contains ("battery"); } }

    private VariantDict battery () {
        return new VariantDict (info.lookup_value ("battery", VariantType.VARDICT));
    }

    /* 0 to 100, or -1 when unknown */
    public int battery_percentage {
        get {
            int percentage = -1;
            if (has_battery) {
                battery ().lookup ("percentage", "i", out percentage);
            }

            return percentage;
        }
    }

    /* "discharging", "charging", "full" or "unknown" */
    public string battery_state {
        owned get {
            string state = "unknown";
            if (has_battery) {
                battery ().lookup ("state", "s", out state);
            }

            return state;
        }
    }

    /* The device only knows a few levels, not a percentage */
    public bool battery_coarse {
        get {
            bool coarse = false;
            if (has_battery) {
                battery ().lookup ("coarse", "b", out coarse);
            }

            return coarse;
        }
    }

    /* The description of a setting, or null when this device does not have it */
    public VariantDict? capability (string name) {
        var all = info.lookup_value ("capabilities", VariantType.VARDICT);
        var one = all == null ? null : all.lookup_value (name, VariantType.VARDICT);
        return one == null ? null : new VariantDict (one);
    }

    public string battery_icon_name () {
        int percentage = battery_percentage;
        var level = percentage < 0 ? "good" : percentage < 10 ? "empty" : percentage < 37 ? "caution"
                  : percentage < 62 ? "low" : percentage < 87 ? "good" : "full";
        return "battery-%s%s".printf (level, battery_state == "charging" ? "-charging" : "");
    }

    public string battery_description () {
        int percentage = battery_percentage;
        if (percentage < 0) {
            return _("Unknown");
        }

        if (battery_state == "full") {
            return _("Fully charged");
        }

        if (battery_coarse) {
            var level = percentage < 20 ? _("Critical") : percentage < 40 ? _("Low") : percentage < 60 ? _("Good")
                      : percentage < 80 ? _("High") : _("Full");
            return battery_state == "charging" ? _("%s, charging").printf (level) : level;
        }

        return (battery_state == "charging" ? _("%d%% charged") : _("%d%% remaining")).printf (percentage);
    }
}

public class OculusDevices.PairedDevice : Object {
    public uint slot { get; internal set; }
    public string name { get; internal set; default = ""; }
    public string kind { get; internal set; default = "other"; }
    public bool online { get; internal set; }
}

public class OculusDevices.FoundDevice : Object {
    public string id { get; internal set; default = ""; }
    public string name { get; internal set; default = ""; }
    public string kind { get; internal set; default = "other"; }
}

public class OculusDevices.Receiver : Object {
    public string id { get; internal set; default = ""; }
    public string name { get; internal set; default = ""; }
    public string family { get; internal set; default = ""; }
    public uint capacity { get; internal set; }
    public GenericArray<PairedDevice> paired = new GenericArray<PairedDevice> ();
    /* "idle", "searching", "confirm", "done" or "failed" */
    public string state { get; internal set; default = "idle"; }
    public GenericArray<FoundDevice> found = new GenericArray<FoundDevice> ();
    public string passkey { get; internal set; default = ""; }
    public string method { get; internal set; default = ""; }
    public string[] clicks = {};
    public string error { get; internal set; default = ""; }

    public bool has_room { get { return paired.length < capacity; } }

    private static string text (VariantDict from, string key) {
        var value = from.lookup_value (key, VariantType.STRING);
        return value == null ? "" : value.get_string ();
    }

    private static uint number (VariantDict from, string key) {
        var value = from.lookup_value (key, VariantType.UINT32);
        return value == null ? 0 : value.get_uint32 ();
    }

    internal Receiver.from_properties (HashTable<string, Variant> properties) {
        var info = Device.dict (properties);
        id = text (info, "id");
        name = text (info, "name");
        family = text (info, "family");
        capacity = number (info, "capacity");

        var list = info.lookup_value ("paired", new VariantType ("aa{sv}"));
        for (int i = 0; list != null && i < list.n_children (); i++) {
            var item = new VariantDict (list.get_child_value (i));
            bool online = false;
            item.lookup ("online", "b", out online);
            paired.add (new PairedDevice () {
                slot = number (item, "slot"), name = text (item, "name"), kind = text (item, "type"), online = online
            });
        }

        var pairing = info.lookup_value ("pairing", VariantType.VARDICT);
        if (pairing == null) {
            return;
        }

        var progress = new VariantDict (pairing);
        state = text (progress, "state");
        passkey = text (progress, "passkey");
        method = text (progress, "method");
        error = text (progress, "error");
        var sequence = progress.lookup_value ("clicks", VariantType.STRING_ARRAY);
        if (sequence != null) {
            clicks = sequence.dup_strv ();
        }

        var candidates = progress.lookup_value ("found", new VariantType ("aa{sv}"));
        for (int i = 0; candidates != null && i < candidates.n_children (); i++) {
            var item = new VariantDict (candidates.get_child_value (i));
            found.add (new FoundDevice () { id = text (item, "id"), name = text (item, "name"),
                                            kind = text (item, "type") });
        }
    }
}

/* What Settings and the panel know about mice and keyboards. Never starts the service: it runs when there is hardware
 * for it, and without it there is simply nothing to show. */
public class OculusDevices.Client : Object {
    private const string NAME = "com.oculusdesktop.InputDevices1";
    private static Client? instance = null;

    /* Devices, receivers or batteries are different */
    public signal void changed ();

    public GenericArray<Device> devices = new GenericArray<Device> ();
    public GenericArray<Receiver> receivers = new GenericArray<Receiver> ();

    private Service? service = null;
    private DBusConnection? system = null;
    private bool reading = false;
    private bool again = false;
    /* Names of everything UPower already shows */
    private GenericSet<string> reported = new GenericSet<string> (str_hash, str_equal);

    public static unowned Client get_default () {
        if (instance == null) {
            instance = new Client ();
        }

        return instance;
    }

    construct {
        Intl.bindtextdomain (GETTEXT_PACKAGE, LOCALEDIR);
        Intl.bind_textdomain_codeset (GETTEXT_PACKAGE, "UTF-8");
        connect_to_bus.begin ();
    }

    private async void connect_to_bus () {
        try {
            system = yield Bus.get (BusType.SYSTEM);
        } catch (IOError e) {
            warning ("%s", e.message);
            return;
        }

        foreach (unowned string signal_name in new string[] { "DeviceAdded", "DeviceRemoved" }) {
            system.signal_subscribe ("org.freedesktop.UPower", "org.freedesktop.UPower", signal_name,
                                     "/org/freedesktop/UPower", null, DBusSignalFlags.NONE,
                                     () => read_reported.begin ());
        }

        Bus.watch_name_on_connection (system, NAME, BusNameWatcherFlags.NONE,
            () => appeared.begin (),
            () => {
                service = null;
                devices.remove_range (0, devices.length);
                receivers.remove_range (0, receivers.length);
                changed ();
            });
    }

    private async void appeared () {
        try {
            service = yield system.get_proxy<Service> (NAME, "/com/oculusdesktop/InputDevices1",
                                                       DBusProxyFlags.DO_NOT_AUTO_START
                                                       | DBusProxyFlags.DO_NOT_LOAD_PROPERTIES);
            service.changed.connect (() => read.begin ());
        } catch (IOError e) {
            warning ("%s", e.message);
            return;
        }

        yield read_reported ();
        yield read ();
    }

    private async void read () {
        if (reading) {
            again = true;
            return;
        }

        reading = true;
        do {
            again = false;
            try {
                var found_devices = yield service.get_devices ();
                var found_receivers = yield service.get_receivers ();
                devices.remove_range (0, devices.length);
                foreach (unowned var properties in found_devices) {
                    devices.add (new Device (properties));
                }

                receivers.remove_range (0, receivers.length);
                foreach (unowned var properties in found_receivers) {
                    receivers.add (new Receiver.from_properties (properties));
                }
            } catch (Error e) {
                warning ("Reading input devices: %s", e.message);
            }
        } while (again && service != null);

        reading = false;
        changed ();
    }

    private async Variant? upower (string path, string method, Variant? arguments) {
        try {
            return yield system.call ("org.freedesktop.UPower", path,
                                      method == "Get" || method == "GetAll" ? "org.freedesktop.DBus.Properties"
                                      : "org.freedesktop.UPower", method, arguments, null, DBusCallFlags.NONE, -1);
        } catch (Error e) {
            debug ("UPower: %s", e.message);
            return null;
        }
    }

    private async void read_reported () {
        var names = new GenericSet<string> (str_hash, str_equal);
        var reply = yield upower ("/org/freedesktop/UPower", "EnumerateDevices", null);
        if (reply == null) {
            return;
        }

        var paths = reply.get_child_value (0);
        for (int i = 0; i < paths.n_children (); i++) {
            var properties = yield upower (paths.get_child_value (i).get_string (), "GetAll",
                                           new Variant ("(s)", "org.freedesktop.UPower.Device"));
            if (properties == null) {
                continue;
            }

            var dict = new VariantDict (properties.get_child_value (0));
            foreach (unowned string key in new string[] { "NativePath", "Serial" }) {
                var value = dict.lookup_value (key, VariantType.STRING);
                if (value != null && value.get_string () != "") {
                    // Bluetooth batteries are named by the address at the end of an object path
                    var name = value.get_string ().down ();
                    names.add (name);
                    var at = name.last_index_of ("/dev_");
                    if (at >= 0) {
                        names.add (name.substring (at + 5).replace ("_", ":"));
                    }
                }
            }
        }

        reported = (owned) names;
        changed ();
    }

    /* Devices with a battery that UPower does not already show */
    public Device[] battery_devices () {
        Device[] list = {};
        foreach (unowned var device in devices) {
            if (!device.has_battery) {
                continue;
            }

            bool listed = false;
            foreach (unowned string name in device.system_ids) {
                listed = listed || name.down () in reported;
            }

            if (!listed) {
                list += device;
            }
        }

        return list;
    }

    public unowned Device? find (string id) {
        foreach (unowned var device in devices) {
            if (device.id == id) {
                return device;
            }
        }

        return null;
    }

    private Service need () throws Error {
        if (service == null) {
            throw new IOError.NOT_CONNECTED (_("The device service is not running"));
        }

        return service;
    }

    public async void set_value (string device, string capability, Variant value) throws Error {
        yield need ().set_value (device, capability, (HashTable<string, Variant>) value);
    }

    public async void start_pairing (string receiver) throws Error {
        yield need ().start_pairing (receiver);
    }

    public async void pair_device (string receiver, string found) throws Error {
        yield need ().pair_device (receiver, found);
    }

    public async void cancel_pairing (string receiver) throws Error {
        yield need ().cancel_pairing (receiver);
    }

    public async void remove_device (string receiver, uint slot) throws Error {
        yield need ().remove_device (receiver, slot);
    }
}
