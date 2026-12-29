/*
 * Copyright 2026 Orbylis Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* Pretend hardware with every capability, for the service tests and for trying the user interface without any */
public class Fake.Device : InputDevices.Device {
    public int applied = 0;

    public Device (string id, string name, string kind) {
        this.id = id;
        this.name = name;
        this.kind = kind;
    }

    public void add (string capability, string description) {
        try {
            capabilities[capability] = Variant.parse (VariantType.VARDICT, description);
        } catch (VariantParseError e) {
            error ("%s: %s", capability, e.message);
        }
    }

    protected override async void apply (string capability, VariantDict value) throws Error {
        applied++;
        capabilities[capability] = value.end ();
    }
}

public class Fake.Receiver : InputDevices.Receiver {
    public signal void changed ();
    /* Pairing moves on by itself, as if somebody were doing it */
    public bool automatic = false;

    public Receiver () {
        id = "fake-receiver";
        name = "Bolt receiver";
        family = "Bolt";
        capacity = 6;
        paired.add (new InputDevices.PairedDevice () {
            slot = 1, name = "Office Mouse", kind = "mouse", online = true, device_id = "mouse"
        });
        paired.add (new InputDevices.PairedDevice () {
            slot = 2, name = "Office Keyboard", kind = "keyboard", online = false, device_id = "keyboard"
        });
    }

    public void offer () {
        pairing.found.add (new InputDevices.FoundDevice () { id = "new", name = "New Keyboard", kind = "keyboard" });
        changed ();
    }

    public override async void start_pairing () throws Error {
        pairing = new InputDevices.Pairing () { state = "searching" };
        changed ();
        if (automatic) {
            Timeout.add (1500, () => {
                offer ();
                return Source.REMOVE;
            });
        }
    }

    public override async void pair (string found_id) throws Error {
        pairing.state = "confirm";
        pairing.passkey = "123456";
        pairing.method = "type";
        changed ();
    }

    public override async void cancel_pairing () throws Error {
        pairing = new InputDevices.Pairing ();
        changed ();
    }

    public override async void remove (uint slot) throws Error {
        for (int i = 0; i < paired.length; i++) {
            if (paired[i].slot == slot) {
                paired.remove_index (i);
                changed ();
                return;
            }
        }

        throw new DBusError.INVALID_ARGS ("Nothing is paired there");
    }
}

public class Fake.Backend : InputDevices.Backend {
    public Device mouse;
    public Device keyboard;
    public Receiver receiver;

    public override void start () {
        mouse = new Device ("mouse", "Office Mouse", "mouse") { receiver_id = "fake-receiver" };
        mouse.battery = new InputDevices.Battery () { percentage = 18, state = "discharging" };
        mouse.add ("dpi", "{'value': <uint32 1600>, 'min': <uint32 400>, 'max': <uint32 3200>, 'step': <uint32 100>}");
        mouse.add ("report-rate", "{'value': <uint32 500>, 'values': <[uint32 125, 500, 1000]>}");
        mouse.add ("scroll-mode", "{'value': <'auto'>, 'modes': <['ratchet', 'auto', 'freespin']>, " +
                   "'threshold': <uint32 12>, 'min-threshold': <uint32 1>, 'max-threshold': <uint32 50>}");
        mouse.add ("idle-timeout", "{'value': <uint32 300>, 'values': <[uint32 0, 60, 300, 900]>}");
        mouse.add ("low-battery-threshold", "{'value': <uint32 20>, 'min': <uint32 5>, 'max': <uint32 50>}");

        keyboard = new Device ("keyboard", "Office Keyboard", "keyboard") { receiver_id = "fake-receiver" };
        keyboard.battery = new InputDevices.Battery () { percentage = 80, state = "charging" };
        keyboard.add ("fn-lock", "{'value': <false>}");
        keyboard.add ("backlight", "{'value': <'manual'>, 'modes': <['off', 'auto', 'manual']>, 'level': <uint32 3>, " +
                      "'min-level': <uint32 0>, 'max-level': <uint32 7>}");
        keyboard.add ("disabled-keys", "{'value': <['insert']>, " +
                      "'available': <['caps-lock', 'num-lock', 'scroll-lock', 'insert', 'super']>}");

        receiver = new Receiver ();
        receiver.changed.connect (() => changed ());
        devices.add (mouse);
        devices.add (keyboard);
        receivers.add (receiver);
        ready (mouse);
        ready (keyboard);
        changed ();
    }
}
