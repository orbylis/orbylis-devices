/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* The library Settings and the panel use, and its pairing window, against the real service with pretend hardware and a
 * stand-in for UPower, on a private bus in place of the system bus */

[DBus (name = "org.freedesktop.UPower")]
public class FakeUPower : Object {
    public signal void device_added (ObjectPath path);
    /* What UPower already shows */
    [DBus (visible = false)]
    public GenericArray<string> shown = new GenericArray<string> ();

    public ObjectPath[] enumerate_devices () throws Error {
        ObjectPath[] paths = {};
        for (int i = 0; i < shown.length; i++) {
            paths += new ObjectPath ("/org/freedesktop/UPower/devices/d%d".printf (i));
        }

        return paths;
    }
}

[DBus (name = "org.freedesktop.UPower.Device")]
public class FakeBattery : Object {
    public string native_path { owned get { return "/org/bluez/hci0/dev_AA_BB_CC_DD_EE_FF"; } }
    /* As for a device with no serial number */
    public string serial { owned get { return ""; } }
}

private TestDBus test_bus;
private DBusConnection bus;
private FakeUPower upower;
private Fake.Backend backend;
private uint service_id;
private uint name_id;
private OculusDevices.Client client;

private delegate bool Done ();

private void wait_for (Done done) {
    var deadline = get_monotonic_time () + 10 * TimeSpan.SECOND;
    while (!done ()) {
        assert_cmpint ((int) ((deadline - get_monotonic_time ()) / 1000), CompareOperator.GT, 0);
        MainContext.default ().iteration (false);
        Thread.usleep (1000);
    }
}

/* The service appears, with fresh hardware */
private void set_up (void* fixture) {
    backend = new Fake.Backend ();
    var state = Path.build_filename (Environment.get_tmp_dir (), "test-client-%d.ini".printf (Posix.getpid ()));
    FileUtils.unlink (state);
    var service = new InputDevices.Service (new InputDevices.Store (state), bus, false);
    try {
        service_id = bus.register_object ("/com/oculusdesktop/InputDevices1", service);
    } catch (IOError e) {
        error (e.message);
    }

    service.add_backend (backend);
    name_id = Bus.own_name_on_connection (bus, "com.oculusdesktop.InputDevices1", BusNameOwnerFlags.NONE);
    client = OculusDevices.Client.get_default ();
    wait_for (() => client.devices.length == 2 && client.receivers.length == 1);
}

/* And goes, which the client has to notice. GLib also calls this for the cases a filtered run leaves out, which were
 * never set up */
private void tear_down (void* fixture) {
    if (name_id == 0) {
        return;
    }

    var toplevels = Gtk.Window.get_toplevels ();
    Gtk.Window[] open = {};
    for (uint i = 0; i < toplevels.get_n_items (); i++) {
        open += (Gtk.Window) toplevels.get_item (i);
    }

    foreach (unowned var window in open) {
        window.close ();
    }

    Bus.unown_name (name_id);
    name_id = 0;
    bus.unregister_object (service_id);
    wait_for (() => client.devices.length == 0 && client.receivers.length == 0);
    upower.shown.remove_range (0, upower.shown.length);
}

private void test_devices () {
    unowned var mouse = client.find ("mouse");
    assert_nonnull (mouse);
    assert_null (client.find ("nothing"));
    assert_cmpstr (mouse.name, CompareOperator.EQ, "Office Mouse");
    assert_cmpstr (mouse.kind, CompareOperator.EQ, "mouse");
    assert_true (mouse.has_battery);
    assert_cmpint (mouse.battery_percentage, CompareOperator.EQ, 18);
    assert_cmpstr (mouse.battery_state, CompareOperator.EQ, "discharging");
    assert_false (mouse.battery_coarse);
    assert_cmpstr (mouse.battery_icon_name (), CompareOperator.EQ, "battery-caution");
    assert_cmpstr (mouse.battery_description (), CompareOperator.EQ, "18% remaining");
    var keyboard = client.find ("keyboard");
    assert_cmpstr (keyboard.battery_icon_name (), CompareOperator.EQ, "battery-good-charging");
    assert_cmpstr (keyboard.battery_description (), CompareOperator.EQ, "80% charged");

    assert_cmpuint (mouse.capability ("dpi").lookup_value ("value", null).get_uint32 (), CompareOperator.EQ, 1600);
    assert_null (mouse.capability ("fn-lock"));

    unowned var receiver = client.receivers[0];
    assert_cmpstr (receiver.family, CompareOperator.EQ, "Bolt");
    assert_cmpuint (receiver.capacity, CompareOperator.EQ, 6);
    assert_true (receiver.has_room);
    assert_cmpuint (receiver.paired.length, CompareOperator.EQ, 2);
    assert_cmpstr (receiver.paired[1].name, CompareOperator.EQ, "Office Keyboard");
    assert_false (receiver.paired[1].online);
    assert_cmpstr (receiver.state, CompareOperator.EQ, "idle");
}

private OculusDevices.Device described (string battery) {
    var properties = new HashTable<string, Variant> (str_hash, str_equal);
    if (battery != "") {
        try {
            properties["battery"] = Variant.parse (VariantType.VARDICT, battery);
        } catch (VariantParseError e) {
            error (e.message);
        }
    }

    return new OculusDevices.Device (properties);
}

private void test_battery_words () {
    var none = described ("");
    assert_false (none.has_battery);
    assert_false (none.online);
    assert_cmpint (none.battery_percentage, CompareOperator.EQ, -1);
    assert_cmpstr (none.battery_description (), CompareOperator.EQ, "Unknown");
    assert_cmpstr (none.battery_icon_name (), CompareOperator.EQ, "battery-good");
    assert_cmpuint (none.system_ids.length, CompareOperator.EQ, 0);

    assert_cmpstr (described ("{'percentage': <100>, 'state': <'full'>}").battery_description (),
                   CompareOperator.EQ, "Fully charged");
    int[] levels = { 5, 30, 50, 70, 90 };
    string[] words = { "Critical", "Low", "Good", "High", "Full" };
    string[] icons = { "empty", "caution", "low", "good", "full" };
    for (int i = 0; i < levels.length; i++) {
        var coarse = described ("{'percentage': <%d>, 'coarse': <true>}".printf (levels[i]));
        assert_cmpstr (coarse.battery_description (), CompareOperator.EQ, words[i]);
        assert_cmpstr (coarse.battery_icon_name (), CompareOperator.EQ, "battery-" + icons[i]);
    }

    assert_cmpstr (described ("{'percentage': <50>, 'coarse': <true>, 'state': <'charging'>}").battery_description (),
                   CompareOperator.EQ, "Good, charging");
}

private void test_changes () {
    client.set_value.begin ("mouse", "dpi", new Variant.parsed ("{'value': <uint32 800>}"));
    wait_for (() => client.find ("mouse").capability ("dpi").lookup_value ("value", null).get_uint32 () == 800);
    assert_cmpint (backend.mouse.applied, CompareOperator.EQ, 1);
}

/* UPower lists some of these batteries itself: those are not shown twice */
private void test_reported () {
    assert_cmpuint (client.battery_devices ().length, CompareOperator.EQ, 2);
    backend.mouse.system_ids = { "AA:BB:CC:DD:EE:FF" };
    backend.changed ();
    wait_for (() => client.find ("mouse").system_ids.length == 1);

    upower.shown.add ("/org/bluez/hci0/dev_AA_BB_CC_DD_EE_FF");
    upower.device_added (new ObjectPath ("/org/freedesktop/UPower/devices/d0"));
    wait_for (() => client.battery_devices ().length == 1);
    assert_cmpstr (client.battery_devices ()[0].id, CompareOperator.EQ, "keyboard");
}

private void collect (Gtk.Widget widget, Type type, GenericArray<Gtk.Widget> found) {
    if (widget.get_type ().is_a (type)) {
        found.add (widget);
    }

    for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
        collect (child, type, found);
    }
}

private bool says (Gtk.Widget root, string text) {
    var found = new GenericArray<Gtk.Widget> ();
    collect (root, typeof (Gtk.Label), found);
    foreach (unowned var label in found.data) {
        if (text in ((Gtk.Label) label).label) {
            return true;
        }
    }

    return false;
}

private Gtk.Button? button (Gtk.Widget root, string label) {
    var found = new GenericArray<Gtk.Widget> ();
    collect (root, typeof (Gtk.Button), found);
    foreach (unowned var widget in found.data) {
        if (((Gtk.Button) widget).label == label) {
            return (Gtk.Button) widget;
        }
    }

    return null;
}

private void click (Gtk.Widget root, string label) {
    wait_for (() => button (root, label) != null);
    button (root, label).clicked ();
}

private OculusDevices.PairingDialog open_dialog () {
    var dialog = new OculusDevices.PairingDialog (null);
    dialog.present ();
    return dialog;
}

private void test_pairing () {
    var dialog = open_dialog ();
    assert_true (says (dialog, "Only Bolt devices can pair with this receiver. It holds up to 6."));
    assert_true (says (dialog, "Office Keyboard"));

    click (dialog, "Pair a New Device");
    wait_for (() => says (dialog, "Turn on the new device"));
    backend.receiver.offer ();
    wait_for (() => says (dialog, "Choose the device to add:") && says (dialog, "New Keyboard"));
    click (dialog, "Pair");
    wait_for (() => says (dialog, "type this and then press Enter") && says (dialog, "123456"));
    click (dialog, "Stop");
    wait_for (() => backend.receiver.pairing.state == "idle" && button (dialog, "Pair a New Device") != null);
}

/* The window follows what the receiver reports */
private void report (string state, string error = "") {
    backend.receiver.pairing.state = state;
    backend.receiver.pairing.error = error;
    backend.receiver.changed ();
}

private void test_pairing_states () {
    var dialog = open_dialog ();
    click (dialog, "Pair a New Device");
    wait_for (() => says (dialog, "Turn on the new device"));

    report ("confirm");
    wait_for (() => says (dialog, "Connecting…"));
    backend.receiver.pairing.passkey = "000005";
    backend.receiver.pairing.method = "clicks";
    backend.receiver.pairing.clicks = { "left", "right", "both" };
    report ("confirm");
    wait_for (() => says (dialog, "Left, Right, then both together"));
    report ("done");
    wait_for (() => says (dialog, "The device was added."));

    string[] errors = { "timeout", "unsupported", "full", "failed" };
    string[] words = {
        "No device answered in time.", "That device cannot pair with this receiver.",
        "This receiver has no free place.", "Pairing did not work. Try again."
    };
    for (int i = 0; i < errors.length; i++) {
        report ("searching");
        wait_for (() => says (dialog, "Turn on the new device"));
        report ("failed", errors[i]);
        wait_for (() => says (dialog, words[i]));
    }

    click (dialog, "Back");
    wait_for (() => button (dialog, "Pair a New Device") != null);

    /* Closing the window in the middle of pairing ends it */
    click (dialog, "Pair a New Device");
    wait_for (() => backend.receiver.pairing.state == "searching" && says (dialog, "Turn on"));
    dialog.close ();
    wait_for (() => backend.receiver.pairing.state == "idle");
}

private void test_removing () {
    var dialog = open_dialog ();
    click (dialog, "Remove…");
    assert_true (says (dialog, "This is the only wireless mouse here."));
    click (dialog, "Keep");
    assert_false (says (dialog, "This is the only wireless mouse here."));
    click (dialog, "Remove…");
    click (dialog, "Remove");
    wait_for (() => backend.receiver.paired.length == 1 && !says (dialog, "Office Mouse"));

    click (dialog, "Remove…");
    assert_true (says (dialog, "This is the only wireless keyboard here."));
    /* The receiver refuses a place nothing is in */
    backend.receiver.paired[0].slot = 9;
    Test.expect_message ("oculus-devices", LogLevelFlags.LEVEL_WARNING, "*Nothing is paired there*");
    click (dialog, "Remove");
    wait_for (() => says (dialog, "That did not work"));
    Test.assert_expected_messages ();
}

/* Without a service there is nothing to change, and a window says what to do. A program of its own, as the client
 * is one per program */
private void test_no_service () {
    if (Test.subprocess ()) {
        var lone = OculusDevices.Client.get_default ();
        Error? failure = null;
        lone.start_pairing.begin ("fake-receiver", (obj, result) => {
            try {
                lone.start_pairing.end (result);
            } catch (Error e) {
                failure = e;
            }
        });
        wait_for (() => failure != null);
        assert_error (failure, IOError.quark (), IOError.NOT_CONNECTED);
        assert_true (says (open_dialog (), "Plug in a receiver"));
        return;
    }

    Test.trap_subprocess (null, 0, 0);
    Test.trap_assert_passed ();
}

private void nothing (void* fixture) {
}

public int main (string[] args) {
    Test.init (ref args);
    /* Before GTK: starting the bus forks, and a fork with graphics drivers loaded can hang as it exits. It hides the
     * display, so that is put back */
    var display = Environment.get_variable ("DISPLAY");
    test_bus = new TestDBus (TestDBusFlags.NONE);
    test_bus.up ();
    Environment.set_variable ("DBUS_SYSTEM_BUS_ADDRESS", test_bus.get_bus_address (), true);
    if (display != null) {
        Environment.set_variable ("DISPLAY", display, true);
    }

    if (!Gtk.init_check ()) {
        test_bus.stop ();
        return 77;
    }

    try {
        bus = new DBusConnection.for_address_sync (test_bus.get_bus_address (),
            DBusConnectionFlags.AUTHENTICATION_CLIENT | DBusConnectionFlags.MESSAGE_BUS_CONNECTION);
        bus.exit_on_close = false;
        upower = new FakeUPower ();
        bus.register_object ("/org/freedesktop/UPower", upower);
        bus.register_object ("/org/freedesktop/UPower/devices/d0",
                             new FakeBattery ());
        bus.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
                       new Variant ("(su)", "org.freedesktop.UPower", 0), null, DBusCallFlags.NONE, -1);
    } catch (Error e) {
        error (e.message);
    }

    var suite = new TestSuite ("client");
    suite.add (new TestCase ("devices", set_up, (fixture) => test_devices (), tear_down));
    suite.add (new TestCase ("battery-words", nothing, (fixture) => test_battery_words (), nothing));
    suite.add (new TestCase ("changes", set_up, (fixture) => test_changes (), tear_down));
    suite.add (new TestCase ("reported", set_up, (fixture) => test_reported (), tear_down));
    suite.add (new TestCase ("pairing", set_up, (fixture) => test_pairing (), tear_down));
    suite.add (new TestCase ("pairing-states", set_up, (fixture) => test_pairing_states (), tear_down));
    suite.add (new TestCase ("removing", set_up, (fixture) => test_removing (), tear_down));
    suite.add (new TestCase ("no-service", nothing, (fixture) => test_no_service (), nothing));
    TestSuite.get_root ().add_suite ((owned) suite);
    var result = Test.run ();
    test_bus.stop ();
    return result;
}
