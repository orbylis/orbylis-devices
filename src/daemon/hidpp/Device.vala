/*
 * Copyright 2026 Orbylis Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* A mouse or keyboard speaking HID++ 2.0, behind a receiver or connected by itself. Feature numbers and layouts
 * follow Solaar's account of the protocol. */
public class InputDevices.Hidpp.Device : InputDevices.Device {
    private const uint16 DEVICE_FW_VERSION = 0x0003;
    private const uint16 DEVICE_NAME = 0x0005;
    private const uint16 BATTERY_STATUS = 0x1000;
    private const uint16 BATTERY_VOLTAGE = 0x1001;
    private const uint16 UNIFIED_BATTERY = 0x1004;
    private const uint16 WIRELESS_STATUS = 0x1d4b;
    private const uint16 BACKLIGHT2 = 0x1982;
    private const uint16 SMART_SHIFT = 0x2110;
    private const uint16 SMART_SHIFT_ENHANCED = 0x2111;
    private const uint16 ADJUSTABLE_DPI = 0x2201;
    private const uint16 FN_INVERSION = 0x40a0;
    private const uint16 NEW_FN_INVERSION = 0x40a2;
    private const uint16 K375S_FN_INVERSION = 0x40a3;
    private const uint16 DISABLE_KEYS = 0x4521;
    private const uint16 REPORT_RATE = 0x8060;
    private const uint16 EXTENDED_REPORT_RATE = 0x8061;

    private const string[] DISABLE_KEY_NAMES = { "caps-lock", "num-lock", "scroll-lock", "insert", "super" };
    private const uint[] EXTENDED_RATES = { 125, 250, 500, 1000, 2000, 4000, 8000 };
    /* SmartShift: the wheel speed that lets go of the ratchet; this one never does */
    private const uint8 NEVER = 0xff;

    public Link link { get; private set; }
    public uint8 number { get; private set; }
    /* Set once the device has told us about itself */
    public bool loaded { get; private set; default = false; }

    private HashTable<uint, uint> features = new HashTable<uint, uint> (direct_hash, direct_equal);
    private uint16 fn_feature = 0;

    public Device (Link link, uint8 number) {
        this.link = link;
        this.number = number;
    }

    private async uint8[] call (uint16 feature, uint8 function, uint8[] parameters = {}) throws Error {
        uint8 index = (uint8) features[feature];
        return yield link.request (number, index, (function << 4) | Link.SOFTWARE_ID, parameters);
    }

    /* The index the device gave a feature, or 0 */
    private async uint8 lookup (uint16 feature) throws Error {
        var reply = yield link.request (number, 0, Link.SOFTWARE_ID,
                                        { (uint8) (feature >> 8), (uint8) feature, 0 });
        return reply[0];
    }

    /* False for a device that does not speak HID++ 2.0 */
    public async bool load () throws Error {
        try {
            var version = yield link.request (number, 0, (1 << 4) | Link.SOFTWARE_ID, { 0, 0, 0x5a });
            if (version[0] < 2) {
                return false;
            }
        } catch (ReplyError.V1 e) {
            return false;
        }

        uint16[] wanted = {
            DEVICE_FW_VERSION, DEVICE_NAME, BATTERY_STATUS, BATTERY_VOLTAGE, UNIFIED_BATTERY, WIRELESS_STATUS,
            BACKLIGHT2, SMART_SHIFT, SMART_SHIFT_ENHANCED, ADJUSTABLE_DPI, FN_INVERSION, NEW_FN_INVERSION,
            K375S_FN_INVERSION, DISABLE_KEYS, REPORT_RATE, EXTENDED_REPORT_RATE
        };
        features.remove_all ();
        foreach (var feature in wanted) {
            var index = yield lookup (feature);
            if (index != 0) {
                features[feature] = index;
            }
        }

        if (features.contains (DEVICE_NAME)) {
            yield load_name ();
        }

        if (features.contains (DEVICE_FW_VERSION)) {
            var info = yield call (DEVICE_FW_VERSION, 0);
            uint32 unit = (uint32) info[1] << 24 | (uint32) info[2] << 16 | (uint32) info[3] << 8 | info[4];
            if (unit != 0 && unit != 0xffffffff) {
                id = "hidpp-%08x".printf (unit);
            }
        }

        yield load_battery ();
        capabilities.remove_all ();
        // A feature that misbehaves costs its setting, not the device
        yield load_dpi ();
        yield load_report_rate ();
        yield load_wheel ();
        yield load_backlight ();
        yield load_fn_lock ();
        yield load_disabled_keys ();
        loaded = true;
        return true;
    }

    private async void load_name () throws Error {
        var length = (yield call (DEVICE_NAME, 0))[0];
        var text = new StringBuilder ();
        while (text.len < length) {
            var part = yield call (DEVICE_NAME, 1, { (uint8) text.len });
            var before = text.len;
            for (int i = 0; i < part.length && text.len < length && part[i] != 0; i++) {
                text.append_c ((char) part[i]);
            }

            if (text.len == before) {
                break;
            }
        }

        if (text.len > 0) {
            name = text.str.make_valid ();
        }

        switch ((yield call (DEVICE_NAME, 2))[0]) {
            case 0:
            case 2:
                kind = "keyboard";
                break;
            case 3:
                kind = "mouse";
                break;
            case 4:
                kind = "touchpad";
                break;
            case 5:
                kind = "trackball";
                break;
            default:
                kind = "other";
                break;
        }
    }

    public async void load_battery () {
        try {
            if (features.contains (UNIFIED_BATTERY)) {
                set_unified_battery (yield call (UNIFIED_BATTERY, 1));
            } else if (features.contains (BATTERY_STATUS)) {
                set_battery_status (yield call (BATTERY_STATUS, 0));
            } else if (features.contains (BATTERY_VOLTAGE)) {
                set_battery_voltage (yield call (BATTERY_VOLTAGE, 0));
            }
        } catch (Error e) {
            debug ("Battery of %s: %s", name, e.message);
        }
    }

    private void set_unified_battery (uint8[] data) {
        var found = new Battery ();
        if (data[0] > 0 && data[0] <= 100) {
            found.percentage = data[0];
        } else {
            found.coarse = true;
            // Flags: critical, low, good, full
            found.percentage = (data[1] & 8) != 0 ? 90 : (data[1] & 4) != 0 ? 50 : (data[1] & 2) != 0 ? 20
                             : (data[1] & 1) != 0 ? 5 : -1;
        }

        found.state = data[2] == 0 ? "discharging" : data[2] == 1 || data[2] == 2 ? "charging"
                    : data[2] == 3 ? "full" : "unknown";
        battery = found;
    }

    private static string status_name (uint8 status) {
        switch (status) {
            case 0:
                return "discharging";
            case 1:
            case 2:
            case 4:
                return "charging";
            case 3:
                return "full";
            default:
                return "unknown";
        }
    }

    private void set_battery_status (uint8[] data) {
        var found = new Battery ();
        found.percentage = data[0] > 0 && data[0] <= 100 ? data[0] : -1;
        found.state = status_name (data[2]);
        found.coarse = true;
        battery = found;
    }

    private void set_battery_voltage (uint8[] data) {
        uint millivolts = data[0] << 8 | data[1];
        // A lithium cell's voltage says roughly how full it is
        const uint[] VOLTS = { 4180, 4060, 3980, 3920, 3870, 3820, 3790, 3770, 3740, 3680, 3500 };
        var found = new Battery ();
        found.coarse = true;
        found.percentage = 0;
        for (int i = 0; i < VOLTS.length; i++) {
            if (millivolts >= VOLTS[i]) {
                found.percentage = 100 - i * 10;
                break;
            }
        }

        bool plugged = (data[2] & 0x80) != 0;
        found.state = !plugged ? "discharging" : (data[2] & 0x07) == 1 ? "full" : "charging";
        battery = found;
    }

    private void describe (string capability, VariantDict description) {
        capabilities[capability] = description.end ();
    }

    private async void load_dpi () {
        if (!features.contains (ADJUSTABLE_DPI)) {
            return;
        }

        try {
            var list = yield call (ADJUSTABLE_DPI, 1, { 0 });
            var now = yield call (ADJUSTABLE_DPI, 2, { 0 });
            uint current = now[1] << 8 | now[2];
            if (current == 0) {
                current = now[3] << 8 | now[4];
            }

            var values = new Array<uint> ();
            uint step = 0;
            for (int i = 1; i + 1 < list.length; i += 2) {
                uint entry = list[i] << 8 | list[i + 1];
                if (entry == 0) {
                    break;
                }

                if ((entry & 0xe000) == 0xe000) {
                    step = entry & 0x1fff;
                } else if (step > 0 && values.length > 0) {
                    // A range from the value before to this one
                    for (uint dpi = values.index (values.length - 1) + step; dpi <= entry; dpi += step) {
                        values.append_val (dpi);
                    }

                    step = 0;
                } else {
                    values.append_val (entry);
                }
            }

            if (values.length < 2) {
                return;
            }

            var description = new VariantDict ();
            description.insert ("value", "u", current);
            uint first = values.index (0), last = values.index (values.length - 1);
            uint spacing = values.index (1) - first;
            bool even = true;
            for (uint i = 1; i < values.length; i++) {
                even = even && values.index (i) - values.index (i - 1) == spacing;
            }

            if (even && values.length > 8) {
                description.insert ("min", "u", first);
                description.insert ("max", "u", last);
                description.insert ("step", "u", spacing);
            } else {
                var choices = new VariantBuilder (new VariantType ("au"));
                for (uint i = 0; i < values.length; i++) {
                    choices.add ("u", values.index (i));
                }

                description.insert_value ("values", choices.end ());
            }

            describe ("dpi", description);
        } catch (Error e) {
            debug ("DPI of %s: %s", name, e.message);
        }
    }

    private async void load_report_rate () {
        try {
            var choices = new VariantBuilder (new VariantType ("au"));
            uint current = 0, count = 0;
            if (features.contains (EXTENDED_REPORT_RATE)) {
                var list = yield call (EXTENDED_REPORT_RATE, 1);
                uint mask = list[0] << 8 | list[1];
                for (int i = 0; i < EXTENDED_RATES.length; i++) {
                    if ((mask & (1 << i)) != 0) {
                        choices.add ("u", EXTENDED_RATES[i]);
                        count++;
                    }
                }

                var index = (yield call (EXTENDED_REPORT_RATE, 2))[0];
                current = index < EXTENDED_RATES.length ? EXTENDED_RATES[index] : 0;
            } else if (features.contains (REPORT_RATE)) {
                uint mask = (yield call (REPORT_RATE, 0))[0];
                // Bit n stands for one report every n + 1 milliseconds
                for (int i = 7; i >= 0; i--) {
                    if ((mask & (1 << i)) != 0) {
                        choices.add ("u", 1000 / (i + 1));
                        count++;
                    }
                }

                var interval = (yield call (REPORT_RATE, 1))[0];
                current = interval > 0 ? 1000 / interval : 0;
            }

            if (count > 1) {
                var description = new VariantDict ();
                description.insert ("value", "u", current);
                description.insert_value ("values", choices.end ());
                describe ("report-rate", description);
            }
        } catch (Error e) {
            debug ("Report rate of %s: %s", name, e.message);
        }
    }

    private async uint8[] read_wheel () throws Error {
        if (features.contains (SMART_SHIFT_ENHANCED)) {
            return yield call (SMART_SHIFT_ENHANCED, 1);
        }

        return yield call (SMART_SHIFT, 0);
    }

    private async void load_wheel () {
        if (!features.contains (SMART_SHIFT) && !features.contains (SMART_SHIFT_ENHANCED)) {
            return;
        }

        try {
            var data = yield read_wheel ();
            var mode = data[0] == 1 ? "freespin" : data[1] == NEVER ? "ratchet" : "auto";
            var description = new VariantDict ();
            description.insert ("value", "s", mode);
            description.insert_value ("modes", new Variant.strv ({ "ratchet", "auto", "freespin" }));
            description.insert ("min-threshold", "u", 1);
            description.insert ("max-threshold", "u", 50);
            description.insert ("threshold", "u", (uint) (data[1] >= 1 && data[1] <= 50 ? data[1] : 10));
            describe ("scroll-mode", description);
        } catch (Error e) {
            debug ("Scroll wheel of %s: %s", name, e.message);
        }
    }

    private async void load_backlight () {
        if (!features.contains (BACKLIGHT2)) {
            return;
        }

        try {
            var config = yield call (BACKLIGHT2, 0);
            uint levels = (yield call (BACKLIGHT2, 2))[0];
            if (levels < 2) {
                return;
            }

            uint mode = (config[1] >> 3) & 0x03;
            var description = new VariantDict ();
            description.insert ("value", "s", config[0] == 0 ? "off" : mode >= 2 ? "manual" : "auto");
            var modes = (config[2] & 0x08) != 0 ? new string[] { "off", "auto" } : new string[] { "off" };
            // Levels of one's own are only there where permanent manual mode is
            if ((config[2] & 0x20) != 0) {
                modes += "manual";
            }

            description.insert_value ("modes", new Variant.strv (modes));
            description.insert ("min-level", "u", 0);
            description.insert ("max-level", "u", levels - 1);
            description.insert ("level", "u", uint.min (config[5], levels - 1));
            describe ("backlight", description);
        } catch (Error e) {
            debug ("Backlight of %s: %s", name, e.message);
        }
    }

    /* True when F1 to F12 act as such without holding Fn */
    private async bool read_fn_lock () throws Error {
        if (fn_feature == K375S_FN_INVERSION) {
            // The answer starts with the number of the host it is for
            return ((yield call (fn_feature, 0, { 0xff }))[1] & 1) == 0;
        }

        return ((yield call (fn_feature, 0))[0] & 1) == 0;
    }

    private async void load_fn_lock () {
        fn_feature = 0;
        foreach (var feature in new uint16[] { K375S_FN_INVERSION, NEW_FN_INVERSION, FN_INVERSION }) {
            if (features.contains (feature)) {
                fn_feature = feature;
                break;
            }
        }

        if (fn_feature == 0) {
            return;
        }

        try {
            var description = new VariantDict ();
            description.insert ("value", "b", yield read_fn_lock ());
            describe ("fn-lock", description);
        } catch (Error e) {
            debug ("Fn lock of %s: %s", name, e.message);
        }
    }

    private async void load_disabled_keys () {
        if (!features.contains (DISABLE_KEYS)) {
            return;
        }

        try {
            uint8 can = (yield call (DISABLE_KEYS, 0))[0];
            uint8 disabled = (yield call (DISABLE_KEYS, 1))[0];
            string[] available = {};
            string[] value = {};
            for (int i = 0; i < DISABLE_KEY_NAMES.length; i++) {
                if ((can & (1 << i)) != 0) {
                    available += DISABLE_KEY_NAMES[i];
                    if ((disabled & (1 << i)) != 0) {
                        value += DISABLE_KEY_NAMES[i];
                    }
                }
            }

            if (available.length > 0) {
                var description = new VariantDict ();
                description.insert_value ("value", new Variant.strv (value));
                description.insert_value ("available", new Variant.strv (available));
                describe ("disabled-keys", description);
            }
        } catch (Error e) {
            debug ("Disabled keys of %s: %s", name, e.message);
        }
    }

    protected override async void apply (string capability, VariantDict value) throws Error {
        switch (capability) {
            case "dpi": {
                uint32 dpi = 0;
                value.lookup ("value", "u", out dpi);
                yield call (ADJUSTABLE_DPI, 3, { 0, (uint8) (dpi >> 8), (uint8) dpi });
                yield load_dpi ();
                break;
            }
            case "report-rate": {
                uint32 hz = 0;
                value.lookup ("value", "u", out hz);
                if (features.contains (EXTENDED_REPORT_RATE)) {
                    for (uint8 i = 0; i < EXTENDED_RATES.length; i++) {
                        if (EXTENDED_RATES[i] == hz) {
                            yield call (EXTENDED_REPORT_RATE, 3, { i });
                        }
                    }
                } else {
                    yield call (REPORT_RATE, 2, { (uint8) (1000 / hz) });
                }

                yield load_report_rate ();
                break;
            }
            case "scroll-mode": {
                string mode;
                uint32 threshold = 10;
                value.lookup ("value", "s", out mode);
                value.lookup ("threshold", "u", out threshold);
                uint8 wheel = mode == "freespin" ? 1 : 2;
                uint8 release = mode == "ratchet" ? NEVER : (uint8) threshold;
                if (features.contains (SMART_SHIFT_ENHANCED)) {
                    // Torque 0 leaves it as it is
                    yield call (SMART_SHIFT_ENHANCED, 2, { wheel, release, 0 });
                } else {
                    yield call (SMART_SHIFT, 1, { wheel, release, 0 });
                }

                yield load_wheel ();
                break;
            }
            case "backlight": {
                string mode;
                uint32 level = 0;
                value.lookup ("value", "s", out mode);
                value.lookup ("level", "u", out level);
                var config = yield call (BACKLIGHT2, 0);
                uint8 options = config[1] & 0x07;
                options |= mode == "manual" ? 3 << 3 : 1 << 3;
                // The three timings go back as they came
                yield call (BACKLIGHT2, 1, {
                    mode == "off" ? 0 : 1, options, 0xff, mode == "manual" ? (uint8) level : 0,
                    config[6], config[7], config[8], config[9], config[10], config[11]
                });
                yield load_backlight ();
                break;
            }
            case "fn-lock": {
                bool locked;
                value.lookup ("value", "b", out locked);
                uint8 inverted = locked ? 0 : 1;
                if (fn_feature == K375S_FN_INVERSION) {
                    yield call (fn_feature, 1, { 0xff, inverted });
                } else {
                    yield call (fn_feature, 1, { inverted });
                }

                yield load_fn_lock ();
                break;
            }
            case "disabled-keys": {
                var keys = value.lookup_value ("value", VariantType.STRING_ARRAY).get_strv ();
                uint8 mask = 0;
                for (int i = 0; i < DISABLE_KEY_NAMES.length; i++) {
                    if (DISABLE_KEY_NAMES[i] in keys) {
                        mask |= 1 << i;
                    }
                }

                yield call (DISABLE_KEYS, 2, { mask });
                yield load_disabled_keys ();
                break;
            }
            default:
                throw new DBusError.NOT_SUPPORTED ("Unknown setting");
        }
    }

    /* True when the event changed something a client can see */
    public bool handle_event (uint8 index, uint8 address, uint8[] data) {
        if (features.contains (UNIFIED_BATTERY) && index == features[UNIFIED_BATTERY] && address == 0) {
            set_unified_battery (data);
            return true;
        }

        if (features.contains (BATTERY_STATUS) && index == features[BATTERY_STATUS] && address == 0) {
            set_battery_status (data);
            return true;
        }

        return false;
    }

    /* The device says it has forgotten what it was told */
    public bool asks_for_setup (uint8 index, uint8 address, uint8[] data) {
        return features.contains (WIRELESS_STATUS) && index == features[WIRELESS_STATUS] && address == 0
               && data[1] == 1;
    }
}
