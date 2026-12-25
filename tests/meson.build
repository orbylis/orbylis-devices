test_devices = executable('test-devices', [daemon_core_sources, hidpp_sources,
                          files('FakeHidpp.vala', 'FakeBackend.vala', 'TestDevices.vala')],
                          dependencies: daemon_deps)
test('devices', test_devices, timeout: 60)

# The service with pretend hardware, to try the user interface against
executable('oculus-devicesd-fake', [daemon_core_sources, files('FakeBackend.vala', 'FakeMain.vala')],
           dependencies: daemon_deps)

# The library for Settings and the panel, against the service with pretend hardware
if get_option('library')
    test_config = configuration_data()
    test_config.set_quoted('LOCALEDIR', get_option('prefix') / get_option('localedir'))
    test_config.set_quoted('GETTEXT_PACKAGE', 'com.oculusdesktop.devices')

    test('client', executable('test-client', daemon_core_sources, hidpp_sources,
        files('FakeBackend.vala', 'TestClient.vala'),
        meson.project_source_root() / 'src' / 'lib' / 'Client.vala',
        meson.project_source_root() / 'src' / 'lib' / 'PairingDialog.vala',
        configure_file(input: '../src/lib/Config.vala.in', output: 'Config.vala', configuration: test_config),
        dependencies: daemon_deps + [
            dependency('gtk4', version: '>=4.14'),
            dependency('granite-7', version: '>=7.7.0'),
            meson.get_compiler('c').find_library('m', required: false),
        ],
        c_args: ['-DGETTEXT_PACKAGE="com.oculusdesktop.devices"'],
        build_by_default: false
    ), timeout: 60)
endif
