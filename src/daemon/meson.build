daemon_core_sources = files(
    'Backend.vala',
    'Server.vala',
    'Service.vala',
    'Store.vala',
)
hidpp_sources = files(
    'hidpp/HidppBackend.vala',
    'hidpp/Device.vala',
    'hidpp/Link.vala',
    'hidpp/Receiver.vala',
    'hidpp/Transport.vala',
)
daemon_deps = common_deps + [
    dependency('gio-unix-2.0'),
    dependency('gudev-1.0'),
    dependency('polkit-gobject-1'),
    meson.get_compiler('vala').find_library('posix'),
]

executable('orbylis-devicesd', daemon_core_sources, hidpp_sources, files('Main.vala'),
           dependencies: daemon_deps, install: true, install_dir: libexecdir)
