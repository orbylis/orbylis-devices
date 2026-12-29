/*
 * Copyright 2026 Orbylis Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

namespace InputDevices {
    private static string? state_path = null;
    private static bool testing = false;
    private static bool probing = false;

    private const OptionEntry[] OPTIONS = {
        { "state", 0, 0, OptionArg.FILENAME, ref state_path, "Where settings are kept", "FILE" },
        { "test", 0, 0, OptionArg.NONE, ref testing,
          "For tests: serve on the session bus and let anybody on it change things", null },
        { "probe", 0, 0, OptionArg.NONE, ref probing,
          "Print the devices found and what they offer, changing nothing, then exit", null },
        { null }
    };

    public int main (string[] args) {
        var context = new OptionContext ("- Orbylis Desktop input devices service");
        context.add_main_entries (OPTIONS, null);
        try {
            context.parse (ref args);
        } catch (OptionError e) {
            printerr ("%s\n", e.message);
            return 2;
        }

        if (probing) {
            return probe ();
        }

        var backends = new GenericArray<Backend> ();
        var udev = new GUdev.Client ({ "hidraw" });
        var backend = new Hidpp.Backend ();
        backends.add (backend);
        udev.uevent.connect ((action, device) => {
            if (action == "add" || action == "remove") {
                backend.hardware_changed ();
            }
        });

        return Server.run (backends, state_path ?? "/var/lib/orbylis-devices/settings.ini", testing);
    }

    private int probe () {
        var backend = new Hidpp.Backend () { read_only = true };
        backend.start ();

        var loop = new MainLoop ();
        uint quiet = 0;
        backend.changed.connect (() => {
            if (quiet != 0) {
                Source.remove (quiet);
            }

            quiet = Timeout.add_seconds (6, () => {
                quiet = 0;
                loop.quit ();
                return Source.REMOVE;
            });
        });
        Timeout.add_seconds (60, () => {
            loop.quit ();
            return Source.REMOVE;
        });
        Timeout.add_seconds (15, () => {
            if (quiet == 0) {
                loop.quit ();
            }

            return Source.REMOVE;
        });
        loop.run ();

        foreach (unowned var receiver in backend.receivers) {
            print ("receiver %s\n", receiver.to_variant ().print (false));
        }

        foreach (unowned var device in backend.devices) {
            print ("device %s\n", device.to_variant ().print (false));
        }

        if (backend.receivers.length == 0 && backend.devices.length == 0) {
            print ("Nothing found. The hidraw nodes may not be readable by this user.\n");
            return 1;
        }

        return 0;
    }
}
