unit = configuration_data()
unit.set('libexecdir', libexecdir)

configure_file(input: 'orbylis-devicesd.service.in', output: 'orbylis-devicesd.service', configuration: unit,
               install_dir: prefix / 'lib' / 'systemd' / 'system')
install_data('org.orbylis.InputDevices1.conf', install_dir: datadir / 'dbus-1' / 'system.d')
install_data('org.orbylis.inputdevices.policy', install_dir: datadir / 'polkit-1' / 'actions')
install_data('orbylis-devices.sysusers', rename: 'orbylis-devices.conf', install_dir: prefix / 'lib' / 'sysusers.d')
install_data('70-orbylis-devices.rules', install_dir: prefix / 'lib' / 'udev' / 'rules.d')
