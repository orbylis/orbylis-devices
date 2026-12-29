/*
 * Copyright 2026 Orbylis Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* A receiver several devices are paired to. The two kinds differ in how their places are read and how pairing goes. */
public class InputDevices.Hidpp.Receiver : InputDevices.Receiver {
    public const uint16 BOLT = 0xc548;
    public const uint16[] UNIFYING = { 0xc52b, 0xc532 };

    private const uint REG_NOTIFICATIONS = 0x00;
    private const uint REG_PAIRING = 0xb2;
    private const uint REG_INFO = 0xb5;
    private const uint REG_DISCOVERY = 0xc0;
    private const uint REG_BOLT_PAIRING = 0xc1;
    private const uint8 OPEN_SECONDS = 30;

    public signal void device_online (Device device);
    public signal void device_removed (Device device);
    public signal void changed ();

    public Link link { get; private set; }
    public bool bolt { get; private set; }
    /* Don't change anything on the receiver, only read */
    public bool read_only = false;

    private HashTable<uint, Device> devices = new HashTable<uint, Device> (direct_hash, direct_equal);
    private GenericSet<uint> loading = new GenericSet<uint> (direct_hash, direct_equal);
    private uint guard = 0;
    private uint discovery_round = 0;

    /* A device being discovered tells its address and its name separately */
    private class Candidate {
        public FoundDevice shown = new FoundDevice ();
        public uint8 address[6];
        public uint8 authentication;
        public bool complete = false;
    }

    private HashTable<uint, Candidate> candidates = new HashTable<uint, Candidate> (direct_hash, direct_equal);
    private Candidate? chosen = null;

    public Receiver (Link link, uint16 product, string id) {
        this.link = link;
        this.id = id;
        bolt = product == BOLT;
        family = bolt ? "Bolt" : "Unifying";
        name = "%s receiver".printf (family);
        capacity = 6;
        link.notification.connect (on_notification);
    }

    private static string kind_name (uint kind) {
        switch (kind) {
            case 1:
                return "keyboard";
            case 2:
                return "mouse";
            case 8:
                return "trackball";
            case 9:
                return "touchpad";
            default:
                return "other";
        }
    }

    public Device[] live_devices () {
        Device[] list = {};
        devices.foreach ((slot, device) => list += device);
        return list;
    }

    public async void refresh () {
        try {
            if (!read_only) {
                var flags = yield link.read_register (REG_NOTIFICATIONS);
                // Tell us when a device connects, keeping what others asked for
                yield link.write_register (REG_NOTIFICATIONS, { flags[0], flags[1] | 0x01, flags[2] });
            }

            if (!bolt) {
                var info = yield link.read_register (REG_INFO, { 0x03 });
                if (info[6] >= 1 && info[6] <= 6) {
                    capacity = info[6];
                }
            }
        } catch (Error e) {
            warning ("Receiver %s: %s", id, e.message);
        }

        for (uint slot = 1; slot <= capacity; slot++) {
            yield read_slot (slot);
        }

        changed ();
    }

    private PairedDevice? find_slot (uint slot) {
        foreach (unowned var entry in paired) {
            if (entry.slot == slot) {
                return entry;
            }
        }

        return null;
    }

    private void forget (uint slot) {
        for (int i = 0; i < paired.length; i++) {
            if (paired[i].slot == slot) {
                paired.remove_index (i);
                break;
            }
        }

        var device = devices[slot];
        if (device != null) {
            devices.remove (slot);
            device_removed (device);
        }
    }

    private async void read_slot (uint slot) {
        var entry = new PairedDevice () { slot = slot };
        string serial = "";
        try {
            var sub = (uint8) (bolt ? 0x50 + slot : 0x20 + slot - 1);
            var info = yield link.read_register (REG_INFO, { sub });
            if (info[0] != sub) {
                return;
            }

            if (bolt) {
                entry.kind = kind_name (info[1] & 0x0f);
                serial = "%02x%02x%02x%02x".printf (info[4], info[5], info[6], info[7]);
                var reply = yield link.read_register (REG_INFO, { (uint8) (0x60 + slot), 0x01 });
                entry.name = ascii (reply, 3, reply[2]);
            } else {
                entry.kind = kind_name (info[7] & 0x0f);
                var extended = yield link.read_register (REG_INFO, { (uint8) (0x30 + slot - 1) });
                serial = "%02x%02x%02x%02x".printf (extended[1], extended[2], extended[3], extended[4]);
                var reply = yield link.read_register (REG_INFO, { (uint8) (0x40 + slot - 1) });
                entry.name = ascii (reply, 2, reply[1]);
            }
        } catch (Error e) {
            // An empty place answers with an error
            forget (slot);
            return;
        }

        var known = find_slot (slot);
        if (known != null) {
            entry.online = known.online;
            entry.device_id = known.device_id;
            paired.remove (known);
        }

        paired.add (entry);
        yield load_device (slot, serial);
    }

    private static string ascii (uint8[] data, int from, int length) {
        var text = new StringBuilder ();
        for (int i = from; i < from + length && i < data.length && data[i] != 0; i++) {
            text.append_c ((char) data[i]);
        }

        return text.str.make_valid ();
    }

    /* Asks the device itself; one that is off or asleep does not answer */
    private async void load_device (uint slot, string serial = "") {
        if (slot in loading) {
            return;
        }

        loading.add (slot);
        var device = devices[slot];
        bool fresh = device == null;
        if (fresh) {
            device = new Device (link, (uint8) slot);
            var entry = find_slot (slot);
            if (entry != null) {
                device.name = entry.name;
                device.kind = entry.kind;
            }

            device.id = serial != "" ? "hidpp-" + serial : "%s-%u".printf (id, slot);
            device.receiver_id = id;
        }

        bool answered = false;
        try {
            answered = yield device.load ();
        } catch (Error e) {
            debug ("Device %u of %s: %s", slot, id, e.message);
        }

        loading.remove (slot);
        var entry = find_slot (slot);
        if (entry != null) {
            entry.online = answered;
        }

        if (answered) {
            devices[slot] = device;
            device.online = true;
            if (entry != null) {
                entry.device_id = device.id;
                // The receiver only keeps a short form of the name
                entry.name = device.name;
            }

            device_online (device);
        } else if (!fresh) {
            device.online = false;
        }

        changed ();
    }

    private void set_offline (uint slot) {
        var entry = find_slot (slot);
        if (entry != null) {
            entry.online = false;
        }

        var device = devices[slot];
        if (device != null) {
            device.online = false;
        }

        changed ();
    }

    private void on_notification (uint8 number, uint8 sub_id, uint8 address, uint8[] data) {
        switch (sub_id) {
            case 0x40:
                if (address == 0x02) {
                    forget (number);
                    changed ();
                }

                break;
            case 0x41:
                if ((data[0] & 0x40) != 0) {
                    set_offline (number);
                } else if (find_slot (number) == null) {
                    read_slot.begin (number);
                } else {
                    load_device.begin (number);
                }

                break;
            case 0x4a:
                lock_changed ((address & 1) != 0, data[0]);
                break;
            case 0x4d: {
                var passkey = ascii (data, 0, 6);
                if (chosen != null && busy) {
                    show_passkey (passkey);
                }

                break;
            }
            case 0x4f:
                discovered (address, data);
                break;
            case 0x53:
                // Address 0 while discovering
                if (address != 0 && pairing.state == "searching" && chosen == null) {
                    end_pairing (data[0] == 0x01 || data[0] == 0 ? "timeout" : "failed");
                }

                break;
            case 0x54:
                if (address == 0x02 && data[0] == 0) {
                    paired_to (data[7]);
                } else if (data[0] != 0 && busy) {
                    end_pairing (data[0] == 0x01 ? "timeout" : "failed");
                }

                break;
            default: {
                if (sub_id >= 0x40) {
                    break;
                }

                var device = devices[number];
                if (device == null) {
                    break;
                }

                if (device.asks_for_setup (sub_id, address, data)) {
                    load_device.begin (number);
                } else if (device.handle_event (sub_id, address, data)) {
                    changed ();
                }

                break;
            }
        }
    }

    private void paired_to (uint slot) {
        pairing = new Pairing () { state = "done" };
        stop_guard ();
        read_slot.begin (slot);
        changed ();
    }

    /* Unifying: the receiver says when it stops waiting */
    private void lock_changed (bool open, uint8 error) {
        if (open || pairing.state != "searching") {
            return;
        }

        if (error == 0) {
            pairing = new Pairing () { state = "done" };
            stop_guard ();
            refresh.begin ();
            changed ();
        } else {
            end_pairing (error == 0x01 || error == 0x06 ? "timeout" : error == 0x02 ? "unsupported"
                         : error == 0x03 ? "full" : "failed");
        }
    }

    private void end_pairing (string error) {
        stop_guard ();
        chosen = null;
        pairing = new Pairing () { state = "failed", error = error };
        changed ();
    }

    private void discovered (uint8 address, uint8[] data) {
        if (pairing.state != "searching" || chosen != null) {
            return;
        }

        uint counter = address + 256 * data[0];
        var candidate = candidates[counter];
        if (candidate == null) {
            candidate = new Candidate ();
            candidates[counter] = candidate;
        }

        if (data[1] == 0) {
            candidate.shown.kind = kind_name (data[3] & 0x0f);
            var text = new StringBuilder ();
            for (int i = 0; i < 6; i++) {
                candidate.address[i] = data[6 + i];
                text.append_printf ("%02x", data[6 + i]);
            }

            candidate.authentication = data[14];
            candidate.shown.id = text.str;
            candidate.complete = true;
        } else if (data[1] == 1) {
            candidate.shown.name = ascii (data, 3, data[2]);
        }

        if (candidate.complete && candidate.shown.name != "") {
            foreach (unowned var shown in pairing.found) {
                if (shown.id == candidate.shown.id) {
                    return;
                }
            }

            pairing.found.add (candidate.shown);
            changed ();
        }
    }

    private void show_passkey (string passkey) {
        pairing.state = "confirm";
        pairing.passkey = passkey;
        if ((chosen.authentication & 0x01) != 0) {
            pairing.method = "type";
        } else {
            // Mice: ten clicks spelling the number in binary, then both buttons
            pairing.method = "clicks";
            uint number = int.parse (passkey);
            string[] clicks = {};
            for (int bit = 9; bit >= 0; bit--) {
                clicks += (number & (1 << bit)) != 0 ? "right" : "left";
            }

            clicks += "both";
            pairing.clicks = clicks;
        }

        changed ();
    }

    private void stop_guard () {
        if (guard != 0) {
            Source.remove (guard);
            guard = 0;
        }
    }

    public override async void start_pairing () throws Error {
        if (busy) {
            throw new DBusError.FAILED ("Already pairing");
        }

        candidates.remove_all ();
        chosen = null;
        pairing = new Pairing () { state = "searching" };
        uint round = ++discovery_round;
        try {
            if (bolt) {
                yield link.write_register (REG_DISCOVERY, { OPEN_SECONDS, 0x01 });
            } else {
                yield link.write_register (REG_PAIRING, { 0x01, 0x00, OPEN_SECONDS });
            }
        } catch (Error e) {
            end_pairing ("failed");
            throw e;
        }

        // Should the receiver never say that it gave up
        stop_guard ();
        guard = Timeout.add_seconds (OPEN_SECONDS * 2, () => {
            guard = 0;
            if (round == discovery_round && busy) {
                cancel_pairing.begin (() => end_pairing ("timeout"));
            }

            return Source.REMOVE;
        });
        changed ();
    }

    public override async void pair (string found_id) throws Error {
        Candidate? wanted = null;
        candidates.foreach ((counter, candidate) => {
            if (candidate.shown.id == found_id) {
                wanted = candidate;
            }
        });

        if (!bolt || wanted == null || pairing.state != "searching") {
            throw new DBusError.INVALID_ARGS ("No such device is waiting");
        }

        chosen = wanted;
        pairing.state = "confirm";
        uint8 entropy = wanted.shown.kind == "keyboard" ? 20 : 10;
        try {
            yield link.write_register (REG_DISCOVERY, { OPEN_SECONDS, 0x02 });
            uint8[] request = { 0x01, 0x00 };
            for (int i = 0; i < 6; i++) {
                request += wanted.address[i];
            }

            request += wanted.authentication;
            request += entropy;
            yield link.write_register (REG_BOLT_PAIRING, request, true);
        } catch (Error e) {
            end_pairing ("failed");
            throw e;
        }

        changed ();
    }

    public override async void cancel_pairing () throws Error {
        bool was_confirming = pairing.state == "confirm";
        bool was_busy = busy;
        stop_guard ();
        chosen = null;
        candidates.remove_all ();
        pairing = new Pairing ();
        changed ();
        if (!was_busy) {
            return;
        }

        if (!bolt) {
            yield link.write_register (REG_PAIRING, { 0x02, 0x00, 0x00 });
        } else if (was_confirming) {
            yield link.write_register (REG_BOLT_PAIRING, { 0x02, 0x00 }, true);
        } else {
            yield link.write_register (REG_DISCOVERY, { OPEN_SECONDS, 0x02 });
        }
    }

    public override async void remove (uint slot) throws Error {
        if (find_slot (slot) == null) {
            throw new DBusError.INVALID_ARGS ("Nothing is paired there");
        }

        if (bolt) {
            yield link.write_register (REG_BOLT_PAIRING, { 0x03, (uint8) slot }, true);
        } else {
            yield link.write_register (REG_PAIRING, { 0x03, (uint8) slot });
        }

        forget (slot);
        changed ();
    }

    public void shut_down () {
        stop_guard ();
        devices.foreach ((slot, device) => device_removed (device));
        devices.remove_all ();
        link.transport.close ();
    }
}
