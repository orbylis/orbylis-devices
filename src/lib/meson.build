config = configuration_data()
config.set_quoted('LOCALEDIR', prefix / get_option('localedir'))
config.set_quoted('GETTEXT_PACKAGE', 'com.oculusdesktop.devices')
config_vala = configure_file(input: 'Config.vala.in', output: 'Config.vala', configuration: config)

lib_deps = common_deps + [
    dependency('gtk4', version: '>=4.14'),
    dependency('granite-7', version: '>=7.7.0'),
    meson.get_compiler('c').find_library('m', required: false),
    meson.get_compiler('vala').find_library('posix'),
]

devices_lib = shared_library(
    'oculusdevices',
    files('Client.vala', 'Controls.vala', 'PairingDialog.vala'),
    config_vala,
    dependencies: lib_deps,
    c_args: ['-DGETTEXT_PACKAGE="com.oculusdesktop.devices"'],
    version: '1.0.0',
    soversion: '1',
    vala_header: 'oculusdevices.h',
    vala_vapi: 'oculusdevices-1.vapi',
    install: true,
    install_dir: [true, get_option('includedir'), get_option('datadir') / 'vala' / 'vapi']
)

install_data('oculusdevices-1.deps', install_dir: datadir / 'vala' / 'vapi')

import('pkgconfig').generate(
    devices_lib,
    name: 'oculusdevices-1',
    filebase: 'oculusdevices-1',
    description: 'Mouse and keyboard features for Settings and the panel',
    requires: ['glib-2.0', 'gio-2.0', 'gtk4', 'granite-7']
)

devices_dep = declare_dependency(link_with: devices_lib, include_directories: include_directories('.'))
