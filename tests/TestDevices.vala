/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

private void pump (uint milliseconds = 80) {
    var loop = new MainLoop ();
    Timeout.add (milliseconds, () => {
        loop.quit ();
        return Source.REMOVE;
    });
    loop.run ();
}

private void set_value (InputDevices.Device device, string capability, string change) throws Error {
    var loop = new MainLoop ();
    Error? failure = null;
    device.set_value.begin (capability, Variant.parse (VariantType.VARDICT, change), (obj, result) => {
        try {
            device.set_value.end (result);
        } catch (Error e) {
            failure = e;
        }

        loop.quit ();
    });
    loop.run ();
    if (failure != null) {
        throw failure;
    }
}

private string value_of (InputDevices.Device device, string capability, string key = "value") {
    return new VariantDict (device.capabilities[capability]).lookup_value (key, null).print (false);
}

private InputDevices.Device? named (InputDevices.Backend backend, string name) {
    foreach (unowned var device in backend.devices) {
        if (device.name == name) {
            return device;
        }
    }

    return null;
}

private InputDevices.Hidpp.Backend hidpp (FakeHidpp fake, uint16 product) {
    var backend = new InputDevices.Hidpp.Backend (false);
    backend.add_transport ("fake", fake, product);
    pump ();
    return backend;
}

private void test_receiver () {
    var fake = new FakeHidpp ();
    fake.slots[1] = FakeHidpp.mouse ();
    fake.slots[2] = FakeHidpp.keyboard ();
    var backend = hidpp (fake, 0xc548);

    assert_cmpuint (backend.receivers.length, CompareOperator.EQ, 1);
    assert_cmpstr (backend.receivers[0].family, CompareOperator.EQ, "Bolt");
    assert_cmpuint (backend.receivers[0].paired.length, CompareOperator.EQ, 2);
    assert_cmpuint (backend.devices.length, CompareOperator.EQ, 2);
    // Told to report devices coming and going
    assert_cmpuint (fake.flags[1] & 0x01, CompareOperator.EQ, 1);

    // The device's own name, not the short one the receiver keeps
    assert_cmpstr (backend.receivers[0].paired[1].name, CompareOperator.EQ, "Test Keyboard");

    var mouse = named (backend, "Test Mouse");
    assert_cmpstr (mouse.id, CompareOperator.EQ, "hidpp-0a0b0c0d");
    assert_cmpstr (mouse.kind, CompareOperator.EQ, "mouse");
    assert_cmpint (mouse.battery.percentage, CompareOperator.EQ, 55);
    assert_cmpstr (mouse.battery.state, CompareOperator.EQ, "discharging");
    assert_cmpstr (value_of (mouse, "dpi"), CompareOperator.EQ, "1000");
    // 400 to 1600 in steps of 50
    assert_cmpstr (value_of (mouse, "dpi", "min"), CompareOperator.EQ, "400");
    assert_cmpstr (value_of (mouse, "dpi", "max"), CompareOperator.EQ, "1600");
    assert_cmpstr (value_of (mouse, "dpi", "step"), CompareOperator.EQ, "50");
    assert_cmpstr (value_of (mouse, "report-rate", "values"), CompareOperator.EQ, "[125, 250, 500, 1000]");
    assert_cmpstr (value_of (mouse, "scroll-mode"), CompareOperator.EQ, "'auto'");

    var keyboard = named (backend, "Test Keyboard");
    assert_cmpstr (keyboard.kind, CompareOperator.EQ, "keyboard");
    assert_cmpstr (value_of (keyboard, "fn-lock"), CompareOperator.EQ, "false");
    assert_cmpstr (value_of (keyboard, "backlight"), CompareOperator.EQ, "'auto'");
    assert_cmpstr (value_of (keyboard, "backlight", "max-level"), CompareOperator.EQ, "7");
    assert_cmpstr (value_of (keyboard, "disabled-keys"), CompareOperator.EQ, "[]");
}

private void test_settings () {
    var fake = new FakeHidpp ();
    var mouse_hardware = FakeHidpp.mouse ();
    var keyboard_hardware = FakeHidpp.keyboard ();
    fake.slots[1] = mouse_hardware;
    fake.slots[2] = keyboard_hardware;
    var backend = hidpp (fake, 0xc548);
    var mouse = named (backend, "Test Mouse");
    var keyboard = named (backend, "Test Keyboard");

    try {
        set_value (mouse, "dpi", "{'value': <uint32 800>}");
        assert_cmpuint (mouse_hardware.dpi, CompareOperator.EQ, 800);
        set_value (mouse, "report-rate", "{'value': <uint32 250>}");
        assert_cmpuint (mouse_hardware.interval, CompareOperator.EQ, 4);
        set_value (mouse, "scroll-mode", "{'value': <'ratchet'>}");
        assert_cmpuint (mouse_hardware.wheel_release, CompareOperator.EQ, 0xff);
        set_value (mouse, "scroll-mode", "{'value': <'auto'>, 'threshold': <uint32 30>}");
        assert_cmpuint (mouse_hardware.wheel_release, CompareOperator.EQ, 30);
        set_value (keyboard, "fn-lock", "{'value': <true>}");
        assert_cmpuint (keyboard_hardware.fn_inverted, CompareOperator.EQ, 0);
        set_value (keyboard, "backlight", "{'value': <'manual'>, 'level': <uint32 6>}");
        assert_cmpuint (keyboard_hardware.backlight[5], CompareOperator.EQ, 6);
        assert_cmpuint ((keyboard_hardware.backlight[1] >> 3) & 3, CompareOperator.EQ, 3);
        // The timings are given back untouched
        assert_cmpuint (keyboard_hardware.backlight[8], CompareOperator.EQ, 6);
        set_value (keyboard, "disabled-keys", "{'value': <['super', 'caps-lock']>}");
        assert_cmpuint (keyboard_hardware.disabled, CompareOperator.EQ, 0x11);
    } catch (Error e) {
        Test.fail_printf ("%s", e.message);
    }

    foreach (unowned string bad in new string[] {
        "dpi|{'value': <uint32 825>}", "dpi|{'value': <uint32 90000>}", "dpi|{'value': <'fast'>}",
        "report-rate|{'value': <uint32 333>}", "scroll-mode|{'value': <'sideways'>}",
        "scroll-mode|{'value': <'auto'>, 'threshold': <uint32 500>}", "backlight|{'value': <'auto'>}"
    }) {
        var parts = bad.split ("|");
        try {
            set_value (mouse, parts[0], parts[1]);
            Test.fail_printf ("%s was accepted", bad);
        } catch (Error e) {
        }
    }

    assert_cmpuint (mouse_hardware.dpi, CompareOperator.EQ, 800);
}

private void test_events () {
    var fake = new FakeHidpp ();
    var mouse_hardware = FakeHidpp.mouse ();
    fake.slots[1] = mouse_hardware;
    var backend = hidpp (fake, 0xc548);
    int ready = 0;
    backend.ready.connect (() => ready++);

    // Battery event of feature index 3
    fake.answer (0x11, 1, 3, 0x00, { 12, 2, 1, 0 });
    // Somebody else's answer on the same node changes nothing
    fake.answer (0x11, 1, 3, 0x17, { 99, 8, 0, 0 });
    pump ();
    var mouse = named (backend, "Test Mouse");
    assert_cmpint (mouse.battery.percentage, CompareOperator.EQ, 12);
    assert_cmpstr (mouse.battery.state, CompareOperator.EQ, "charging");

    // Switched off, then back
    mouse_hardware.online = false;
    fake.answer (0x10, 1, 0x41, 0x10, { 0x42, 0x23, 0xb0 });
    pump ();
    assert_false (mouse.online);
    mouse_hardware.online = true;
    fake.answer (0x10, 1, 0x41, 0x10, { 0x02, 0x23, 0xb0 });
    pump ();
    assert_true (mouse.online);
    assert_cmpint (ready, CompareOperator.EQ, 1);
}

private void test_asleep_at_start () {
    var fake = new FakeHidpp ();
    var mouse_hardware = FakeHidpp.mouse ();
    mouse_hardware.online = false;
    fake.slots[1] = mouse_hardware;
    var backend = hidpp (fake, 0xc548);
    assert_cmpuint (backend.devices.length, CompareOperator.EQ, 0);
    assert_cmpuint (backend.receivers[0].paired.length, CompareOperator.EQ, 1);
    assert_false (backend.receivers[0].paired[0].online);

    mouse_hardware.online = true;
    fake.answer (0x10, 1, 0x41, 0x10, { 0x02, 0x23, 0xb0 });
    pump ();
    assert_cmpuint (backend.devices.length, CompareOperator.EQ, 1);
}

private void run (InputDevices.Receiver receiver, string what, string argument = "", uint slot = 0) {
    switch (what) {
        case "start":
            receiver.start_pairing.begin ();
            break;
        case "pair":
            receiver.pair.begin (argument);
            break;
        case "cancel":
            receiver.cancel_pairing.begin ();
            break;
        default:
            receiver.remove.begin (slot);
            break;
    }

    pump ();
}

private void test_bolt_pairing () {
    var fake = new FakeHidpp ();
    fake.slots[1] = FakeHidpp.mouse ();
    var backend = hidpp (fake, 0xc548);
    var receiver = backend.receivers[0];
    fake.writes.remove_range (0, fake.writes.length);

    run (receiver, "start");
    assert_cmpstr (receiver.pairing.state, CompareOperator.EQ, "searching");
    assert_cmpstr (fake.writes[0].substring (0, 11), CompareOperator.EQ, "80:c0 1e 01");

    // A mouse appears: its address, then its name
    fake.answer (0x11, 0xff, 0x4f, 1, { 0, 0, 0, 2, 0, 0, 1, 2, 3, 4, 5, 6, 0, 0, 0x02 });
    fake.answer (0x11, 0xff, 0x4f, 1, { 0, 1, 3, 'M', 'X', '1' });
    pump ();
    assert_cmpuint (receiver.pairing.found.length, CompareOperator.EQ, 1);
    assert_cmpstr (receiver.pairing.found[0].name, CompareOperator.EQ, "MX1");
    assert_cmpstr (receiver.pairing.found[0].kind, CompareOperator.EQ, "mouse");

    run (receiver, "pair", "010203040506");
    assert_cmpstr (fake.writes[fake.writes.length - 1].substring (0, 35), CompareOperator.EQ,
                   "82:c1 01 00 01 02 03 04 05 06 02 0a");
    // Passkey 5 as ten clicks
    fake.answer (0x11, 0xff, 0x4d, 0, { '0', '0', '0', '0', '0', '5' });
    pump ();
    assert_cmpstr (receiver.pairing.method, CompareOperator.EQ, "clicks");
    assert_cmpuint (receiver.pairing.clicks.length, CompareOperator.EQ, 11);
    assert_cmpstr (receiver.pairing.clicks[7], CompareOperator.EQ, "right");
    assert_cmpstr (receiver.pairing.clicks[8], CompareOperator.EQ, "left");
    assert_cmpstr (receiver.pairing.clicks[9], CompareOperator.EQ, "right");
    assert_cmpstr (receiver.pairing.clicks[10], CompareOperator.EQ, "both");

    fake.slots[2] = FakeHidpp.keyboard ();
    fake.answer (0x11, 0xff, 0x54, 2, { 0, 0, 0, 0, 0, 0, 0, 2 });
    pump ();
    assert_cmpstr (receiver.pairing.state, CompareOperator.EQ, "done");
    assert_cmpuint (receiver.paired.length, CompareOperator.EQ, 2);
    assert_cmpuint (backend.devices.length, CompareOperator.EQ, 2);

    run (receiver, "remove", "", 2);
    assert_cmpstr (fake.writes[fake.writes.length - 1].substring (0, 11), CompareOperator.EQ, "82:c1 03 02");
    assert_cmpuint (receiver.paired.length, CompareOperator.EQ, 1);
    assert_cmpuint (backend.devices.length, CompareOperator.EQ, 1);

    run (receiver, "start");
    run (receiver, "cancel");
    assert_cmpstr (receiver.pairing.state, CompareOperator.EQ, "idle");
    assert_cmpstr (fake.writes[fake.writes.length - 1].substring (0, 11), CompareOperator.EQ, "80:c0 1e 02");
}

private void test_unifying () {
    var fake = new FakeHidpp () { bolt = false };
    fake.slots[1] = FakeHidpp.keyboard ();
    var backend = hidpp (fake, 0xc52b);
    var receiver = backend.receivers[0];
    assert_cmpstr (receiver.family, CompareOperator.EQ, "Unifying");
    assert_cmpuint (receiver.paired.length, CompareOperator.EQ, 1);
    assert_cmpstr (receiver.paired[0].name, CompareOperator.EQ, "Test Keyboard");
    assert_cmpuint (backend.devices.length, CompareOperator.EQ, 1);

    run (receiver, "start");
    assert_cmpstr (fake.writes[fake.writes.length - 1].substring (0, 14), CompareOperator.EQ, "80:b2 01 00 1e");
    fake.answer (0x10, 0xff, 0x4a, 0, { 0x03, 0, 0 });
    pump ();
    assert_cmpstr (receiver.pairing.state, CompareOperator.EQ, "failed");
    assert_cmpstr (receiver.pairing.error, CompareOperator.EQ, "full");

    run (receiver, "start");
    fake.slots[2] = FakeHidpp.mouse ();
    fake.answer (0x10, 0xff, 0x4a, 0, { 0, 0, 0 });
    pump ();
    assert_cmpstr (receiver.pairing.state, CompareOperator.EQ, "done");
    assert_cmpuint (receiver.paired.length, CompareOperator.EQ, 2);

    run (receiver, "remove", "", 2);
    assert_cmpstr (fake.writes[fake.writes.length - 1].substring (0, 11), CompareOperator.EQ, "80:b2 03 02");
}

private void test_direct () {
    // A device connected by itself answers at the receiver's address
    var backend = new InputDevices.Hidpp.Backend (false);
    var direct = new DirectFake (FakeHidpp.mouse ());
    backend.add_transport ("direct", direct, 0, { "AA:BB:CC:DD:EE:FF" });
    pump ();
    assert_cmpuint (backend.devices.length, CompareOperator.EQ, 1);
    assert_cmpstr (backend.devices[0].system_ids[0], CompareOperator.EQ, "AA:BB:CC:DD:EE:FF");
    assert_cmpuint (backend.receivers.length, CompareOperator.EQ, 0);
    backend.remove_node ("direct");
    assert_cmpuint (backend.devices.length, CompareOperator.EQ, 0);
}

private class DirectFake : InputDevices.Hidpp.Transport {
    private PretendUnit device;

    public DirectFake (PretendUnit device) {
        this.device = device;
    }

    public override void send (uint8[] report) throws Error {
        var reply = device.handle (report[2], report[3] >> 4, report[4:report.length]);
        var answer = new uint8[20];
        answer[0] = 0x11;
        answer[1] = report[1];
        answer[2] = report[2];
        answer[3] = report[3];
        for (int i = 0; reply != null && i < reply.length && i < 16; i++) {
            answer[4 + i] = reply[i];
        }

        Idle.add (() => {
            received (answer);
            return Source.REMOVE;
        });
    }

    public override void close () {
    }
}

private Variant call (DBusConnection bus, string method, Variant? arguments = null) throws Error {
    var loop = new MainLoop ();
    AsyncResult? result = null;
    bus.call.begin ("com.oculusdesktop.InputDevices1.Test", "/com/oculusdesktop/InputDevices1",
                    "com.oculusdesktop.InputDevices1", method, arguments, null, DBusCallFlags.NONE, 3000, null,
                    (obj, async_result) => {
        result = async_result;
        loop.quit ();
    });
    loop.run ();
    return bus.call.end (result);
}

/* A bus and a settings file of the test's own, both gone afterwards */
private TestDBus service_bus;
private string service_state;

private void set_up_service (void* fixture) {
    service_bus = new TestDBus (TestDBusFlags.NONE);
    service_bus.up ();
    service_state = Path.build_filename (Environment.get_tmp_dir (), "test-devices-%d.ini".printf (Posix.getpid ()));
    FileUtils.unlink (service_state);
}

private void tear_down_service (void* fixture) {
    /* GLib also calls this for a case a filtered run leaves out */
    if (service_bus == null) {
        return;
    }

    FileUtils.unlink (service_state);
    service_bus.down ();
    service_bus = null;
}

private void test_service () {
    unowned TestDBus test_bus = service_bus;
    var state = service_state;

    try {
        var bus = new DBusConnection.for_address_sync (test_bus.get_bus_address (),
            DBusConnectionFlags.AUTHENTICATION_CLIENT | DBusConnectionFlags.MESSAGE_BUS_CONNECTION);
        var backend = new Fake.Backend ();
        var service = new InputDevices.Service (new InputDevices.Store (state), bus, false);
        bus.register_object ("/com/oculusdesktop/InputDevices1", service);
        bus.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
                       new Variant ("(su)", "com.oculusdesktop.InputDevices1.Test", 0), null, DBusCallFlags.NONE, -1);
        service.add_backend (backend);
        pump ();

        var devices = call (bus, "GetDevices").get_child_value (0);
        assert_cmpuint ((uint) devices.n_children (), CompareOperator.EQ, 2);
        var first = new VariantDict (devices.get_child_value (0));
        assert_cmpstr (first.lookup_value ("type", null).get_string (), CompareOperator.EQ, "mouse");
        assert_cmpuint ((uint) call (bus, "GetReceivers").get_child_value (0).n_children (), CompareOperator.EQ, 1);
        // Nothing is written to a device nobody has changed
        assert_cmpint (backend.mouse.applied, CompareOperator.EQ, 0);

        var change = new VariantBuilder (new VariantType ("a{sv}"));
        change.add ("{sv}", "value", new Variant.uint32 (800));
        call (bus, "SetValue", new Variant ("(ssa{sv})", "mouse", "dpi", change));
        assert_cmpint (backend.mouse.applied, CompareOperator.EQ, 1);

        try {
            call (bus, "SetValue", new Variant ("(ssa{sv})", "mouse", "colour", null));
            Test.fail_printf ("An unknown setting was accepted");
        } catch (Error e) {
        }

        // A device that forgot is told again
        backend.mouse.add ("dpi", "{'value': <uint32 1600>, 'min': <uint32 400>, 'max': <uint32 3200>, " +
                           "'step': <uint32 100>}");
        backend.ready (backend.mouse);
        pump ();
        assert_cmpstr (value_of (backend.mouse, "dpi"), CompareOperator.EQ, "800");

        // And after a restart of the service
        var again = new Fake.Backend ();
        new InputDevices.Service (new InputDevices.Store (state), bus, false).add_backend (again);
        pump ();
        assert_cmpstr (value_of (again.mouse, "dpi"), CompareOperator.EQ, "800");
        assert_cmpint (again.keyboard.applied, CompareOperator.EQ, 0);

        call (bus, "StartPairing", new Variant ("(s)", "fake-receiver"));
        assert_cmpstr (backend.receiver.pairing.state, CompareOperator.EQ, "searching");
        call (bus, "CancelPairing", new Variant ("(s)", "fake-receiver"));
        call (bus, "RemoveDevice", new Variant ("(su)", "fake-receiver", 2));
        assert_cmpuint (backend.receiver.paired.length, CompareOperator.EQ, 1);
        bus.close_sync ();
    } catch (Error e) {
        Test.fail_printf ("%s", e.message);
    }
}

private void test_descriptor () {
    assert_true (InputDevices.Hidpp.Backend.speaks_hidpp ({ 0x06, 0x00, 0xff, 0x09, 0x02, 0xa1, 0x01, 0x85, 0x11 }));
    assert_true (InputDevices.Hidpp.Backend.speaks_hidpp ({ 0x06, 0x43, 0xff, 0x0a, 0x02, 0x02, 0x85, 0x11 }));
    assert_false (InputDevices.Hidpp.Backend.speaks_hidpp ({ 0x05, 0x01, 0x09, 0x06, 0xa1, 0x01, 0x85, 0x11 }));
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/hidpp/receiver", test_receiver);
    Test.add_func ("/hidpp/settings", test_settings);
    Test.add_func ("/hidpp/events", test_events);
    Test.add_func ("/hidpp/asleep", test_asleep_at_start);
    Test.add_func ("/hidpp/bolt-pairing", test_bolt_pairing);
    Test.add_func ("/hidpp/unifying", test_unifying);
    Test.add_func ("/hidpp/direct", test_direct);
    Test.add_func ("/hidpp/descriptor", test_descriptor);
    var suite = new TestSuite ("service");
    suite.add (new TestCase ("over-the-bus", set_up_service, (fixture) => test_service (), tear_down_service));
    TestSuite.get_root ().add_suite ((owned) suite);
    return Test.run ();
}
