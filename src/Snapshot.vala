/*
 * What the boot splash shows, copied for the greeter's compositor to begin with, so the screen does not change when
 * it takes over.
 */
namespace Afterimage.Snapshot {
    private const string PREFIX = "boot-";

    /**
     * Run as root before the greeter starts. Without a splash on the screen (every start of the greeter but the one at
     * boot) it only removes what an earlier run left.
     */
    public int from_splash (string directory) {
        remove_old (directory);

        if (!plymouth ({ "--ping" })) {
            return 0;
        }

        // Gives up the display and leaves the picture on it
        if (!plymouth ({ "deactivate" })) {
            printerr ("Plymouth did not let go of the display\n");
            return 1;
        }

        var count = 0;
        for (var index = 0; index < 8; index++) {
            var fd = Posix.open ("/dev/dri/card%d".printf (index), Posix.O_RDWR | Posix.O_CLOEXEC);
            if (fd < 0) {
                continue;
            }

            var resources = Drm.get_resources (fd);
            if (resources != null) {
                for (var i = 0; i < resources.count_crtcs; i++) {
                    if (save (fd, resources.crtcs[i], directory, count)) {
                        count++;
                    }
                }
            }

            Posix.close (fd);
        }

        print ("Kept the splash of %d displays\n", count);
        return 0;
    }

    private bool plymouth (string[] arguments) {
        string[] command = { "plymouth" };
        foreach (unowned var argument in arguments) {
            command += argument;
        }

        try {
            int status;
            Process.spawn_sync (null, command, null, SpawnFlags.SEARCH_PATH, null, null, null, out status);
            return Process.if_exited (status) && Process.exit_status (status) == 0;
        } catch (SpawnError e) {
            return false;
        }
    }

    private void remove_old (string directory) {
        try {
            var dir = Dir.open (directory);
            string? name;
            while ((name = dir.read_name ()) != null) {
                if (name.has_prefix (PREFIX)) {
                    FileUtils.unlink (Path.build_filename (directory, name));
                }
            }
        } catch (Error e) {
            // No directory: nothing to remove
        }
    }

    /** One file per display, named after its size in pixels, which is how the compositor finds its own */
    private bool save (int fd, uint32 crtc_id, string directory, int number) {
        var crtc = Drm.get_crtc (fd, crtc_id);
        if (crtc == null || crtc.mode_valid == 0 || crtc.buffer_id == 0) {
            return false;
        }

        var fb = Drm.get_fb (fd, crtc.buffer_id);
        // Plymouth draws 32 bits to the pixel into a dumb buffer; anything else is not its picture
        if (fb == null || fb.handle == 0 || fb.bpp != 32) {
            return false;
        }

        uint64 offset = 0;
        var size = (size_t) fb.pitch * fb.height;
        if (Drm.map_dumb_buffer (fd, fb.handle, out offset) != 0) {
            return false;
        }

        void* mapped = Posix.mmap (null, size, Posix.PROT_READ, Posix.MAP_SHARED, fd, (Posix.off_t) offset);
        if (mapped == Posix.MAP_FAILED) {
            return false;
        }

        var image = new Cairo.ImageSurface (Cairo.Format.RGB24, (int) fb.width, (int) fb.height);
        image.flush ();
        unowned uint8[] target = image.get_data ();
        var stride = image.get_stride ();
        for (var row = 0; row < fb.height; row++) {
            Memory.copy ((uint8*) target + (size_t) row * stride, (uint8*) mapped + (size_t) row * fb.pitch,
                         (size_t) fb.width * 4);
        }

        image.mark_dirty ();
        Posix.munmap (mapped, size);

        var path = Path.build_filename (directory, "%s%ux%u-%d.png".printf (PREFIX, fb.width, fb.height, number));
        if (image.write_to_png (path) != Cairo.Status.SUCCESS) {
            warning ("Cannot write %s", path);
            return false;
        }

        FileUtils.chmod (path, 0644);
        return true;
    }
}
