unit = configuration_data()
unit.set('libexecdir', libexecdir)

configure_file(input: 'oculus-devicesd.service.in', output: 'oculus-devicesd.service', configuration: unit,
               install_dir: prefix / 'lib' / 'systemd' / 'system')
install_data('com.oculusdesktop.InputDevices1.conf', install_dir: datadir / 'dbus-1' / 'system.d')
install_data('com.oculusdesktop.inputdevices.policy', install_dir: datadir / 'polkit-1' / 'actions')
install_data('oculus-devices.sysusers', rename: 'oculus-devices.conf', install_dir: prefix / 'lib' / 'sysusers.d')
install_data('70-oculus-devices.rules', install_dir: prefix / 'lib' / 'udev' / 'rules.d')
