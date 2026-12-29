/*
 * Copyright 2026 Orbylis Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* Pairs a mouse or keyboard to a receiver that is plugged in, and takes paired ones off again */
public class OrbylisDevices.PairingDialog : Granite.Dialog {
    private Gtk.Box content;
    private Gtk.Button action;
    private ulong handler = 0;
    /* The receiver that is being paired to, or "" */
    private string active = "";
    /* What is on screen, or null when it has to be drawn: with no receivers the description is "" */
    private string? shown = null;
    private string removing = "";

    public PairingDialog (Gtk.Window? parent) {
        Object (transient_for: parent, modal: true, title: _("Add Device"), default_width: 460);
    }

    construct {
        content = new Gtk.Box (Gtk.Orientation.VERTICAL, 12) {
            margin_start = 12,
            margin_end = 12,
            margin_bottom = 12
        };
        get_content_area ().append (content);

        action = (Gtk.Button) add_button (_("Close"), Gtk.ResponseType.CLOSE);
        response.connect (() => close ());

        var client = Client.get_default ();
        handler = client.changed.connect (refresh);
        close_request.connect (() => {
            client.disconnect (handler);
            // Pairing is open only while this is
            if (active != "") {
                client.cancel_pairing.begin (active);
                active = "";
            }

            return false;
        });
        refresh ();
    }

    private void refresh () {
        var client = Client.get_default ();
        Receiver? current = null;
        var now = new StringBuilder (active);
        now.append (removing);
        foreach (unowned var receiver in client.receivers) {
            if (receiver.id == active) {
                current = receiver;
            }

            now.append_printf ("|%s %s %s %d", receiver.id, receiver.state, receiver.passkey, receiver.found.length);
            foreach (unowned var device in receiver.paired) {
                now.append_printf (" %u%s%s", device.slot, device.name, device.online.to_string ());
            }
        }

        if (now.str == shown) {
            return;
        }

        shown = now.str;
        Gtk.Widget? child;
        while ((child = content.get_first_child ()) != null) {
            content.remove (child);
        }

        if (current != null && current.state != "idle") {
            show_progress (current);
        } else {
            show_receivers ();
        }
    }

    private void redraw () {
        shown = null;
        refresh ();
    }

    private static Gtk.Label text (string words) {
        return new Gtk.Label (words) { wrap = true, xalign = 0, max_width_chars = 50 };
    }

    private static string icon_for (string kind) {
        return kind == "keyboard" ? "input-keyboard" : "input-mouse";
    }

    private void show_receivers () {
        var client = Client.get_default ();
        if (client.receivers.length == 0) {
            content.append (text (_("Plug in a receiver to add devices to it.")));
            return;
        }

        foreach (unowned var receiver in client.receivers) {
            var header = new Granite.HeaderLabel (receiver.name) {
                secondary_text = _("Only %s devices can pair with this receiver. It holds up to %u.")
                                 .printf (receiver.family, receiver.capacity)
            };
            content.append (header);

            var list = new Gtk.ListBox () { selection_mode = Gtk.SelectionMode.NONE };
            list.add_css_class (Granite.STYLE_CLASS_FRAME);
            list.add_css_class (Granite.STYLE_CLASS_RICH_LIST);
            list.set_placeholder (text (_("No devices are paired")));
            foreach (unowned var device in receiver.paired) {
                list.append (paired_row (receiver, device));
            }

            content.append (list);

            var add = new Gtk.Button.with_label (_("Pair a New Device")) {
                halign = Gtk.Align.END,
                sensitive = receiver.has_room
            };
            add.add_css_class (Granite.CssClass.SUGGESTED);
            var id = receiver.id;
            add.clicked.connect (() => {
                active = id;
                removing = "";
                client.start_pairing.begin (id, (obj, result) => {
                    try {
                        client.start_pairing.end (result);
                    } catch (Error e) {
                        failed (e);
                    }
                });
            });
            content.append (add);
        }
    }

    private void failed (Error error) {
        warning ("%s", error.message);
        active = "";
        redraw ();
        content.append (text (_("That did not work: %s").printf (error.message)));
    }

    /* Whether taking this one off would leave no other wireless device of its kind here */
    private static bool is_only (PairedDevice device) {
        int same = 0;
        foreach (unowned var receiver in Client.get_default ().receivers) {
            foreach (unowned var other in receiver.paired) {
                same += other.kind == device.kind ? 1 : 0;
            }
        }

        return same == 1 && (device.kind == "keyboard" || device.kind == "mouse");
    }

    private Gtk.ListBoxRow paired_row (Receiver receiver, PairedDevice device) {
        var key = "%s/%u".printf (receiver.id, device.slot);
        var receiver_id = receiver.id;
        var slot = device.slot;

        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
        var line = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
        line.append (new Gtk.Image.from_icon_name (icon_for (device.kind)) { icon_size = Gtk.IconSize.LARGE });
        var name = new Gtk.Label (device.name) { hexpand = true, xalign = 0 };
        line.append (name);
        box.append (line);

        if (removing != key) {
            var remove = new Gtk.Button.with_label (_("Remove…")) { valign = Gtk.Align.CENTER };
            remove.clicked.connect (() => {
                removing = key;
                redraw ();
            });
            line.append (remove);
        } else {
            var warning_text = _("This device will stop working until it is paired again.");
            if (is_only (device)) {
                warning_text = device.kind == "keyboard"
                    ? _("This is the only wireless keyboard here. Make sure you have another way to type.")
                    : _("This is the only wireless mouse here. Make sure you have another way to point.");
            }

            box.append (text (warning_text));
            var buttons = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) { halign = Gtk.Align.END };
            var keep = new Gtk.Button.with_label (_("Keep"));
            keep.clicked.connect (() => {
                removing = "";
                redraw ();
            });
            var confirm = new Gtk.Button.with_label (_("Remove"));
            confirm.add_css_class (Granite.CssClass.DESTRUCTIVE);
            confirm.clicked.connect (() => {
                removing = "";
                var client = Client.get_default ();
                client.remove_device.begin (receiver_id, slot, (obj, result) => {
                    try {
                        client.remove_device.end (result);
                    } catch (Error e) {
                        failed (e);
                    }
                });
            });
            buttons.append (keep);
            buttons.append (confirm);
            box.append (buttons);
        }

        return new Gtk.ListBoxRow () { child = box, activatable = false };
    }

    private void show_progress (Receiver receiver) {
        var client = Client.get_default ();
        var id = receiver.id;

        switch (receiver.state) {
            case "searching": {
                content.append (new Gtk.Spinner () { spinning = true, halign = Gtk.Align.CENTER });
                if (receiver.found.length == 0) {
                    content.append (text (_("Turn on the new device, or press its pairing button. It has to be a %s device.")
                                          .printf (receiver.family)));
                } else {
                    content.append (text (_("Choose the device to add:")));
                    var list = new Gtk.ListBox () { selection_mode = Gtk.SelectionMode.NONE };
                    list.add_css_class (Granite.STYLE_CLASS_FRAME);
                    list.add_css_class (Granite.STYLE_CLASS_RICH_LIST);
                    foreach (unowned var device in receiver.found) {
                        var line = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
                        line.append (new Gtk.Image.from_icon_name (icon_for (device.kind)));
                        line.append (new Gtk.Label (device.name) { hexpand = true, xalign = 0 });
                        var pair = new Gtk.Button.with_label (_("Pair"));
                        var found = device.id;
                        pair.clicked.connect (() => {
                            client.pair_device.begin (id, found, (obj, result) => {
                                try {
                                    client.pair_device.end (result);
                                } catch (Error e) {
                                    failed (e);
                                }
                            });
                        });
                        line.append (pair);
                        list.append (new Gtk.ListBoxRow () { child = line, activatable = false });
                    }

                    content.append (list);
                }

                break;
            }
            case "confirm": {
                if (receiver.passkey == "") {
                    content.append (new Gtk.Spinner () { spinning = true, halign = Gtk.Align.CENTER });
                    content.append (text (_("Connecting…")));
                } else if (receiver.method == "type") {
                    content.append (text (_("On the new keyboard, type this and then press Enter:")));
                    var passkey = new Gtk.Label (receiver.passkey) { halign = Gtk.Align.CENTER, selectable = false };
                    passkey.add_css_class (Granite.STYLE_CLASS_H1_LABEL);
                    content.append (passkey);
                } else {
                    content.append (text (_("On the new mouse, click these buttons in order:")));
                    string[] steps = {};
                    foreach (unowned string click in receiver.clicks) {
                        steps += click == "left" ? _("Left") : click == "right" ? _("Right")
                                 : _("then both together");
                    }

                    var sequence = text (string.joinv (", ", steps));
                    sequence.add_css_class (Granite.STYLE_CLASS_H3_LABEL);
                    content.append (sequence);
                }

                break;
            }
            case "done":
                content.append (text (_("The device was added.")));
                break;
            default: {
                content.append (text (receiver.error == "timeout" ? _("No device answered in time.")
                    : receiver.error == "unsupported" ? _("That device cannot pair with this receiver.")
                    : receiver.error == "full" ? _("This receiver has no free place.")
                    : _("Pairing did not work. Try again.")));
                break;
            }
        }

        var back = new Gtk.Button.with_label (
            receiver.state == "searching" || receiver.state == "confirm" ? _("Stop") : _("Back")
        ) { halign = Gtk.Align.END };
        back.clicked.connect (() => {
            active = "";
            client.cancel_pairing.begin (id, (obj, result) => {
                try {
                    client.cancel_pairing.end (result);
                } catch (Error e) {
                    warning ("%s", e.message);
                }
            });
            redraw ();
        });
        content.append (back);
    }
}
