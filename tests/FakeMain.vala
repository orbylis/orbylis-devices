/*
 * Copyright 2026 Orbylis Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* The service with pretend hardware, on the session bus */
public int main (string[] args) {
    var backends = new GenericArray<InputDevices.Backend> ();
    var backend = new Fake.Backend ();
    backends.add (backend);
    Idle.add (() => {
        if (backend.receiver != null) {
            backend.receiver.automatic = true;
            return Source.REMOVE;
        }

        return Source.CONTINUE;
    });
    return InputDevices.Server.run (backends, Path.build_filename (Environment.get_tmp_dir (),
                                                                  "fake-devices.ini"), true);
}
