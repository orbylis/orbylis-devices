/*
 * Copyright 2026 Orbylis Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* A receiver with devices behind it, answering the way the protocol says, so the real client can be run against it */
public class PretendUnit {
    public string name = "Fake";
    public uint8 type = 3;
    public uint32 unit = 0x11223344;
    public bool online = true;
    /* In feature index order, from 1 */
    public uint16[] features = {};
    public uint8 battery = 55;
    public uint8 charging = 0;
    public uint dpi = 1000;
    public uint8[] dpi_list = { 0, 0x01, 0x90, 0xe0, 0x32, 0x06, 0x40, 0, 0 };
    public uint8 interval = 1;
    public uint8 wheel_mode = 2;
    public uint8 wheel_release = 10;
    public uint8[] backlight = { 1, 1 << 3, 0x28, 0, 0, 3, 5, 0, 6, 0, 7, 0 };
    public uint8 fn_inverted = 1;
    public uint8 disabled = 0;

    public uint8 index_of (uint16 feature) {
        for (uint8 i = 0; i < features.length; i++) {
            if (features[i] == feature) {
                return i + 1;
            }
        }

        return 0;
    }

    /* Null for a function this device does not have */
    public uint8[]? handle (uint8 index, uint8 function, uint8[] p) {
        if (index == 0) {
            if (function == 1) {
                return { 4, 5, p[2] };
            }

            return { index_of ((uint16) (p[0] << 8 | p[1])), 0, 1 };
        }

        switch (features[index - 1]) {
            case 0x0003:
                return { 1, (uint8) (unit >> 24), (uint8) (unit >> 16), (uint8) (unit >> 8), (uint8) unit };
            case 0x0005: {
                if (function == 0) {
                    return { (uint8) name.length };
                }

                if (function == 2) {
                    return { type };
                }

                uint8[] part = {};
                for (int i = p[0]; i < name.length && part.length < 16; i++) {
                    part += (uint8) name[i];
                }

                return part;
            }
            case 0x1004:
                return { battery, 4, charging, 0 };
            case 0x2201:
                if (function == 1) {
                    return dpi_list;
                }

                if (function == 3) {
                    dpi = p[1] << 8 | p[2];
                }

                return { 0, (uint8) (dpi >> 8), (uint8) dpi, 0x03, 0xe8 };
            case 0x8060:
                if (function == 0) {
                    return { 0x8b };
                }

                if (function == 2) {
                    interval = p[0];
                }

                return { interval };
            case 0x2110:
                if (function == 1) {
                    wheel_mode = p[0];
                    wheel_release = p[1];
                }

                return { wheel_mode, wheel_release, 10 };
            case 0x1982:
                if (function == 2) {
                    return { 8, 0, 0 };
                }

                if (function == 1) {
                    backlight[0] = p[0];
                    backlight[1] = p[1];
                    backlight[5] = p[3];
                    for (int i = 0; i < 6; i++) {
                        backlight[6 + i] = p[4 + i];
                    }
                }

                return backlight;
            case 0x40a3:
                if (function == 1) {
                    fn_inverted = p[1];
                }

                return { 0, fn_inverted, 1 };
            case 0x4521:
                if (function == 0) {
                    return { 0x1f };
                }

                if (function == 2) {
                    disabled = p[0];
                }

                return { disabled };
            default:
                return null;
        }
    }
}

public class FakeHidpp : InputDevices.Hidpp.Transport {
    public bool bolt = true;
    public PretendUnit?[] slots = new PretendUnit?[7];
    /* Register writes, newest last, for the tests to look at */
    public GenericArray<string> writes = new GenericArray<string> ();
    public uint8[] flags = { 0, 0, 0 };

    public override void send (uint8[] report) throws Error {
        uint8 device = report[1], sub = report[2], address = report[3];
        var parameters = report[4:report.length];
        if (device == 0xff) {
            registers (sub, address, parameters);
            return;
        }

        var target = device < slots.length ? slots[device] : null;
        if (target == null || !target.online) {
            answer (0x10, device, 0x8f, sub, { address, 0x09 });
            return;
        }

        var reply = target.handle (sub, address >> 4, parameters);
        if (reply == null) {
            answer (0x11, device, 0xff, sub, { address, 0x07 });
        } else {
            answer (0x11, device, sub, address, reply);
        }
    }

    private void registers (uint8 sub, uint8 address, uint8[] p) {
        if (sub == 0x81 && address == 0x00) {
            answer (0x10, 0xff, sub, address, flags);
            return;
        }

        if (sub == 0x83 && address == 0xb5) {
            information (p[0]);
            return;
        }

        var text = new StringBuilder.sized (16);
        text.append_printf ("%02x:%02x", sub, address);
        for (int i = 0; i < p.length; i++) {
            text.append_printf (" %02x", p[i]);
        }

        writes.add (text.str);
        if (sub == 0x80 && address == 0x00) {
            flags = { p[0], p[1], p[2] };
        }

        answer (0x10, 0xff, sub, address, { 0, 0, 0 });
    }

    private void information (uint8 which) {
        int slot = bolt ? which - 0x50 : which - 0x1f;
        if (bolt && which >= 0x60) {
            slot = which - 0x60;
        } else if (!bolt && which >= 0x40) {
            slot = which - 0x3f;
        } else if (!bolt && which >= 0x30) {
            slot = which - 0x2f;
        }

        if (which == 0x03 && !bolt) {
            answer (0x11, 0xff, 0x83, 0xb5, { 3, 0, 0, 0, 1, 0, 6 });
            return;
        }

        var device = slot >= 1 && slot < slots.length ? slots[slot] : null;
        if (device == null) {
            answer (0x10, 0xff, 0x8f, 0x83, { 0xb5, 0x03 });
            return;
        }

        uint8 kind = device.type == 3 ? 2 : 1;
        uint8[] s = { (uint8) (device.unit >> 24), (uint8) (device.unit >> 16), (uint8) (device.unit >> 8),
                      (uint8) device.unit };
        uint8[] reply;
        if (bolt && which < 0x60) {
            reply = { which, kind, 0x23, 0xb0, s[0], s[1], s[2], s[3] };
        } else if (bolt) {
            reply = { which, 1, (uint8) device.name.length };
            for (int i = 0; i < device.name.length && i < 13; i++) {
                reply += (uint8) device.name[i];
            }
        } else if (which < 0x30) {
            reply = { which, 0, 8, 0x40, 0x82, 0, 0, kind };
        } else if (which < 0x40) {
            reply = { which, s[0], s[1], s[2], s[3] };
        } else {
            reply = { which, (uint8) device.name.length };
            for (int i = 0; i < device.name.length && i < 14; i++) {
                reply += (uint8) device.name[i];
            }
        }

        answer (0x11, 0xff, 0x83, 0xb5, reply);
    }

    public void answer (uint8 id, uint8 device, uint8 sub, uint8 address, uint8[] data) {
        var report = new uint8[id == 0x11 ? 20 : 7];
        report[0] = id;
        report[1] = device;
        report[2] = sub;
        report[3] = address;
        for (int i = 0; i < data.length && i + 4 < report.length; i++) {
            report[4 + i] = data[i];
        }

        Idle.add (() => {
            received (report);
            return Source.REMOVE;
        });
    }

    public override void close () {
    }

    public static PretendUnit mouse () {
        return new PretendUnit () {
            name = "Test Mouse", type = 3, unit = 0x0a0b0c0d,
            features = { 0x0003, 0x0005, 0x1004, 0x2201, 0x2110, 0x8060 }
        };
    }

    public static PretendUnit keyboard () {
        return new PretendUnit () {
            name = "Test Keyboard", type = 0, unit = 0x01020304,
            features = { 0x0005, 0x0003, 0x1004, 0x40a3, 0x1982, 0x4521 }
        };
    }
}
