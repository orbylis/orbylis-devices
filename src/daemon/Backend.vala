/*
 * Copyright 2026 Orbylis Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* The interface a kind of hardware implements. The service knows nothing else about it: a backend finds devices,
 * says what each can do, changes it and says when something is different. */
public abstract class InputDevices.Backend : Object {
    /* Anything a client can see is different */
    public signal void changed ();
    /* A device (re)connected, so what it was told before may be gone */
    public signal void ready (Device device);

    public GenericArray<Device> devices = new GenericArray<Device> ();
    public GenericArray<Receiver> receivers = new GenericArray<Receiver> ();

    public abstract void start ();

    /* udev reported a hidraw node coming or going */
    public virtual void hardware_changed () {
    }

    public virtual void prepare_for_sleep (bool sleeping) {
    }
}

public class InputDevices.Battery {
    /* 0 to 100, or -1 when the device does not say */
    public int percentage = -1;
    /* "discharging", "charging", "full" or "unknown" */
    public string state = "unknown";
    /* Only a few steps, not a real percentage */
    public bool coarse = false;
}

/* One input device. Capabilities are named and described by a dictionary that holds at least "value"; names that a
 * client does not know are ignored by it, so new ones can be added. */
public abstract class InputDevices.Device : Object {
    public string id = "";
    public string name = "";
    /* "mouse", "keyboard", "touchpad", "trackball" or "other" */
    public string kind = "other";
    public string receiver_id = "";
    /* Names under which the system may already report this device's battery: power_supply names, addresses */
    public string[] system_ids = {};
    public bool online = true;
    public Battery? battery = null;
    public HashTable<string, Variant> capabilities = new HashTable<string, Variant> (str_hash, str_equal);

    protected abstract async void apply (string capability, VariantDict value) throws Error;

    /* Checks @value against what the capability allows, then hands it to the hardware */
    public async void set_value (string capability, Variant value) throws Error {
        var current = capabilities[capability];
        if (current == null) {
            throw new DBusError.INVALID_ARGS ("This device has no %s setting", capability);
        }

        var checked_value = check (capability, new VariantDict (current), new VariantDict (value));
        yield apply (capability, new VariantDict (checked_value));
    }

    /* The capability's description with the parts of @change that are allowed merged in */
    private static Variant check (string capability, VariantDict current, VariantDict change) throws Error {
        var now = current.lookup_value ("value", null);
        var wanted = change.lookup_value ("value", now.get_type ());
        if (wanted == null) {
            throw new DBusError.INVALID_ARGS ("%s needs a value of type %s", capability, now.get_type_string ());
        }

        if (now.is_of_type (VariantType.UINT32)) {
            uint number = wanted.get_uint32 ();
            var values = current.lookup_value ("values", new VariantType ("au"));
            if (values != null) {
                bool found = false;
                for (int i = 0; i < values.n_children (); i++) {
                    found = found || values.get_child_value (i).get_uint32 () == number;
                }

                if (!found) {
                    throw new DBusError.INVALID_ARGS ("%u is not one of the choices for %s", number, capability);
                }
            } else {
                uint min = 0, max = 0, step = 1;
                current.lookup ("min", "u", out min);
                current.lookup ("max", "u", out max);
                current.lookup ("step", "u", out step);
                if (number < min || number > max || (step > 1 && (number - min) % step != 0)) {
                    throw new DBusError.INVALID_ARGS ("%u is out of range for %s", number, capability);
                }
            }
        } else if (now.is_of_type (VariantType.STRING)) {
            require_member (current, "modes", wanted.get_string (), capability);
        } else if (now.is_of_type (VariantType.STRING_ARRAY)) {
            foreach (unowned string item in wanted.get_strv ()) {
                require_member (current, "available", item, capability);
            }
        }

        var result = new VariantDict (current.end ());
        result.insert_value ("value", wanted);
        // The extra numbers some settings take along with their value
        foreach (unowned string extra in new string[] { "threshold", "level" }) {
            var number = change.lookup_value (extra, VariantType.UINT32);
            if (number == null) {
                continue;
            }

            uint max = 0, min = 0;
            result.lookup ("max-" + extra, "u", out max);
            result.lookup ("min-" + extra, "u", out min);
            if (number.get_uint32 () < min || number.get_uint32 () > max) {
                throw new DBusError.INVALID_ARGS ("%s is out of range for %s", extra, capability);
            }

            result.insert_value (extra, number);
        }

        return result.end ();
    }

    private static void require_member (VariantDict current, string list, string item, string capability) throws Error {
        var allowed = current.lookup_value (list, VariantType.STRING_ARRAY);
        if (allowed == null || !(item in allowed.get_strv ())) {
            throw new DBusError.INVALID_ARGS ("%s is not one of the choices for %s", item, capability);
        }
    }

    public Variant to_variant () {
        var dict = new VariantDict ();
        dict.insert ("id", "s", id);
        dict.insert ("name", "s", name);
        dict.insert ("type", "s", kind);
        dict.insert ("receiver", "s", receiver_id);
        dict.insert ("online", "b", online);
        dict.insert_value ("system-ids", new Variant.strv (system_ids));
        if (battery != null) {
            var power = new VariantDict ();
            power.insert ("percentage", "i", battery.percentage);
            power.insert ("state", "s", battery.state);
            power.insert ("coarse", "b", battery.coarse);
            dict.insert_value ("battery", power.end ());
        }

        var all = new VariantBuilder (new VariantType ("a{sv}"));
        capabilities.foreach ((name, value) => all.add ("{sv}", name, value));
        dict.insert_value ("capabilities", all.end ());
        return dict.end ();
    }
}

public class InputDevices.PairedDevice {
    public uint slot;
    public string name = "";
    public string kind = "other";
    public bool online = false;
    public string device_id = "";
}

public class InputDevices.FoundDevice {
    public string id = "";
    public string name = "";
    public string kind = "other";
}

/* What the dialog shows while a receiver is open for new devices */
public class InputDevices.Pairing {
    /* "idle", "searching", "confirm", "done" or "failed" */
    public string state = "idle";
    public GenericArray<FoundDevice> found = new GenericArray<FoundDevice> ();
    public string passkey = "";
    /* "type" the passkey, or click the sequence in @clicks */
    public string method = "";
    public string[] clicks = {};
    /* "timeout", "unsupported", "full" or "failed" */
    public string error = "";
}

/* A dongle that devices are paired to */
public abstract class InputDevices.Receiver : Object {
    public string id = "";
    public string name = "";
    /* The maker's name for the radio: only devices of the same family pair with it */
    public string family = "";
    public uint capacity = 0;
    public GenericArray<PairedDevice> paired = new GenericArray<PairedDevice> ();
    public Pairing pairing = new Pairing ();

    public bool busy { get { return pairing.state == "searching" || pairing.state == "confirm"; } }

    public abstract async void start_pairing () throws Error;
    public abstract async void pair (string found_id) throws Error;
    public abstract async void cancel_pairing () throws Error;
    public abstract async void remove (uint slot) throws Error;

    public Variant to_variant () {
        var dict = new VariantDict ();
        dict.insert ("id", "s", id);
        dict.insert ("name", "s", name);
        dict.insert ("family", "s", family);
        dict.insert ("capacity", "u", capacity);

        var list = new VariantBuilder (new VariantType ("aa{sv}"));
        foreach (unowned var entry in paired) {
            var item = new VariantDict ();
            item.insert ("slot", "u", entry.slot);
            item.insert ("name", "s", entry.name);
            item.insert ("type", "s", entry.kind);
            item.insert ("online", "b", entry.online);
            item.insert ("device-id", "s", entry.device_id);
            list.add_value (item.end ());
        }

        dict.insert_value ("paired", list.end ());

        var found = new VariantBuilder (new VariantType ("aa{sv}"));
        foreach (unowned var entry in pairing.found) {
            var item = new VariantDict ();
            item.insert ("id", "s", entry.id);
            item.insert ("name", "s", entry.name);
            item.insert ("type", "s", entry.kind);
            found.add_value (item.end ());
        }

        var state = new VariantDict ();
        state.insert ("state", "s", pairing.state);
        state.insert_value ("found", found.end ());
        state.insert ("passkey", "s", pairing.passkey);
        state.insert ("method", "s", pairing.method);
        state.insert_value ("clicks", new Variant.strv (pairing.clicks));
        state.insert ("error", "s", pairing.error);
        dict.insert_value ("pairing", state.end ());
        return dict.end ();
    }
}
