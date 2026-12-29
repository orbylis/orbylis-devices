/*
 * Copyright 2026 Orbylis Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* Mice and keyboards speaking HID++ 2.0 over hidraw: behind a receiver, over Bluetooth or on a cable */
public class InputDevices.Hidpp.Backend : InputDevices.Backend {
    private const uint16 VENDOR = 0x046d;
    private const uint BUS_USB = 0x03;
    private const uint BUS_BLUETOOTH = 0x05;
    private const uint BATTERY_SECONDS = 300;

    public bool read_only = false;
    public string sysfs = "/sys";

    /* A hidraw node we have open */
    private class Node {
        public Link link;
        public Receiver? receiver;
        public Device? direct;
        public string path;
    }

    private HashTable<string, Node> nodes = new HashTable<string, Node> (str_hash, str_equal);
    private uint scan_source = 0;
    private bool scanning;

    public Backend (bool scanning = true) {
        this.scanning = scanning;
    }

    public override void start () {
        scan ();
        Timeout.add_seconds (BATTERY_SECONDS, () => {
            read_batteries.begin ();
            return Source.CONTINUE;
        });
    }

    public override void hardware_changed () {
        // A receiver brings several nodes; wait until they are all there and udev has set their permissions
        if (scan_source != 0) {
            Source.remove (scan_source);
        }

        scan_source = Timeout.add (500, () => {
            scan_source = 0;
            scan ();
            return Source.REMOVE;
        });
    }

    public override void prepare_for_sleep (bool sleeping) {
        if (sleeping) {
            return;
        }

        // Devices take a moment to find their receiver again
        Timeout.add_seconds (3, () => {
            scan ();
            reload.begin ();
            return Source.REMOVE;
        });
    }

    private async void reload () {
        foreach (var node in nodes.get_values ()) {
            if (node.receiver != null) {
                yield node.receiver.refresh ();
            } else if (node.direct != null) {
                yield load_direct (node);
            }
        }
    }

    private async void read_batteries () {
        foreach (var device in devices_snapshot ()) {
            var hidpp = (Device) device;
            if (hidpp.online) {
                yield hidpp.load_battery ();
            }
        }

        changed ();
    }

    private InputDevices.Device[] devices_snapshot () {
        InputDevices.Device[] list = {};
        foreach (unowned var device in devices) {
            list += device;
        }

        return list;
    }

    private static string read_file (string path) {
        string contents = "";
        try {
            FileUtils.get_contents (path, out contents);
        } catch (FileError e) {
            // Not there
        }

        return contents;
    }

    private static string property (string uevent, string key) {
        foreach (unowned string line in uevent.split ("\n")) {
            if (line.has_prefix (key + "=")) {
                return line.substring (key.length + 1);
            }
        }

        return "";
    }

    /* The descriptor names the long report on one of the vendor's own usage pages */
    public static bool speaks_hidpp (uint8[] descriptor) {
        bool page = false, report = false;
        for (int i = 0; i + 1 < descriptor.length; i++) {
            if (i + 2 < descriptor.length && descriptor[i] == 0x06 && descriptor[i + 2] == 0xff
                && (descriptor[i + 1] == 0x00 || descriptor[i + 1] == 0x43)) {
                page = true;
            }

            if (descriptor[i] == 0x85 && descriptor[i + 1] == 0x11) {
                report = true;
            }
        }

        return page && report;
    }

    private static string[] power_supplies (string device) {
        string[] names = {};
        try {
            var dir = Dir.open (device + "/power_supply");
            unowned string? name;
            while ((name = dir.read_name ()) != null) {
                names += name;
            }
        } catch (FileError e) {
            // None
        }

        return names;
    }

    private void scan () {
        if (!scanning) {
            return;
        }

        var present = new GenericSet<string> (str_hash, str_equal);
        Dir dir;
        try {
            dir = Dir.open (sysfs + "/class/hidraw");
        } catch (FileError e) {
            warning ("%s", e.message);
            return;
        }

        unowned string? name;
        while ((name = dir.read_name ()) != null) {
            var device = Posix.realpath (sysfs + "/class/hidraw/" + name + "/device");
            if (device == null) {
                continue;
            }

            var uevent = read_file (device + "/uevent");
            var id = property (uevent, "HID_ID").split (":");
            if (id.length != 3 || (uint16) uint64.parse (id[1], 16) != VENDOR) {
                continue;
            }

            // Behind a receiver whose driver gives each device a node of its own: reached through the receiver
            if (property (read_file (Path.get_dirname (device) + "/uevent"), "HID_ID") != "") {
                continue;
            }

            uint8[] descriptor;
            try {
                FileUtils.get_data (device + "/report_descriptor", out descriptor);
            } catch (FileError e) {
                continue;
            }

            if (!speaks_hidpp (descriptor)) {
                continue;
            }

            var key = Path.get_basename (device);
            present.add (key);
            if (key in nodes) {
                continue;
            }

            var bus_type = (uint) uint64.parse (id[0], 16);
            var product = (uint16) uint64.parse (id[2], 16);
            try {
                var transport = new HidrawTransport ("/dev/" + name);
                transport.long_only = bus_type == BUS_BLUETOOTH;
                string[] system_ids = power_supplies (device);
                var address = property (uevent, "HID_UNIQ");
                if (bus_type == BUS_BLUETOOTH && address != "") {
                    system_ids += address;
                }

                var node = add_node (key, transport, bus_type == BUS_USB ? product : 0, system_ids,
                                     property (uevent, "HID_NAME"));
                node.path = device;
                if (node.receiver != null) {
                    node.receiver.changed.connect (() => add_child_ids (node));
                }
            } catch (Error e) {
                warning ("%s", e.message);
            }
        }

        foreach (var key in nodes.get_keys ()) {
            if (!(key in present)) {
                remove_node (key);
            }
        }
    }

    /* The batteries the kernel reports for devices behind a receiver it drives itself */
    private void add_child_ids (Node node) {
        try {
            var dir = Dir.open (node.path);
            unowned string? name;
            while ((name = dir.read_name ()) != null) {
                var child = node.path + "/" + name;
                var supplies = power_supplies (child);
                if (supplies.length == 0) {
                    continue;
                }

                // The kernel's unique name ends with the device's serial number
                var serial = property (read_file (child + "/uevent"), "HID_UNIQ").replace ("-", "").down ();
                foreach (var device in node.receiver.live_devices ()) {
                    if (serial.has_suffix (device.id.replace ("hidpp-", ""))) {
                        device.system_ids = supplies;
                    }
                }
            }
        } catch (FileError e) {
            // Nothing below it that can be read
        }
    }

    private Node add_node (string key, Transport transport, uint16 product, string[] system_ids, string node_name) {
        var node = new Node () { link = new Link (transport), path = "" };
        nodes[key] = node;
        if (product == Receiver.BOLT || product in Receiver.UNIFYING) {
            var receiver = new Receiver (node.link, product, key);
            receiver.read_only = read_only;
            node.receiver = receiver;
            receivers.add (receiver);
            receiver.changed.connect (() => changed ());
            receiver.device_online.connect (add_device);
            receiver.device_removed.connect ((device) => {
                devices.remove (device);
                changed ();
            });
            receiver.refresh.begin ();
        } else {
            var device = new Device (node.link, Link.DIRECT);
            device.id = "hidpp-" + key;
            device.name = node_name;
            device.system_ids = system_ids;
            node.direct = device;
            node.link.notification.connect ((number, sub_id, address, data) => {
                if (sub_id >= 0x40 || !device.loaded) {
                    return;
                }

                if (device.asks_for_setup (sub_id, address, data)) {
                    load_direct.begin (node);
                } else if (device.handle_event (sub_id, address, data)) {
                    changed ();
                }
            });
            load_direct.begin (node);
        }

        transport.closed.connect (() => {
            remove_node (key);
            hardware_changed ();
        });
        return node;
    }

    /* For the tests: a device or receiver reached through @transport. @product is 0 for anything but a receiver. */
    public void add_transport (string key, Transport transport, uint16 product, string[] system_ids = {}) {
        add_node (key, transport, product, system_ids, "Device");
    }

    public void remove_node (string key) {
        var node = nodes[key];
        if (node == null) {
            return;
        }

        nodes.remove (key);
        if (node.receiver != null) {
            node.receiver.shut_down ();
            receivers.remove (node.receiver);
        } else {
            devices.remove (node.direct);
            node.link.transport.close ();
        }

        changed ();
    }

    private async void load_direct (Node node) {
        try {
            // Receivers of other kinds answer as HID++ 1.0 and are left alone
            if (yield node.direct.load ()) {
                if (node.direct.kind != "other") {
                    add_device (node.direct);
                }
            }
        } catch (Error e) {
            debug ("%s: %s", node.direct.name, e.message);
        }
    }

    private void add_device (Device device) {
        if (!devices.find (device)) {
            devices.add (device);
        }

        changed ();
        ready (device);
    }
}
