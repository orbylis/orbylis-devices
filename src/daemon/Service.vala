/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* com.oculusdesktop.InputDevices1. Apps and plugs update separately from the service, so members are only ever added.
 * Reading is open to all; changing anything is for whoever is at the computer (polkit). */
[DBus (name = "com.oculusdesktop.InputDevices1")]
public class InputDevices.Service : Object {
    private const string CONFIGURE = "com.oculusdesktop.inputdevices.configure";
    private const string PAIR = "com.oculusdesktop.inputdevices.pair";

    /* Devices, receivers or their settings are different: read them again */
    public signal void changed ();

    public uint api_version { get { return 1; } }

    private GenericArray<Backend> backends = new GenericArray<Backend> ();
    private Store store;
    private DBusConnection bus;
    private bool check_callers;
    private uint changed_source = 0;
    private uint owner_watch = 0;
    private string owner = "";

    internal Service (Store store, DBusConnection bus, bool check_callers) {
        this.store = store;
        this.bus = bus;
        this.check_callers = check_callers;
    }

    internal void add_backend (Backend backend) {
        backends.add (backend);
        backend.changed.connect (() => announce ());
        backend.ready.connect ((device) => restore.begin (device));
        backend.start ();
    }

    internal void hardware_changed () {
        foreach (unowned var backend in backends) {
            backend.hardware_changed ();
        }
    }

    internal void prepare_for_sleep (bool sleeping) {
        foreach (unowned var backend in backends) {
            backend.prepare_for_sleep (sleeping);
        }
    }

    private async void restore (Device device) {
        var chosen = store.get_all (device.id);
        var names = new GenericArray<string> ();
        chosen.foreach ((name, value) => names.add (name));
        foreach (unowned string name in names) {
            if (name in device.capabilities) {
                try {
                    yield device.set_value (name, chosen[name]);
                } catch (Error e) {
                    message ("Restoring %s of %s: %s", name, device.name, e.message);
                }
            }
        }

        announce ();
    }

    private void announce () {
        if (changed_source == 0) {
            changed_source = Idle.add (() => {
                changed_source = 0;
                changed ();
                return Source.REMOVE;
            });
        }
    }

    public HashTable<string, Variant>[] get_devices () throws Error {
        HashTable<string, Variant>[] list = {};
        foreach (unowned var backend in backends) {
            foreach (unowned var device in backend.devices) {
                list += (HashTable<string, Variant>) device.to_variant ();
            }
        }

        return list;
    }

    public HashTable<string, Variant>[] get_receivers () throws Error {
        HashTable<string, Variant>[] list = {};
        foreach (unowned var backend in backends) {
            foreach (unowned var receiver in backend.receivers) {
                list += (HashTable<string, Variant>) receiver.to_variant ();
            }
        }

        return list;
    }

    private async void authorize (string action, BusName sender) throws Error {
        if (!check_callers) {
            return;
        }

        var authority = yield Polkit.Authority.get_async ();
        var result = yield authority.check_authorization (new Polkit.SystemBusName (sender), action, null,
                                                          Polkit.CheckAuthorizationFlags.NONE, null);
        if (!result.get_is_authorized ()) {
            throw new DBusError.ACCESS_DENIED ("Only someone at this computer can change its devices");
        }
    }

    private Device find_device (string id) throws Error {
        foreach (unowned var backend in backends) {
            foreach (unowned var device in backend.devices) {
                if (device.id == id) {
                    return device;
                }
            }
        }

        throw new DBusError.INVALID_ARGS ("No such device");
    }

    private Receiver find_receiver (string id) throws Error {
        foreach (unowned var backend in backends) {
            foreach (unowned var receiver in backend.receivers) {
                if (receiver.id == id) {
                    return receiver;
                }
            }
        }

        throw new DBusError.INVALID_ARGS ("No such receiver");
    }

    /* @value is a dictionary with "value" and, for some settings, "level" or "threshold" */
    public async void set_value (string device_id, string capability, HashTable<string, Variant> value,
                                 BusName sender) throws Error {
        // Copied before waiting: Vala does not keep arguments across a yield
        var builder = new VariantBuilder (new VariantType ("a{sv}"));
        value.foreach ((key, item) => builder.add ("{sv}", key, item));
        var change = builder.end ();

        yield authorize (CONFIGURE, sender);
        var device = find_device (device_id);
        yield device.set_value (capability, change);
        store.put (device.id, capability, remembered (device.capabilities[capability]));
        announce ();
    }

    /* The parts of a capability's description that are a choice, not a description */
    private static Variant remembered (Variant capability) {
        var from = new VariantDict (capability);
        var keep = new VariantDict ();
        foreach (unowned string key in new string[] { "value", "level", "threshold" }) {
            var item = from.lookup_value (key, null);
            if (item != null) {
                keep.insert_value (key, item);
            }
        }

        return keep.end ();
    }

    /* Pairing is open only while whoever asked for it is still there to watch */
    private void watch_owner (BusName sender, Receiver receiver) {
        unwatch_owner ();
        owner = sender;
        owner_watch = bus.signal_subscribe ("org.freedesktop.DBus", "org.freedesktop.DBus", "NameOwnerChanged",
                                            "/org/freedesktop/DBus", owner, DBusSignalFlags.NONE,
                                            (connection, from, path, iface, name, parameters) => {
            string new_owner;
            parameters.get ("(sss)", null, null, out new_owner);
            if (new_owner == "") {
                unwatch_owner ();
                if (receiver.busy) {
                    receiver.cancel_pairing.begin ();
                }
            }
        });
    }

    private void unwatch_owner () {
        if (owner_watch != 0) {
            bus.signal_unsubscribe (owner_watch);
            owner_watch = 0;
        }
    }

    public async void start_pairing (string receiver_id, BusName sender) throws Error {
        yield authorize (PAIR, sender);
        var receiver = find_receiver (receiver_id);
        if (receiver.paired.length >= receiver.capacity) {
            throw new DBusError.LIMITS_EXCEEDED ("This receiver has no free place");
        }

        watch_owner (sender, receiver);
        yield receiver.start_pairing ();
        announce ();
    }

    public async void pair_device (string receiver_id, string found_id, BusName sender) throws Error {
        yield authorize (PAIR, sender);
        var receiver = find_receiver (receiver_id);
        yield receiver.pair (found_id);
        announce ();
    }

    public async void cancel_pairing (string receiver_id, BusName sender) throws Error {
        yield authorize (PAIR, sender);
        var receiver = find_receiver (receiver_id);
        unwatch_owner ();
        yield receiver.cancel_pairing ();
        announce ();
    }

    public async void remove_device (string receiver_id, uint slot, BusName sender) throws Error {
        yield authorize (PAIR, sender);
        var receiver = find_receiver (receiver_id);
        yield receiver.remove (slot);
        announce ();
    }
}
