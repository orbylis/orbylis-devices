/*
 * Copyright 2026 Orbylis Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* What people have chosen, so it can be given to a device again after it forgot. Only settings somebody changed
 * are kept: a device nobody touched is never written to. */
public class InputDevices.Store {
    private string path;
    private KeyFile file = new KeyFile ();

    public Store (string path) {
        this.path = path;
        try {
            file.load_from_file (path, KeyFileFlags.NONE);
        } catch (FileError.NOENT e) {
            // Nothing chosen yet
        } catch (Error e) {
            warning ("Reading %s: %s", path, e.message);
        }
    }

    public void put (string device, string capability, Variant value) {
        file.set_string (device, capability, value.print (true));
        try {
            DirUtils.create_with_parents (Path.get_dirname (path), 0700);
            file.save_to_file (path);
        } catch (Error e) {
            warning ("Writing %s: %s", path, e.message);
        }
    }

    public HashTable<string, Variant> get_all (string device) {
        var all = new HashTable<string, Variant> (str_hash, str_equal);
        try {
            foreach (unowned string key in file.get_keys (device)) {
                all[key] = Variant.parse (null, file.get_string (device, key));
            }
        } catch (KeyFileError.GROUP_NOT_FOUND e) {
            // Nothing for this device
        } catch (Error e) {
            warning ("Settings of %s: %s", device, e.message);
        }

        return all;
    }
}
