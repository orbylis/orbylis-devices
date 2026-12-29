# orbylis-devices

What mice and keyboards can do beyond the ordinary, for Orbylis Desktop.

- `orbylis-devicesd`: a system service, `org.orbylis.InputDevices1`. It lists devices and receivers, each with the
  capabilities it has, changes them, pairs new devices to a receiver, and remembers what was chosen so it can be given
  to a device again after it sleeps or reconnects. A device nobody has changed is never written to.
- `liborbylisdevices`: the client of the service, and the controls and pairing dialog used by the Mouse, Keyboard and
  Power settings and the power indicator. Nothing here ever starts the service; udev does, when hardware appears.

## Backends

A backend (`src/daemon/Backend.vala`) finds devices and receivers, describes their capabilities, changes them and says
when something is different. One exists: HID++ 2.0 over hidraw (`src/daemon/hidpp/`), for receivers, Bluetooth and
cable. [Solaar](https://github.com/pwr-Solaar/Solaar) is the reference for the protocol; no code is taken from it.

## D-Bus API

Members and dictionary keys are only ever added. No vendor names appear in the API; a receiver's `family` is data.

| Method | |
|---|---|
| `GetDevices () → aa{sv}` | `id`, `name`, `type`, `online`, `receiver`, `system-ids`, `battery` (`percentage`, `state`, `coarse`), `capabilities` |
| `GetReceivers () → aa{sv}` | `id`, `name`, `family`, `capacity`, `paired`, `pairing` (`state`, `found`, `passkey`, `method`, `clicks`, `error`) |
| `SetValue (s device, s capability, a{sv} value)` | `value`, plus `level` or `threshold` where the capability has one |
| `StartPairing (s receiver)`, `PairDevice (s receiver, s found)`, `CancelPairing (s receiver)`, `RemoveDevice (s receiver, u slot)` | |

Signal `Changed`; property `ApiVersion`.

Capabilities: `dpi`, `report-rate`, `scroll-mode`, `backlight`, `fn-lock`, `disabled-keys`, `idle-timeout`,
`low-battery-threshold`. The HID++ backend offers neither of the last two for mice and keyboards.

## Building

    meson setup _build
    meson test -C _build

`_build/src/daemon/orbylis-devicesd --probe` (as root, or a user that can read the hidraw nodes) prints what is found
and changes nothing. `_build/tests/orbylis-devicesd-fake` serves pretend devices on the session bus.
