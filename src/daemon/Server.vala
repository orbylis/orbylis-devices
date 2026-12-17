/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* Puts the service on the bus and keeps it there; the tests run it with pretend hardware */
namespace InputDevices.Server {
    public int run (GenericArray<Backend> backends, string state_path, bool testing) {
        var store = new Store (state_path);
        var loop = new MainLoop ();
        Service? service = null;
        int status = 0;

        Bus.own_name (testing ? BusType.SESSION : BusType.SYSTEM, "com.oculusdesktop.InputDevices1",
                      BusNameOwnerFlags.NONE,
            (connection) => {
                service = new Service (store, connection, !testing);
                try {
                    connection.register_object ("/com/oculusdesktop/InputDevices1", service);
                } catch (IOError e) {
                    critical ("Registering: %s", e.message);
                    status = 1;
                    loop.quit ();
                }

                connection.signal_subscribe ("org.freedesktop.login1", "org.freedesktop.login1.Manager",
                                             "PrepareForSleep", "/org/freedesktop/login1", null, DBusSignalFlags.NONE,
                                             (bus, sender, path, iface, name, parameters) => {
                    bool sleeping;
                    parameters.get ("(b)", out sleeping);
                    service.prepare_for_sleep (sleeping);
                });
                foreach (unowned var backend in backends) {
                    service.add_backend (backend);
                }
            },
            null,
            () => {
                critical ("Could not get the name com.oculusdesktop.InputDevices1");
                status = 1;
                loop.quit ();
            });

        foreach (var signum in new int[] { Posix.Signal.INT, Posix.Signal.TERM }) {
            Unix.signal_add (signum, () => {
                loop.quit ();
                return Source.REMOVE;
            });
        }

        loop.run ();
        return status;
    }
}
