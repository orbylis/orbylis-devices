project(
    'orbylis-devices',
    'vala', 'c',
    version: '27.0',
    meson_version: '>= 0.61'
)

i18n = import('i18n')

prefix = get_option('prefix')
libexecdir = prefix / get_option('libexecdir')
datadir = prefix / get_option('datadir')

add_project_arguments(
    '-DG_LOG_DOMAIN="orbylis-devices"',
    language: 'c'
)

common_deps = [
    dependency('glib-2.0', version: '>=2.74'),
    dependency('gobject-2.0'),
    dependency('gio-2.0'),
]

subdir('src')
if get_option('library')
    subdir('po')
    subdir('tools')
endif
if get_option('services')
    subdir('data')
    subdir('tests')
endif
