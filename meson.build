project(
    'oculus-afterimage',
    'vala', 'c',
    version: '27.0',
    license: 'GPL-3.0-or-later',
    meson_version: '>= 1.1'
)

add_project_arguments('-D_GNU_SOURCE', language: 'c')

glib_dep = dependency('glib-2.0', version: '>= 2.80')
gio_dep = dependency('gio-2.0')
gio_unix_dep = dependency('gio-unix-2.0')
cairo_dep = [dependency('cairo'), dependency('cairo-gobject')]
posix_dep = meson.get_compiler('vala').find_library('posix')
# Not dependency(): meson would pass --pkg libdrm to valac, and libdrm has no Vala binding (vapi/drm.vapi is ours)
add_project_arguments(run_command('pkg-config', '--cflags', 'libdrm', check: true).stdout().split(), language: 'c')
drm_dep = [meson.get_compiler('c').find_library('drm'), meson.get_compiler('c').find_library('m')]
drm_vapi = files('vapi/drm.vapi')

libexecdir = get_option('prefix') / get_option('libexecdir')
unitdir = get_option('prefix') / 'lib' / 'systemd' / 'system'

deps = [glib_dep, gio_dep, gio_unix_dep, cairo_dep, posix_dep, drm_dep]
core_sources = files('src/Painter.vala', 'src/Snapshot.vala', 'src/Scanout.vala', 'src/Console.vala', 'src/Watch.vala') + drm_vapi

executable(
    'oculus-afterimage',
    core_sources,
    'src/main.vala',
    'src/Service.vala',
    dependencies: deps,
    install: true,
    install_dir: libexecdir,
)

conf = configuration_data()
conf.set('libexecdir', libexecdir)
configure_file(input: 'data/oculus-afterimage.service.in', output: 'oculus-afterimage.service', configuration: conf, install_dir: unitdir)
install_data('data/oculus-afterimage.socket', install_dir: unitdir)
install_data(
    'data/oculus-splash-quit.service',
    'data/oculus-splash-failsafe.service',
    'data/oculus-splash-failsafe.timer',
    install_dir: unitdir
)
install_data('data/oculus-afterimage.tmpfiles', install_dir: get_option('prefix') / 'lib' / 'tmpfiles.d', rename: 'oculus-afterimage.conf')

install_data('data/oculus-afterimage.cil', install_dir: get_option('prefix') / 'share' / 'oculus' / 'selinux')

subdir('tests')
