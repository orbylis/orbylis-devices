/*
 * Copyright 2026 Orbylis Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* One setting of one device. It follows what the service says and sends what the person chooses; nothing is sent
 * while it is only being updated. */
private class OrbylisDevices.Control : Gtk.Box {
    private string device_id;
    private string capability;
    private bool updating = false;
    private uint pending = 0;

    private Gtk.DropDown? choices = null;
    private Gtk.Switch? toggle = null;
    private Gtk.Scale? scale = null;
    private Gtk.Revealer? scale_revealer = null;
    private Gtk.CheckButton[] checks = {};
    private string[] check_names = {};
    private uint[] numbers = {};
    private string[] words = {};

    /* The name of the number that goes with a choice, and the choice it goes with */
    private const string[] EXTRA = { "scroll-mode", "threshold", "auto", "backlight", "level", "manual" };

    public Control (Device device, string capability) {
        Object (orientation: Gtk.Orientation.VERTICAL, spacing: 6);
        device_id = device.id;
        this.capability = capability;
        var description = device.capability (capability);

        var label = new Granite.HeaderLabel (title (capability)) {
            hexpand = true,
            secondary_text = explanation (capability)
        };
        var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
        row.append (label);
        append (row);

        var now = description.lookup_value ("value", null);
        if (now.is_of_type (VariantType.BOOLEAN)) {
            toggle = new Gtk.Switch () { valign = Gtk.Align.CENTER };
            toggle.notify["active"].connect (() => send ());
            label.mnemonic_widget = toggle;
            row.append (toggle);
        } else if (now.is_of_type (VariantType.STRING_ARRAY)) {
            var available = description.lookup_value ("available", VariantType.STRING_ARRAY).dup_strv ();
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
            foreach (unowned string name in available) {
                var check = new Gtk.CheckButton.with_label (word (name));
                check.toggled.connect (() => send ());
                checks += check;
                check_names += name;
                box.append (check);
            }

            append (box);
        } else if (now.is_of_type (VariantType.UINT32) && !description.contains ("values")) {
            scale = slider (description, "min", "max", "step");
            label.mnemonic_widget = scale;
            append (scale);
        } else {
            string[] labels = {};
            if (now.is_of_type (VariantType.UINT32)) {
                var values = description.lookup_value ("values", new VariantType ("au"));
                for (int i = 0; i < values.n_children (); i++) {
                    numbers += values.get_child_value (i).get_uint32 ();
                    labels += number_label (numbers[i]);
                }
            } else {
                words = description.lookup_value ("modes", VariantType.STRING_ARRAY).dup_strv ();
                foreach (unowned string mode in words) {
                    labels += word (mode);
                }
            }

            choices = new Gtk.DropDown.from_strings (labels) { valign = Gtk.Align.CENTER };
            choices.notify["selected"].connect (() => {
                reveal_extra ();
                send ();
            });
            label.mnemonic_widget = choices;
            row.append (choices);

            for (int i = 0; i < EXTRA.length; i += 3) {
                if (EXTRA[i] == capability && description.contains ("max-" + EXTRA[i + 1])) {
                    scale = slider (description, "min-" + EXTRA[i + 1], "max-" + EXTRA[i + 1], "step");
                    scale_revealer = new Gtk.Revealer () { child = scale };
                    scale.update_property (Gtk.AccessibleProperty.LABEL, title (EXTRA[i + 1]), -1);
                    append (scale_revealer);
                }
            }
        }

        update (device);
    }

    private Gtk.Scale slider (VariantDict description, string min_key, string max_key, string step_key) {
        uint min = 0, max = 0, step = 1;
        description.lookup (min_key, "u", out min);
        description.lookup (max_key, "u", out max);
        description.lookup (step_key, "u", out step);
        var result = new Gtk.Scale.with_range (Gtk.Orientation.HORIZONTAL, min, max, uint.max (step, 1)) {
            digits = 0,
            draw_value = true,
            hexpand = true
        };
        result.value_changed.connect (() => send ());
        return result;
    }

    private void reveal_extra () {
        if (scale_revealer == null || choices.selected >= words.length) {
            return;
        }

        for (int i = 0; i < EXTRA.length; i += 3) {
            if (EXTRA[i] == capability) {
                scale_revealer.reveal_child = words[choices.selected] == EXTRA[i + 2];
            }
        }
    }

    public void update (Device device) {
        var description = device.capability (capability);
        // While a choice is on its way, the old state is not news
        if (description == null || pending != 0) {
            return;
        }

        updating = true;
        var now = description.lookup_value ("value", null);
        if (toggle != null) {
            toggle.active = now.get_boolean ();
        } else if (checks.length > 0) {
            var on = now.dup_strv ();
            for (int i = 0; i < checks.length; i++) {
                checks[i].active = check_names[i] in on;
            }
        } else if (choices != null) {
            for (uint i = 0; i < numbers.length; i++) {
                if (numbers[i] == now.get_uint32 ()) {
                    choices.selected = i;
                }
            }

            for (uint i = 0; i < words.length; i++) {
                if (words[i] == now.get_string ()) {
                    choices.selected = i;
                }
            }

            for (int i = 0; scale != null && i < EXTRA.length; i += 3) {
                if (EXTRA[i] == capability) {
                    uint number = 0;
                    description.lookup (EXTRA[i + 1], "u", out number);
                    scale.set_value (number);
                }
            }

            reveal_extra ();
        } else {
            scale.set_value (now.get_uint32 ());
        }

        updating = false;
    }

    /* A slider moves through many values; only the one it stops on is sent */
    private void send () {
        if (updating) {
            return;
        }

        if (pending != 0) {
            Source.remove (pending);
        }

        pending = Timeout.add (scale != null ? 350 : 1, () => {
            pending = 0;
            apply.begin ();
            return Source.REMOVE;
        });
    }

    private async void apply () {
        var value = new VariantDict ();
        if (toggle != null) {
            value.insert_value ("value", new Variant.boolean (toggle.active));
        } else if (checks.length > 0) {
            string[] on = {};
            for (int i = 0; i < checks.length; i++) {
                if (checks[i].active) {
                    on += check_names[i];
                }
            }

            value.insert_value ("value", new Variant.strv (on));
        } else if (numbers.length > 0) {
            value.insert_value ("value", new Variant.uint32 (numbers[choices.selected]));
        } else if (words.length > 0) {
            value.insert_value ("value", new Variant.string (words[choices.selected]));
            for (int i = 0; scale != null && i < EXTRA.length; i += 3) {
                if (EXTRA[i] == capability) {
                    value.insert_value (EXTRA[i + 1], new Variant.uint32 ((uint) Math.round (scale.get_value ())));
                }
            }
        } else {
            value.insert_value ("value", new Variant.uint32 ((uint) Math.round (scale.get_value ())));
        }

        var client = Client.get_default ();
        try {
            yield client.set_value (device_id, capability, value.end ());
        } catch (Error e) {
            warning ("Changing %s: %s", capability, e.message);
            unowned var device = client.find (device_id);
            if (device != null) {
                update (device);
            }
        }
    }

    private static string title (string capability) {
        switch (capability) {
            case "dpi":
                return _("Sensor Resolution (DPI)");
            case "report-rate":
                return _("Polling Rate");
            case "scroll-mode":
                return _("Scroll Wheel");
            case "threshold":
                return _("Speed at which the wheel spins freely");
            case "backlight":
                return _("Keyboard Backlight");
            case "level":
                return _("Brightness");
            case "fn-lock":
                return _("Standard Function Keys");
            case "disabled-keys":
                return _("Turn Off Keys");
            case "idle-timeout":
                return _("Sleep When Unused");
            case "low-battery-threshold":
                return _("Low Battery Warning (%)");
            default:
                return capability;
        }
    }

    private static string? explanation (string capability) {
        switch (capability) {
            case "scroll-mode":
                return _("Click by click, spinning freely, or changing over by how fast you scroll");
            case "fn-lock":
                return _("F1 to F12 work without holding Fn");
            case "disabled-keys":
                return _("So they are not hit by mistake, for example in games");
            default:
                return null;
        }
    }

    private static string word (string word) {
        switch (word) {
            case "ratchet":
                return _("Click by click");
            case "auto":
                return _("Automatic");
            case "freespin":
                return _("Spin freely");
            case "off":
                return _("Off");
            case "manual":
                return _("Fixed brightness");
            case "caps-lock":
                return _("Caps Lock");
            case "num-lock":
                return _("Num Lock");
            case "scroll-lock":
                return _("Scroll Lock");
            case "insert":
                return _("Insert");
            case "super":
                return _("Super key");
            default:
                return word;
        }
    }

    private string number_label (uint number) {
        if (capability == "report-rate") {
            return _("%u Hz").printf (number);
        }

        if (capability == "idle-timeout") {
            if (number == 0) {
                return _("Never");
            }

            return number < 60 ? ngettext ("%u second", "%u seconds", number).printf (number)
                   : ngettext ("%u minute", "%u minutes", number / 60).printf (number / 60);
        }

        return number.to_string ();
    }
}

/* The settings of every connected device that has any of the given ones, device by device. Hidden when there are
 * none. */
public class OrbylisDevices.SettingsBox : Gtk.Box {
    private string[] kinds;
    private string[] capabilities;
    private string only_device = "";
    private bool headings = true;
    private string shape = "";
    private Gtk.Box list;
    private Control[] controls = {};
    private string[] control_devices = {};
    private ulong handler = 0;
    private Gtk.Button? pairing_button = null;

    private SettingsBox (string[] kinds, string[] capabilities) {
        Object (orientation: Gtk.Orientation.VERTICAL, spacing: 12);
        this.kinds = kinds;
        this.capabilities = capabilities;
        list = new Gtk.Box (Gtk.Orientation.VERTICAL, 12);
        append (list);
    }

    construct {
        visible = false;
    }

    /* For the Mouse page */
    public SettingsBox.mouse () {
        this ({ "mouse", "trackball", "touchpad" }, { "dpi", "report-rate", "scroll-mode" });
        add_pairing_button ();
        watch ();
    }

    /* For the Keyboard page */
    public SettingsBox.keyboard () {
        this ({ "keyboard" }, { "fn-lock", "backlight", "disabled-keys" });
        add_pairing_button ();
        watch ();
    }

    /* The power settings of one device, under its battery */
    public SettingsBox.power (string device_id) {
        this ({}, { "idle-timeout", "low-battery-threshold" });
        only_device = device_id;
        headings = false;
        watch ();
    }

    private void add_pairing_button () {
        pairing_button = new Gtk.Button () { halign = Gtk.Align.START };
        pairing_button.clicked.connect (() => {
            new PairingDialog (get_root () as Gtk.Window).present ();
        });
        append (pairing_button);
    }

    private void watch () {
        var client = Client.get_default ();
        handler = client.changed.connect (refresh);
        refresh ();
    }

    public override void dispose () {
        if (handler != 0) {
            Client.get_default ().disconnect (handler);
            handler = 0;
        }

        base.dispose ();
    }

    private void refresh () {
        var client = Client.get_default ();
        var wanted = new GenericArray<unowned Device> ();
        var now = new StringBuilder ();
        foreach (unowned var device in client.devices) {
            if (!device.online || (only_device != "" ? device.id != only_device : !(device.kind in kinds))) {
                continue;
            }

            bool any = false;
            foreach (unowned string name in capabilities) {
                var description = device.capability (name);
                if (description == null) {
                    continue;
                }

                any = true;
                // Everything but the chosen values decides which widgets there are
                foreach (unowned string key in new string[] { "modes", "values", "available", "min", "max",
                                                              "max-level" }) {
                    var item = description.lookup_value (key, null);
                    now.append (item == null ? "" : item.print (false));
                }

                now.append_printf ("%s %s;", device.id, name);
            }

            if (any) {
                wanted.add (device);
            }
        }

        if (now.str != shape) {
            shape = now.str;
            rebuild (wanted);
        } else {
            for (int i = 0; i < controls.length; i++) {
                unowned var device = client.find (control_devices[i]);
                if (device != null) {
                    controls[i].update (device);
                }
            }
        }

        bool pairing = false;
        if (pairing_button != null && client.receivers.length > 0) {
            pairing = true;
            bool room = false;
            foreach (unowned var receiver in client.receivers) {
                room = room || receiver.has_room;
            }

            pairing_button.label = room ? _("Add Device…") : _("Paired Devices…");
        }

        if (pairing_button != null) {
            pairing_button.visible = pairing;
        }

        visible = wanted.length > 0 || pairing;
    }

    private void rebuild (GenericArray<unowned Device> wanted) {
        Gtk.Widget? child;
        while ((child = list.get_first_child ()) != null) {
            list.remove (child);
        }

        controls = {};
        control_devices = {};
        foreach (unowned var device in wanted) {
            if (headings) {
                var heading = new Gtk.Label (device.name) { xalign = 0 };
                heading.add_css_class (Granite.STYLE_CLASS_H3_LABEL);
                list.append (heading);
            }

            foreach (unowned string name in capabilities) {
                if (device.capability (name) != null) {
                    var control = new Control (device, name);
                    controls += control;
                    control_devices += device.id;
                    list.append (control);
                }
            }
        }
    }
}
