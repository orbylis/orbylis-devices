/*
 * Copyright 2026 Orbylis Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* The library's widgets in a window of their own, to look at them without Settings. Not installed. */
public class Preview : Gtk.Application {
    public Preview () {
        Object (application_id: "org.orbylis.DevicesPreview", flags: ApplicationFlags.NON_UNIQUE);
    }

    protected override void activate () {
        Granite.init ();
        var page = Environment.get_variable ("PREVIEW") ?? "mouse";
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 18) {
            margin_top = 18, margin_bottom = 18, margin_start = 18, margin_end = 18
        };
        var window = new Gtk.ApplicationWindow (this) {
            child = new Gtk.ScrolledWindow () { child = box },
            default_width = 620,
            default_height = 720
        };

        var client = OrbylisDevices.Client.get_default ();
        if (page == "keyboard") {
            box.append (new OrbylisDevices.SettingsBox.keyboard ());
        } else if (page == "power") {
            client.changed.connect (() => {
                if (box.get_first_child () != null) {
                    return;
                }

                foreach (unowned var device in client.battery_devices ()) {
                    box.append (new Gtk.Label ("%s: %s".printf (device.name, device.battery_description ())) {
                        xalign = 0
                    });
                    box.append (new OrbylisDevices.SettingsBox.power (device.id));
                }
            });
        } else {
            box.append (new OrbylisDevices.SettingsBox.mouse ());
        }

        window.present ();
        if (page == "pairing") {
            Timeout.add (800, () => {
                new OrbylisDevices.PairingDialog (window).present ();
                return Source.REMOVE;
            });
        }
    }

    public static int main (string[] args) {
        return new Preview ().run (args);
    }
}
