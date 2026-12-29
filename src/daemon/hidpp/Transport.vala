/*
 * Copyright 2026 Orbylis Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* Where HID reports go to and come from: a hidraw node, or a pretend device in the tests */
public abstract class InputDevices.Hidpp.Transport : Object {
    public signal void received (uint8[] report);
    public signal void closed ();

    /* Bluetooth devices only take the long report */
    public bool long_only = false;

    public abstract void send (uint8[] report) throws Error;
    public abstract void close ();
}

public class InputDevices.Hidpp.HidrawTransport : Transport {
    private int fd = -1;
    private uint source = 0;

    public HidrawTransport (string node) throws Error {
        fd = Posix.open (node, Posix.O_RDWR | Posix.O_NONBLOCK | Posix.O_CLOEXEC);
        if (fd < 0) {
            throw new IOError.FAILED ("%s: %s", node, Posix.strerror (Posix.errno));
        }

        var channel = new IOChannel.unix_new (fd);
        source = channel.add_watch (IOCondition.IN | IOCondition.HUP | IOCondition.ERR, (from, condition) => {
            if ((condition & IOCondition.IN) != 0) {
                uint8 buffer[64];
                var length = Posix.read (fd, buffer, buffer.length);
                if (length > 0) {
                    received (buffer[0:(int) length]);
                    return Source.CONTINUE;
                }
            }

            source = 0;
            close ();
            closed ();
            return Source.REMOVE;
        });
    }

    public override void send (uint8[] report) throws Error {
        if (fd < 0 || Posix.write (fd, report, report.length) != report.length) {
            throw new IOError.FAILED ("Writing to the device: %s", Posix.strerror (Posix.errno));
        }
    }

    public override void close () {
        if (source != 0) {
            Source.remove (source);
            source = 0;
        }

        if (fd >= 0) {
            Posix.close (fd);
            fd = -1;
        }
    }

    ~HidrawTransport () {
        close ();
    }
}
