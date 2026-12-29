/*
 * Copyright 2026 Orbylis Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* A device answered with an error instead of an answer: HID++ 1.0 and 2.0 number these differently */
public errordomain InputDevices.Hidpp.ReplyError {
    V1,
    V2
}

/* HID++ over one transport: one request at a time, everything unasked for is a notification. The receiver and every
 * device behind it share this. */
public class InputDevices.Hidpp.Link : Object {
    public const uint8 SHORT = 0x10;
    public const uint8 LONG = 0x11;
    /* The receiver itself, or a device connected without one */
    public const uint8 DIRECT = 0xff;
    /* Marks our requests. Other programs talk to the same node and see the same answers: OpenRGB uses 7, Solaar 11. */
    public const uint8 SOFTWARE_ID = 0x05;

    public signal void notification (uint8 device, uint8 sub_id, uint8 address, uint8[] data);

    public Transport transport { get; private set; }
    public uint timeout_ms = 1500;

    private bool busy = false;
    private Queue<Waiter> waiting = new Queue<Waiter> ();
    private Request? pending = null;

    private class Waiter {
        public SourceFunc resume;
    }

    private class Request {
        public uint8 device;
        public uint8 sub_id;
        public uint8 address;
        public uint8[]? reply = null;
        public Error? error = null;
        public SourceFunc resume;
        public bool done = false;
    }

    public Link (Transport transport) {
        this.transport = transport;
        transport.received.connect (on_report);
        transport.closed.connect (() => finish (null, new IOError.CLOSED ("The device is gone")));
    }

    private async void acquire () {
        if (!busy) {
            busy = true;
            return;
        }

        var waiter = new Waiter ();
        waiter.resume = acquire.callback;
        waiting.push_tail (waiter);
        yield;
    }

    private void release () {
        var next = waiting.pop_head ();
        if (next == null) {
            busy = false;
        } else {
            Idle.add ((owned) next.resume);
        }
    }

    /* The bytes after the four of the header in the answer */
    public async uint8[] request (uint8 device, uint8 sub_id, uint8 address, uint8[] parameters, bool force_long = false)
    throws Error {
        // Copied before waiting: Vala does not keep array arguments across a yield
        var copy = new uint8[parameters.length];
        Memory.copy (copy, parameters, parameters.length);
        yield acquire ();

        bool use_long = force_long || transport.long_only || copy.length > 3;
        var report = new uint8[use_long ? 20 : 7];
        report[0] = use_long ? LONG : SHORT;
        report[1] = device;
        report[2] = sub_id;
        report[3] = address;
        for (int i = 0; i < copy.length && i + 4 < report.length; i++) {
            report[i + 4] = copy[i];
        }

        var request = new Request () { device = device, sub_id = sub_id, address = address };
        request.resume = this.request.callback;
        pending = request;

        uint timeout = 0;
        try {
            transport.send (report);
            timeout = Timeout.add (timeout_ms, () => {
                timeout = 0;
                finish (null, new IOError.TIMED_OUT ("The device did not answer"));
                return Source.REMOVE;
            });
            yield;
        } catch (Error e) {
            pending = null;
            release ();
            throw e;
        }

        if (timeout != 0) {
            Source.remove (timeout);
        }

        pending = null;
        release ();
        if (request.error != null) {
            throw request.error;
        }

        return request.reply;
    }

    private void finish (uint8[]? reply, Error? error) {
        if (pending == null || pending.done) {
            return;
        }

        pending.done = true;
        pending.reply = reply;
        pending.error = error;
        // Not from inside the caller: the answer may arrive while the request is still being sent
        Idle.add (() => {
            pending.resume ();
            return Source.REMOVE;
        });
    }

    private void on_report (uint8[] report) {
        if (report.length < 7 || (report[0] != SHORT && report[0] != LONG)) {
            return;
        }

        uint8 device = report[1], sub_id = report[2], address = report[3];
        if (pending != null && !pending.done && device == pending.device) {
            if (sub_id == pending.sub_id && address == pending.address) {
                finish (report[4:report.length], null);
                return;
            }

            bool about_us = address == pending.sub_id && report[4] == pending.address;
            if (sub_id == 0x8f && about_us) {
                finish (null, new ReplyError.V1 ("%u".printf (report[5])));
                return;
            }

            if (sub_id == 0xff && about_us) {
                finish (null, new ReplyError.V2 ("%u".printf (report[5])));
                return;
            }
        }

        // Events carry no software id; anything else is another program's answer. Receiver notifications (0x40 to
        // 0x7F) use the address byte for their own purposes.
        if (sub_id < 0x80 && (sub_id >= 0x40 || (address & 0x0f) == 0)) {
            notification (device, sub_id, address, report[4:report.length]);
        }
    }

    /* HID++ 1.0 registers, which receivers speak */
    public async uint8[] read_register (uint register, uint8[] parameters = {}) throws Error {
        bool long_register = register == 0xb5 || register == 0xfb;
        return yield request (DIRECT, long_register ? 0x83 : 0x81, (uint8) register, parameters);
    }

    public async void write_register (uint register, uint8[] parameters, bool long_register = false) throws Error {
        yield request (DIRECT, long_register ? 0x82 : 0x80, (uint8) register, parameters, long_register);
    }
}
