test_frames = executable(
    'test-frames',
    core_sources,
    'test-frames.vala',
    dependencies: deps,
)
test('frames are found by their place', test_frames)

# The service with the hardware stood in for, built only for `meson test`
wrapped = ['open', 'open64', 'ioctl', 'stat', 'stat64', 'getpwnam', 'g_file_test', 'g_dir_open', 'g_file_get_contents']
link_wraps = []
foreach symbol : wrapped
    link_wraps += '-Wl,--wrap=' + symbol
endforeach

test('the handoff and the splash', executable(
    'test-service',
    core_sources,
    meson.project_source_root() / 'src' / 'Service.vala',
    'test-service.vala',
    'fake-hardware.c',
    dependencies: deps,
    link_args: link_wraps + ['-fno-lto'],
    c_args: ['-fno-lto'],
    build_by_default: false,
))
